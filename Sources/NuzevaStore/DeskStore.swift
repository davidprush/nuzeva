import Foundation
import NuzevaCore

/// Desk records in one file per kind. Safe to use from any thread.
public final class DeskStore: @unchecked Sendable {
    public private(set) var folder: URL
    public let device: String
    private let lock = NSRecursiveLock()
    private var records: [String: [String: DeskRecord]] = [:]
    private var counter = 0
    public var writable = true
    public var onChange: (@Sendable (String) -> Void)?

    public init(folder: URL, device: String) {
        self.folder = folder; self.device = device
        load()
    }
    private func load() {
        records = [:]; counter = 0
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" && !f.lastPathComponent.contains("unreadable") {
            guard let list = SafeFile.load([DeskRecord].self, from: f) else { continue }
            for r in list { records[r.kind, default: [:]][r.id] = r; counter = max(counter, r.rev) }
        }
    }
    public var rev: Int { lock.withLock { counter } }

    private func persist(_ kind: String) throws {
        let list = (records[kind] ?? [:]).values.sorted { $0.id < $1.id }
        try SafeFile.save(list, to: folder.appendingPathComponent("\(kind).json"))
    }

    public func all<T: DeskItem>(_ type: T.Type) -> [T] {
        lock.withLock { (records[T.kind] ?? [:]).values.filter { !$0.deleted } }.sorted { $0.id < $1.id }.compactMap { try? $0.body.decode(T.self) }
    }
    public func get<T: DeskItem>(_ type: T.Type, _ id: String) -> T? {
        guard let r = lock.withLock({ records[T.kind]?[id] }), !r.deleted else { return nil }
        return try? r.body.decode(T.self)
    }
    public func put<T: DeskItem>(_ item: T) throws { try put([item]) }
    public func put<T: DeskItem>(_ items: [T]) throws {
        guard writable else { throw NuzevaError("The data drive is not connected, so nothing can be changed right now.") }
        guard !items.isEmpty else { return }
        try lock.withLock {
            let before = records[T.kind]
            for item in items {
                let old = records[T.kind]?[item.id]
                var body = try JSON.from(item)
                if case .object(let o) = old?.body ?? .null, case .object(var n) = body { for (k, v) in o where n[k] == nil && !Self.known(k, in: n) { n[k] = v }; body = .object(n) }
                counter += 1
                records[T.kind, default: [:]][item.id] = DeskRecord(id: item.id, kind: T.kind, body: body, updated: max(Date(), (old?.updated ?? .distantPast).addingTimeInterval(0.001)), device: device, rev: counter)
            }
            do { try persist(T.kind) } catch { records[T.kind] = before; throw error }
        }
        onChange?(T.kind)
    }
    /// Optional fields that were cleared are absent from the new body, so only keys no current type uses are carried over.
    private static let optionalKeys: Set<String> = ["doneOn", "due", "end", "firedAt", "notePath", "sourceURL", "onceAt", "lastRun", "lastSync"]
    private static func known(_ key: String, in body: [String: JSON]) -> Bool { optionalKeys.contains(key) }

    public func delete<T: DeskItem>(_ type: T.Type, _ id: String) throws {
        guard writable else { throw NuzevaError("The data drive is not connected, so nothing can be changed right now.") }
        try lock.withLock {
            guard var r = records[T.kind]?[id] else { return }
            counter += 1
            r.deleted = true; r.updated = max(Date(), r.updated.addingTimeInterval(0.001)); r.device = device; r.rev = counter
            records[T.kind]![id] = r
            try persist(T.kind)
        }
        onChange?(T.kind)
    }

    public func since(_ rev: Int) -> [DeskRecord] { lock.withLock { records.values.flatMap(\.values).filter { $0.rev > rev } }.sorted { $0.rev < $1.rev } }
    public func everything() -> [DeskRecord] { since(-1) }

    /// Takes records from another Mac. Returns how many replaced ours.
    @discardableResult
    public func merge(_ incoming: [DeskRecord]) throws -> Int {
        guard writable else { throw NuzevaError("The data drive is not connected.") }
        var touched: Set<String> = [], taken = 0
        try lock.withLock {
            for r in incoming where r.kind.range(of: "^[a-z][a-z0-9-]{0,40}$", options: .regularExpression) != nil {
                if let mine = records[r.kind]?[r.id], !r.beats(mine) { continue }
                counter += 1
                var n = r; n.rev = counter
                records[r.kind, default: [:]][r.id] = n
                touched.insert(r.kind); taken += 1
            }
            for k in touched { try persist(k) }
        }
        touched.forEach { onChange?($0) }
        return taken
    }
    /// Same items and contents on both sides, whatever the local revision numbers are.
    public func digest() -> String {
        let lines = lock.withLock { records.values.flatMap(\.values) }.map { "\($0.kind)|\($0.id)|\(Int64(($0.updated.timeIntervalSince1970 * 1000).rounded()))|\($0.device)|\($0.deleted)" }.sorted()
        return Hash.sha256(Data(lines.joined(separator: "\n").utf8))
    }
    /// Brings back every record as it was in a saved copy, as a new change so other Macs follow. Newer items are left in place.
    public func restore(from saved: URL) throws -> Int {
        let old = DeskStore(folder: saved, device: device).everything(), now = Date()
        let back = lock.withLock { old.filter { r in let c = records[r.kind]?[r.id]; return c?.body != r.body || c?.deleted != r.deleted } }
        return back.isEmpty ? 0 : try merge(back.map { var r = $0; r.updated = now; r.device = device; return r })
    }
    /// Writes these records whatever is here now, as changes made on this Mac, so linked Macs follow. A record's own date is kept unless
    /// the one it replaces is as new. Either all of them are stored or none.
    @discardableResult
    public func overwrite(_ incoming: [DeskRecord]) throws -> [DeskRecord] {
        guard writable else { throw NuzevaError("The data drive is not connected, so nothing can be changed right now.") }
        var out: [DeskRecord] = []
        let touched = Set(incoming.map(\.kind))
        guard touched.allSatisfy({ $0.range(of: "^[a-z][a-z0-9-]{0,40}$", options: .regularExpression) != nil }) else { throw NuzevaError("That kind of item is not allowed.") }
        try lock.withLock {
            let before = records, was = counter
            for r in incoming {
                counter += 1
                var n = r; n.rev = counter; n.device = device
                if let mine = records[r.kind]?[r.id] { n.updated = max(r.updated, mine.updated.addingTimeInterval(0.001)) }
                records[r.kind, default: [:]][r.id] = n; out.append(n)
            }
            do { for k in touched.sorted() { try persist(k) } } catch { records = before; counter = was; for k in touched { try? persist(k) }; throw error }
        }
        touched.forEach { onChange?($0) }
        return out
    }
    public func switchFolder(_ url: URL) { lock.withLock { folder = url; load() } }
}
