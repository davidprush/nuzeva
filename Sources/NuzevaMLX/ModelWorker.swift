import Foundation
import NuzevaCore

public struct LocalModel: Sendable, Identifiable, Equatable, Codable { public var id: String, path: String, bytes: Int64, forSearch: Bool
    public init(id: String, path: String, bytes: Int64, forSearch: Bool) { self.id = id; self.path = path; self.bytes = bytes; self.forSearch = forSearch }
    public var name: String { id.components(separatedBy: "/").last ?? id } }

/// Models already on this Mac. Nothing is downloaded unless you press Download.
public enum ModelCatalog {
    public static let suggested: [(id: String, note: String, search: Bool)] = [
        ("mlx-community/all-MiniLM-L6-v2-4bit", "Search by meaning, about 13 MB", true),
        ("mlx-community/Qwen2.5-0.5B-Instruct-4bit", "Small and quick, about 280 MB", false),
        ("mlx-community/Llama-3.2-3B-Instruct-4bit", "Good answers on 8 GB, about 1.8 GB", false),
        ("mlx-community/Qwen2.5-7B-Instruct-4bit", "Better answers on 16 GB, about 4.3 GB", false)]
    public static func roots() -> [URL] {
        let h = FileManager.default.homeDirectoryForCurrentUser, e = ProcessInfo.processInfo.environment
        return [e["HF_HUB_CACHE"].map { URL(fileURLWithPath: $0) }, e["HF_HOME"].map { URL(fileURLWithPath: $0).appendingPathComponent("hub") }, h.appendingPathComponent(".cache/huggingface/hub"), h.appendingPathComponent(".lmstudio/models")].compactMap { $0 }
    }
    static func look(_ dir: URL, id: String) -> LocalModel? {
        let fm = FileManager.default
        guard let cfg = try? JSON.parse(Data(contentsOf: dir.appendingPathComponent("config.json"))), fm.fileExists(atPath: dir.appendingPathComponent("tokenizer.json").path), let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return nil }
        let w = files.filter { $0.hasSuffix(".safetensors") }; guard !w.isEmpty else { return nil }
        // Only models in the MLX layout: they carry a quantization block or come from an MLX publisher.
        let type = cfg["model_type"]?.string ?? "", search = ["bert", "nomic_bert", "xlm-roberta", "roberta", "modernbert"].contains(type)
        guard search || id.lowercased().contains("mlx") || cfg["quantization"] != nil else { return nil }
        let size = w.reduce(Int64(0)) { $0 + Int64((try? URL(fileURLWithPath: dir.appendingPathComponent($1).resolvingSymlinksInPath().path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return LocalModel(id: id, path: dir.path, bytes: size, forSearch: search)
    }
    /// NUZEVA_NO_MODELS=1 keeps this copy from seeing or starting any model. Test and build Macs use it.
    public static var off: Bool { ProcessInfo.processInfo.environment["NUZEVA_NO_MODELS"] == "1" }
    public static func installed(_ roots: [URL] = roots()) -> [LocalModel] {
        if off { return [] }
        let fm = FileManager.default; var out: [String: LocalModel] = [:]
        for r in roots {
            for e in (try? fm.contentsOfDirectory(atPath: r.path)) ?? [] where !e.hasPrefix(".") {
                let d = r.appendingPathComponent(e)
                if e.hasPrefix("models--") {
                    let id = e.dropFirst(8).replacingOccurrences(of: "--", with: "/")
                    for s in (try? fm.contentsOfDirectory(atPath: d.appendingPathComponent("snapshots").path)) ?? [] { if out[id] == nil, let m = look(d.appendingPathComponent("snapshots/\(s)"), id: id) { out[id] = m } }
                } else { for s in (try? fm.contentsOfDirectory(atPath: d.path)) ?? [] { let id = "\(e)/\(s)"; if out[id] == nil, let m = look(d.appendingPathComponent(s), id: id) { out[id] = m } } }
            }
        }
        return out.values.sorted { $0.id.lowercased() < $1.id.lowercased() }
    }
}

public struct Generated: Sendable, Equatable { public var text: String, tokens: Int, seconds: Double, model: String
    public init(text: String, tokens: Int, seconds: Double, model: String) { self.text = text; self.tokens = tokens; self.seconds = seconds; self.model = model }
}

/// Runs the MLX worker as its own process. If a model crashes it, the app keeps going and the next request starts a new one.
public actor ModelWorker {
    private var process: Process?, input: FileHandle?, nextID = 1, buffer = Data()
    private struct Wait { let c: CheckedContinuation<WorkerReply, Error>, part: (@Sendable (WorkerReply) -> Void)? }
    private var waiting: [Int: Wait] = [:]
    public private(set) var device = "", memory = 0
    let executable: URL?
    public init(executable: URL? = ModelWorker.find()) { self.executable = executable }
    public static func find() -> URL? {
        let e = ProcessInfo.processInfo.environment["NUZEVA_WORKER"].map { URL(fileURLWithPath: $0) }, me = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        let known = [e, me?.appendingPathComponent("NuzevaMLXWorker"), me?.deletingLastPathComponent().appendingPathComponent("MacOS/NuzevaMLXWorker")].compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
        return known ?? developmentWorker(near: me)
    }
    private final class BundleFinder {}
    /// Under "swift test" the test bundle sits in the SwiftPM products folder (.build/debug or .build/out/Products/Debug),
    /// next to the NuzevaMLXWorker built with it. Look there, and in the sibling Debug/Release products folders, so a plain
    /// "swift test" finds the worker. Only folders that hold a Nuzeva test bundle or NuzevaApp are searched, so an installed
    /// app never picks up an unrelated program.
    static func developmentWorker(near me: URL?) -> URL? {
        var starts: [URL] = []
        if let me { starts.append(me) }
        let arg0 = CommandLine.arguments.first ?? ""
        if arg0.contains("/") { starts.append(URL(fileURLWithPath: arg0).resolvingSymlinksInPath().deletingLastPathComponent()) }
        // Under "swift test" the process is Xcode's test agent, so the test bundle is found among the loaded bundles.
        for b in Bundle.allBundles where b.bundlePath.hasSuffix(".xctest") { starts.append(b.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent()) }
        // Or from the compiled test code itself.
        starts.append(Bundle(for: BundleFinder.self).bundleURL.resolvingSymlinksInPath().deletingLastPathComponent())
        let fm = FileManager.default
        for s in starts {
            var dir = s
            for _ in 0..<5 {
                let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
                if names.contains(where: { $0.hasPrefix("Nuzeva") && $0.hasSuffix(".xctest") }) || names.contains("NuzevaApp") {
                    for d in [dir, dir.appendingPathComponent("Debug"), dir.appendingPathComponent("Release")] {
                        let c = d.appendingPathComponent("NuzevaMLXWorker")
                        if fm.isExecutableFile(atPath: c.path) { return c }
                    }
                }
                let up = dir.deletingLastPathComponent(); if up.path == dir.path { break }; dir = up
            }
        }
        return nil
    }
    private func start() throws {
        if let p = process, p.isRunning { return }
        guard !ModelCatalog.off else { throw NuzevaError("Models are turned off for this copy of Nuzeva.") }
        guard let executable else { throw NuzevaError("The model worker is missing from this copy of Nuzeva.") }
        let p = Process(), i = Pipe(), o = Pipe(); p.executableURL = executable; p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice; p.qualityOfService = .utility
        o.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil }; Task { await self.received(d) } }
        p.terminationHandler = { x in Task { await self.ended(x.processIdentifier, x.terminationStatus) } }
        buffer = Data(); try p.run(); process = p; input = i.fileHandleForWriting
    }
    private func ended(_ pid: Int32, _ code: Int32) {
        guard process?.processIdentifier == pid else { return }
        process = nil; input = nil; let w = waiting; waiting = [:]
        for x in w.values { x.c.resume(throwing: NuzevaError("The model worker stopped (code \(code)). The app is fine; try again or choose a smaller model.")) }
    }
    private func received(_ d: Data) {
        buffer += d
        while let nl = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<nl]); buffer = Data(buffer[buffer.index(after: nl)...])
            guard let r = try? JSONDecoder().decode(WorkerReply.self, from: line), let w = waiting[r.id] else { continue }
            if let m = r.memoryBytes { memory = m }; if let v = r.device { device = v }
            if r.done { waiting[r.id] = nil; if let e = r.error { w.c.resume(throwing: NuzevaError(e)) } else { w.c.resume(returning: r) } } else { w.part?(r) }
        }
    }
    public func ask(_ q: WorkerRequest, part: (@Sendable (WorkerReply) -> Void)? = nil) async throws -> WorkerReply {
        try start(); var q = q; q.id = nextID; nextID += 1; let id = q.id, line = try JSONEncoder().encode(q) + Data([10])
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                waiting[id] = Wait(c: c, part: part)
                do { try input?.write(contentsOf: line) } catch { waiting[id] = nil; c.resume(throwing: error) }
            }
        } onCancel: { Task { await self.stop() } }
    }
    public func generate(_ m: LocalModel, system: String, prompt: String, maxTokens: Int = 500, part: (@Sendable (String) -> Void)? = nil) async throws -> Generated {
        var q = WorkerRequest(id: 0, op: .generate); q.modelPath = m.path; q.system = system; q.user = prompt; q.maxTokens = maxTokens; q.temperature = 0.2
        let r = try await ask(q) { if let c = $0.chunk { part?(c) } }
        let t = (r.text ?? "").trimmed; guard !t.isEmpty else { throw NuzevaError("The model gave an empty answer.") }
        return Generated(text: t, tokens: r.tokens ?? 0, seconds: r.seconds ?? 0, model: m.id)
    }
    public func embed(_ m: LocalModel, _ texts: [String]) async throws -> [[Float]] {
        var q = WorkerRequest(id: 0, op: .embed); q.modelPath = m.path; q.texts = texts
        let v = try await ask(q).vectors ?? []; guard v.count == texts.count else { throw NuzevaError("The search model gave the wrong number of results.") }; return v
    }
    public func download(_ id: String, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        var q = WorkerRequest(id: 0, op: .download); q.modelID = id
        return try await ask(q) { if let p = $0.progress { progress(p) } }.path ?? ""
    }
    /// Frees the model's memory by ending the worker.
    public func stop() { process?.terminate() }
    public var isRunning: Bool { process?.isRunning ?? false }
}
