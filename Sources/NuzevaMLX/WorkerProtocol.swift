import Foundation

/// One JSON object per line on the worker's stdin.
public struct WorkerRequest: Codable, Sendable {
    public enum Op: String, Codable, Sendable { case info, generate, embed, download, unload }
    public var id: Int
    public var op: Op
    public var modelPath: String?
    public var modelID: String?
    public var system: String?
    public var user: String?
    public var maxTokens: Int?
    public var temperature: Double?
    public var texts: [String]?

    public init(id: Int = 0, op: Op, modelPath: String? = nil, modelID: String? = nil, system: String? = nil, user: String? = nil,
                maxTokens: Int? = nil, temperature: Double? = nil, texts: [String]? = nil) {
        self.id = id; self.op = op; self.modelPath = modelPath; self.modelID = modelID; self.system = system; self.user = user
        self.maxTokens = maxTokens; self.temperature = temperature; self.texts = texts
    }
}

/// One JSON object per line on the worker's stdout. A request can produce several `chunk` or `progress` lines, then one final line.
public struct WorkerReply: Codable, Sendable {
    public var id: Int
    public var done: Bool
    public var chunk: String?
    public var progress: Double?
    public var text: String?
    public var tokens: Int?
    public var seconds: Double?
    public var vectors: [[Float]]?
    public var device: String?
    public var memoryBytes: Int?
    public var path: String?
    public var error: String?

    public init(id: Int, done: Bool) { self.id = id; self.done = done }
}
