import Foundation
import NuzevaCore

/// Desk records in one file per kind. Safe to use from any thread.
public final class DeskStore: @unchecked Sendable {
    public let device: String
    private let lock = NSRecursiveLock()
    private var place: URL, open = true, changed: (@Sendable (String) -> Void)?
    private var records: [String: [String: DeskRecord]] = [:]
    private var counter = 0
    public var folder: URL { lock.withLock { place } }
    public var writable: Bool { get { lock.withLock { open } } set { lock.withLock { open = newValue } } }
    /// Called after a change, never while the lock is held.
    public var onChange: (@Sendable (String) -> Void)? { get { lock.withLock { changed } } set { lock.withLock { changed = newValue } } }
    /// Call with the lock held, so the drive cannot go away between the check and the write.
    private func requireOpen() throws { guard open else { throw NuzevaError("The data drive is not connected, so nothing can be changed right now.") } }

    public init(folder: URL, device: String) {
        place = folder; self.device = device
        load()
    }
    private func load() {
        records = [:]; counter = 0
        for f in (try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" && !f.lastPathComponent.contains("unreadable") {
            guard let list = SafeFile.load([DeskRecord].self, from: f) else { continue }
            for r in list { records[r.kind, default: [:]][r.id] = r; counter = max(counter, r.rev) }
        }
    }
    public var rev: Int { lock.withLock { counter } }

    private func persist(_ kind: String) throws {
        let list = (records[kind] ?? [:]).values.sorted { $0.id < $1.id }
        try SafeFile.save(list, to: place.appendingPathComponent("\(kind).json"))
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
        guard !items.isEmpty else { return }
        try lock.withLock {
            try requireOpen()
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
        try lock.withLock {
            try requireOpen()
            guard var r = records[T.kind]?[id] else { return }
            counter += 1
            r.deleted = true; r.updated = max(Date(), r.updated.addingTimeInterval(0.001)); r.device = device; r.rev = counter
            records[T.kind]![id] = r
            try persist(T.kind)
        }
        onChange?(T.kind)
    }

    public func since(_ rev: Int) -> [DeskRecord] { lock.withLock { records.values.flatMap(\.values).filter { $0.rev > rev } }.sorted { $0.rev < $1.rev } }
    /// The number the records are at and those above rev, read in one step, so nothing falls between the two. Throws while the drive is away.
    public func changes(since rev: Int) throws -> (rev: Int, records: [DeskRecord]) { try lock.withLock { try requireOpen(); return (counter, since(rev)) } }
    public func everything() -> [DeskRecord] { since(-1) }

    /// Takes records from another Mac. Returns how many replaced ours.
    @discardableResult
    public func merge(_ incoming: [DeskRecord]) throws -> Int {
        var touched: Set<String> = [], taken = 0
        try lock.withLock {
            try requireOpen()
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
    /// Same items and metadata on both sides, whatever the local revision numbers are.
    public func digest() -> String {
        let lines = lock.withLock { records.values.flatMap(\.values) }.map { "\($0.kind)|\($0.id)|\(Int64(($0.updated.timeIntervalSince1970 * 1000).rounded()))|\($0.device)|\($0.deleted)" }.sorted()
        return Hash.sha256(Data(lines.joined(separator: "\n").utf8))
    }
    /// Full content hash over every SecondBrain desk record's actual body (sorted keys), kind, id, and deletion state.
    public func contentDigest() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let all = lock.withLock { records.values.flatMap(\.values) }
        let lines = all.map { r -> String in
            let bodyData = (try? enc.encode(r.body)) ?? Data()
            let bodyHash = Hash.sha256(bodyData)
            return "\(r.kind)|\(r.id)|\(r.deleted)|\(bodyHash)"
        }.sorted()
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
        var out: [DeskRecord] = []
        let touched = Set(incoming.map(\.kind))
        guard touched.allSatisfy({ $0.range(of: "^[a-z][a-z0-9-]{0,40}$", options: .regularExpression) != nil }) else { throw NuzevaError("That kind of item is not allowed.") }
        try lock.withLock {
            try requireOpen()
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
    /// Moves to another folder with the records held now, so a change made during the copy comes along. commit runs last; if it fails nothing moved.
    func carry(to url: URL, commit: () throws -> Void) throws {
        try lock.withLock { let old = place; place = url; do { for k in records.keys { try persist(k) }; try commit() } catch { place = old; throw error } }
    }
    /// Changes the folder and whether it can be written in one step.
    public func switchFolder(_ url: URL, writable: Bool) { lock.withLock { place = url; open = writable; load() } }
}
