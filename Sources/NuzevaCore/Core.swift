import Foundation
import CryptoKit

public enum Nuzeva {
    public static let version = "1.2.0"
    public static let build = "1"
    public static let bundleID = "com.nuzeva.app"
    public static let port: UInt16 = 48021
    public static let bonjourType = "_nuzeva._tcp"
    public static let userAgent = "Nuzeva/1.0 (Macintosh; Apple Silicon)"
}

public struct NuzevaError: LocalizedError, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Where this Mac keeps its own state (identity, index, settings). NUZEVA_HOME lets tests and a second node use another folder.
public struct AppPaths: Sendable {
    public let home: URL
    public init(home: URL? = nil) {
        if let home { self.home = home }
        else if let env = ProcessInfo.processInfo.environment["NUZEVA_HOME"], !env.isEmpty { self.home = URL(fileURLWithPath: env, isDirectory: true) }
        else {
            self.home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Nuzeva", isDirectory: true)
        }
    }
    public func file(_ name: String) -> URL { home.appendingPathComponent(name) }
    public func ensure() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

public enum Hash {
    public static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    public static func file(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var h = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { h.update(data: chunk) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public enum ULID {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    public static func make(at date: Date = Date()) -> String {
        var ms = UInt64(max(0, date.timeIntervalSince1970 * 1000))
        var head = [Character](repeating: "0", count: 10)
        for i in stride(from: 9, through: 0, by: -1) { head[i] = alphabet[Int(ms & 31)]; ms >>= 5 }
        return String(head) + String((0..<16).map { _ in alphabet[Int.random(in: 0..<32)] })
    }
}

public enum Clock {
    private static let lock = NSLock()
    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    nonisolated(unsafe) private static let isoMs: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    nonisolated(unsafe) private static var cache: [String: DateFormatter] = [:]

    public static func format(_ date: Date, _ pattern: String) -> String {
        lock.withLock {
            let f: DateFormatter
            if let c = cache[pattern] { f = c } else {
                f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern; cache[pattern] = f
            }
            f.timeZone = .current
            return f.string(from: date)
        }
    }
    public static func parse(_ text: String, _ pattern: String, utc: Bool = false) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern
        if utc { f.timeZone = TimeZone(identifier: "UTC") }
        return f.date(from: text)
    }
    public static func iso(_ date: Date) -> String { format(date, "yyyy-MM-dd'T'HH:mm:ssXXX") }
    /// Reads ISO 8601 with or without fractions, plain days and local times without an offset.
    public static func date(_ text: String?) -> Date? {
        guard let t = text?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        if let d = lock.withLock({ iso.date(from: t) ?? isoMs.date(from: t) }) { return d }
        for p in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            if let d = parse(t, p) { return d }
        }
        return nil
    }
    public static func day(_ date: Date = Date()) -> String { format(date, "yyyy-MM-dd") }
    public static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "–" }
        let s = Int(now.timeIntervalSince(date))
        if s < 0 { return "soon" }
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h" }
        if s < 86400 * 30 { return "\(s / 86400)d" }
        return format(date, "MMM d")
    }
}

public enum Bytes {
    public static func text(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}

/// Any JSON value. Desk records carry their payload this way, so fields from a newer version survive a round trip.
public enum JSON: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSON].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): if n == n.rounded(), abs(n) < 9e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
    public subscript(key: String) -> JSON? { if case .object(let o) = self { return o[key] }; return nil }
    public subscript(index: Int) -> JSON? { if case .array(let a) = self, a.indices.contains(index) { return a[index] }; return nil }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var double: Double? {
        switch self { case .number(let n): return n; case .string(let s): return Double(s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "").replacingOccurrences(of: "%", with: "")); default: return nil }
    }
    public var int: Int? { double.map { Int($0) } }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var array: [JSON] { if case .array(let a) = self { return a }; return [] }
    public var object: [String: JSON] { if case .object(let o) = self { return o }; return [:] }
    public var text: String { switch self { case .string(let s): return s; case .number(let n): return n == n.rounded() ? String(Int64(n)) : String(n); case .bool(let b): return String(b); default: return "" } }

    public static func parse(_ data: Data) throws -> JSON { try JSONDecoder().decode(JSON.self, from: data) }
    public static func from<T: Encodable>(_ value: T) throws -> JSON { try parse(try Coding.encoder.encode(value)) }
    public func decode<T: Decodable>(_ type: T.Type) throws -> T { try Coding.decoder.decode(type, from: try Coding.encoder.encode(self)) }
}

public enum Coding {
    public static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e }
    public static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }
}

