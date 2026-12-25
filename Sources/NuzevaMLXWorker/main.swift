import Foundation
import Metal
import MLX
import MLXLLM
import MLXLMCommon
import MLXEmbedders
import MLXHuggingFace
import HuggingFace
import Tokenizers
import NuzevaMLX

// The only process that links MLX. It reads one JSON request per line and answers on stdout.
// If a model is bad, this process ends and the app carries on.

let out = FileHandle.standardOutput
func send(_ reply: WorkerReply) {
    guard var data = try? JSONEncoder().encode(reply) else { return }
    data.append(0x0A)
    try? out.write(contentsOf: data)
}

struct WorkerError: LocalizedError { let errorDescription: String?; init(_ m: String) { errorDescription = m } }

final class Models {
    var writer: (path: String, box: ModelContainer)?
    var embedder: (path: String, box: EmbedderModelContainer)?

    func writerContainer(_ path: String) async throws -> ModelContainer {
        if let w = writer, w.path == path { return w.box }
        writer = nil
        Memory.clearCache()
        let box = try await LLMModelFactory.shared.loadContainer(from: URL(fileURLWithPath: path), using: #huggingFaceTokenizerLoader())
        writer = (path, box)
        return box
    }

    func embedContainer(_ path: String) async throws -> EmbedderModelContainer {
        if let e = embedder, e.path == path { return e.box }
        embedder = nil
        let box = try await EmbedderModelFactory.shared.loadContainer(from: URL(fileURLWithPath: path), using: #huggingFaceTokenizerLoader())
        embedder = (path, box)
        return box
    }
}
let models = Models()

func generateText(_ r: WorkerRequest) async throws {
    guard let path = r.modelPath, let user = r.user else { throw WorkerError("No model or prompt was given.") }
    let box = try await models.writerContainer(path)
    let temp = Float(r.temperature ?? 0)
    let params = GenerateParameters(maxTokens: r.maxTokens ?? 300, temperature: temp, topP: 0.9, repetitionPenalty: 1.1)
    var chat: [Chat.Message] = []
    if let s = r.system { chat.append(.system(s)) }
    chat.append(.user(user))
    let messages = chat
    let stream: AsyncStream<Generation> = try await box.perform { context in
        let input = try await context.processor.prepare(input: UserInput(chat: messages))
        return try MLXLMCommon.generate(input: input, parameters: params, context: context)
    }
    var text = ""
    var reply = WorkerReply(id: r.id, done: true)
    for await event in stream {
        switch event {
        case .chunk(let c):
            text += c
            var part = WorkerReply(id: r.id, done: false)
            part.chunk = c
            send(part)
        case .info(let info):
            reply.tokens = info.generationTokenCount
            reply.seconds = info.promptTime + info.generateTime
        default: break
        }
    }
    reply.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    reply.memoryBytes = Memory.activeMemory
    send(reply)
}

func embedTexts(_ r: WorkerRequest) async throws {
    guard let path = r.modelPath, let texts = r.texts, !texts.isEmpty else { throw WorkerError("No search model or text was given.") }
    let box = try await models.embedContainer(path)
    var vectors: [[Float]] = []
    for start in stride(from: 0, to: texts.count, by: 16) {
        let batch = Array(texts[start..<min(texts.count, start + 16)])
        let part = await box.perform { context -> [[Float]] in
            let inputs = batch.map { Array(context.tokenizer.encode(text: $0, addSpecialTokens: true).prefix(256)) }
            let longest = max(16, inputs.map(\.count).max() ?? 16)
            let pad = context.tokenizer.eosTokenId ?? 0
            let padded = stacked(inputs.map { MLXArray($0 + Array(repeating: pad, count: longest - $0.count)) })
            let mask = stacked(inputs.map { MLXArray(Array(repeating: true, count: $0.count) + Array(repeating: false, count: longest - $0.count)) })
            let result = context.pooling(
                context.model(padded, positionIds: nil, tokenTypeIds: MLXArray.zeros(like: padded), attentionMask: mask),
                normalize: true, applyLayerNorm: false)
            result.eval()
            return result.map { $0.asArray(Float.self) }
        }
        vectors += part
    }
    var reply = WorkerReply(id: r.id, done: true)
    reply.vectors = vectors
    reply.memoryBytes = Memory.activeMemory
    send(reply)
}

func downloadModel(_ r: WorkerRequest) async throws {
    guard let id = r.modelID else { throw WorkerError("No model id was given.") }
    let hub = #hubDownloader(HubClient())
    let url = try await hub.download(id: id, revision: nil, matching: ["*.safetensors", "*.json", "*.txt", "*.jinja", "1_Pooling/*"], useLatest: false) { p in
        var part = WorkerReply(id: r.id, done: false)
        part.progress = p.fractionCompleted
        send(part)
    }
    var reply = WorkerReply(id: r.id, done: true)
    reply.path = url.path
    send(reply)
}

func handle(_ r: WorkerRequest) async {
    do {
        guard let gpu = MTLCreateSystemDefaultDevice() else { throw WorkerError("No Metal GPU is available to this process.") }
        switch r.op {
        case .info:
            var reply = WorkerReply(id: r.id, done: true)
            reply.device = gpu.name
            reply.memoryBytes = Memory.activeMemory
            send(reply)
        case .generate: try await withError { try await generateText(r) }
        case .embed: try await withError { try await embedTexts(r) }
        case .download: try await downloadModel(r)
        case .unload:
            models.writer = nil
            models.embedder = nil
            Memory.clearCache()
            send(WorkerReply(id: r.id, done: true))
        }
    } catch {
        var reply = WorkerReply(id: r.id, done: true)
        reply.error = error.localizedDescription
        send(reply)
    }
}

Memory.cacheLimit = 64 * 1024 * 1024
while let line = readLine(strippingNewline: true) {
    guard let data = line.data(using: .utf8), let request = try? JSONDecoder().decode(WorkerRequest.self, from: data) else { continue }
    await handle(request)
}
