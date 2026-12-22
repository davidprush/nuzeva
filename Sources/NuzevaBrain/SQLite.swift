import Foundation
import SQLite3
import NuzevaCore

public final class SQLite: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    public enum Value: Sendable { case text(String), int(Int64), real(Double), blob(Data), null }
    public struct Row: Sendable {
        let columns: [String: Value]
        public func text(_ k: String) -> String { switch columns[k] { case .text(let s): return s; case .int(let i): return String(i); case .real(let d): return String(d); default: return "" } }
        public func int(_ k: String) -> Int { switch columns[k] { case .int(let i): return Int(i); case .text(let s): return Int(s) ?? 0; case .real(let d): return Int(d); default: return 0 } }
        public func real(_ k: String) -> Double { switch columns[k] { case .int(let i): return Double(i); case .real(let d): return d; default: return 0 } }
        public func blob(_ k: String) -> Data { if case .blob(let d) = columns[k] { return d }; return Data() }
    }
    /// Existing libraries are opened read-only and immutable: nothing is ever written beside them.
    public init(_ url: URL, readOnly: Bool = false) throws {
        let rc: Int32
        if readOnly {
            let path = url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
            rc = sqlite3_open_v2("file:\(path)?mode=ro&immutable=1", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX, nil)
        } else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            rc = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        }
        guard rc == SQLITE_OK else { let m = message; sqlite3_close(db); db = nil; throw NuzevaError("Could not open \(url.lastPathComponent): \(m)") }
        sqlite3_busy_timeout(db, 4000)
    }
    deinit { sqlite3_close(db) }
    var message: String { db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database" }

    @discardableResult
    public func run(_ sql: String, _ args: [Value] = []) throws -> [Row] {
        try lock.withLock {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw NuzevaError("Search index: \(message)") }
            defer { sqlite3_finalize(st) }
            for (i, a) in args.enumerated() {
                let n = Int32(i + 1)
                switch a {
                case .text(let s): sqlite3_bind_text(st, n, s, -1, Self.transient)
                case .int(let v): sqlite3_bind_int64(st, n, v)
                case .real(let v): sqlite3_bind_double(st, n, v)
                case .blob(let d): _ = d.withUnsafeBytes { sqlite3_bind_blob(st, n, $0.baseAddress, Int32(d.count), Self.transient) }
                case .null: sqlite3_bind_null(st, n)
                }
            }
            var rows: [Row] = []
            while true {
                let rc = sqlite3_step(st)
                if rc == SQLITE_DONE { return rows }
                guard rc == SQLITE_ROW else { throw NuzevaError("Search index: \(message)") }
                var c: [String: Value] = [:]
                for i in 0..<sqlite3_column_count(st) {
                    let name = String(cString: sqlite3_column_name(st, i))
                    switch sqlite3_column_type(st, i) {
                    case SQLITE_INTEGER: c[name] = .int(sqlite3_column_int64(st, i))
                    case SQLITE_FLOAT: c[name] = .real(sqlite3_column_double(st, i))
                    case SQLITE_TEXT: c[name] = .text(String(cString: sqlite3_column_text(st, i)))
                    case SQLITE_BLOB: c[name] = .blob(sqlite3_column_blob(st, i).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(st, i))) } ?? Data())
                    default: c[name] = .null
                    }
                }
                rows.append(Row(columns: c))
            }
        }
    }
    public func transaction(_ work: () throws -> Void) throws {
        try lock.withLock { try run("BEGIN"); do { try work(); try run("COMMIT") } catch { _ = try? run("ROLLBACK"); throw error } }
    }
}