public enum SafeFile {
    /// Writes to a temporary neighbour, then swaps it in, so a crash or a full disk never leaves half a file.
    public static func write(_ data: Data, to url: URL, permissions: Int? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".nz-\(UUID().uuidString).tmp")
        do {
            try data.write(to: tmp)
            if let permissions { try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: tmp.path) }
            if rename(tmp.path, url.path) != 0 { throw NuzevaError("Could not save \(url.lastPathComponent): \(String(cString: strerror(errno)))") }
        } catch { try? FileManager.default.removeItem(at: tmp); throw error }
    }
    public static func save<T: Encodable>(_ value: T, to url: URL, permissions: Int? = nil) throws { try write(try Coding.encoder.encode(value), to: url, permissions: permissions) }

    /// Crash-safe atomic write: writes to a temp file in the same directory, calls fsync on the file,
    /// atomically renames it into place, and calls fsync on the parent directory.
    public static func writeDurable(_ data: Data, to url: URL, permissions: Int? = nil) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".nz-(UUID().uuidString).tmp")
        do {
            let mode: mode_t = permissions.map { mode_t($0) } ?? 0o600
            let fd = open(tmp.path, O_WRONLY | O_CREAT | O_TRUNC, mode)
            guard fd >= 0 else {
                throw NuzevaError("Could not create temporary file for (url.lastPathComponent): (String(cString: strerror(errno)))")
            }
            var closed = false
            defer { if !closed { close(fd) } }
            try data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < raw.count {
                    let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                    if n < 0 {
                        if errno == EINTR { continue }
                        throw NuzevaError("Could not write (url.lastPathComponent): (String(cString: strerror(errno)))")
                    }
                    written += n
                }
            }
            if let permissions {
                _ = fchmod(fd, mode_t(permissions))
            }
            if fsync(fd) != 0 {
                throw NuzevaError("Could not flush (url.lastPathComponent) to disk: (String(cString: strerror(errno)))")
            }
            close(fd)
            closed = true
            if rename(tmp.path, url.path) != 0 {
                throw NuzevaError("Could not save (url.lastPathComponent): (String(cString: strerror(errno)))")
            }
            syncDirectory(dir)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    public static func saveDurable<T: Encodable>(_ value: T, to url: URL, permissions: Int? = nil) throws {
        try writeDurable(try Coding.encoder.encode(value), to: url, permissions: permissions)
    }

    /// Flushes a directory's entries to disk after a rename or unlink.
    public static func syncDirectory(_ dir: URL) {
        let fd = open(dir.path, O_RDONLY)
        guard fd >= 0 else { return }
        _ = fsync(fd)
        close(fd)
    }
    /// A file that exists but cannot be read is kept beside the new one, never silently replaced.
    public static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let v = try? Coding.decoder.decode(type, from: data) { return v }
        let bad = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.copyItem(at: url, to: bad)
        return nil
    }
}

public enum Log {
    nonisolated(unsafe) private static var output: ((String) -> Void)?
    private static let lock = NSLock()
    public static var sink: ((String) -> Void)? { get { lock.withLock { output } } set { lock.withLock { output = newValue } } }
    public static func info(_ message: String) {
        lock.withLock { if let output { output(message) } else { FileHandle.standardError.write(Data("[\(Clock.format(Date(), "HH:mm:ss"))] \(message)\n".utf8)) } }
    }
}

public protocol HTTPFetching: Sendable {
    func get(_ url: String, headers: [String: String]) async throws -> Data
}

public struct HTTPClient: HTTPFetching {
    public static let shared = HTTPClient()
    private let session: URLSession
    public init(timeout: TimeInterval = 20) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout * 2
        c.httpMaximumConnectionsPerHost = 4
        c.urlCache = nil
        session = URLSession(configuration: c)
    }
    public func get(_ url: String, headers: [String: String] = [:]) async throws -> Data {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http" else { throw NuzevaError("That is not a web address: \(url)") }
        var r = URLRequest(url: u)
        r.setValue("Mozilla/5.0 (Macintosh) \(Nuzeva.userAgent)", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await session.data(for: r)
        if let h = response as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw NuzevaError("\(u.host ?? "Server") answered \(h.statusCode)") }
        guard data.count < 40_000_000 else { throw NuzevaError("\(u.host ?? "Server") sent too much data") }
        return data
    }
}

/// Bundled read-only files (Earth textures, country shapes). Looks in the app first, then in the source tree for tests.
public enum Assets {
    public static func url(_ name: String) -> URL? {
        var roots: [URL] = []
        if let env = ProcessInfo.processInfo.environment["NUZEVA_RESOURCES"] { roots.append(URL(fileURLWithPath: env)) }
        if let r = Bundle.main.resourceURL { roots.append(r) }
        if let x = Bundle.main.executableURL?.resolvingSymlinksInPath() { roots.append(x.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")) }
        roots.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources"))
        return roots.map { $0.appendingPathComponent(name) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

public extension String {
    func matches(_ pattern: String, options: NSRegularExpression.Options = []) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = self as NSString
        return re.matches(in: self, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }
    func replacing(pattern: String, with template: String, options: NSRegularExpression.Options = []) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return self }
        return re.stringByReplacingMatches(in: self, range: NSRange(location: 0, length: (self as NSString).length), withTemplate: template)
    }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func clipped(_ n: Int) -> String { count <= n ? self : String(prefix(n)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" }
}
