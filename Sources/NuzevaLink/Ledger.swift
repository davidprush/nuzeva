import Foundation
import NuzevaCore
import NuzevaStore

/// The Primary's numbered list of files. Clients ask only for what changed since the number they last saw.
public final class Ledger: @unchecked Sendable {
    public struct Entry: Codable, Sendable, Equatable { public var sha: String?; public var rev: Int, size: Int64 }
    private struct Disk: Codable { var rev: Int, entries: [String: Entry] }
    private let file: URL, lock = NSRecursiveLock()
    private var disk: Disk, vanished: [String] = []
    /// Set when many files vanished at once. They are not removed from other Macs until the user agrees.
    public var held: [String] { lock.withLock { vanished } }

    public init(_ paths: AppPaths) { file = paths.file("ledger.json"); disk = SafeFile.load(Disk.self, from: file) ?? Disk(rev: 0, entries: [:]) }
    public var rev: Int { lock.withLock { disk.rev } }
    public func reset() { lock.withLock { disk = Disk(rev: disk.rev, entries: [:]); vanished = []; try? SafeFile.save(disk, to: file) } }

    /// asOf is the number this list had when the scan began. A file written or deleted since then is newer than the scan, so it is left alone.
    @discardableResult
    public func update(_ files: [String: FileStamp], allowMassDelete: Bool = false, asOf: Int = .max) -> Bool {
        lock.withLock {
            var changed = false
            for (p, s) in files where disk.entries[p]?.sha != s.sha && disk.entries[p]?.rev ?? 0 <= asOf { disk.rev += 1; disk.entries[p] = Entry(sha: s.sha, rev: disk.rev, size: s.size); changed = true }
            let live = disk.entries.filter { $0.value.sha != nil }
            let gone = live.filter { files[$0.key] == nil && $0.value.rev <= asOf }.map(\.key)
            if !allowMassDelete, Ledger.suspicious(gone: gone.count, of: live.count) { vanished = gone.sorted() }
            else { vanished = []; for p in gone { disk.rev += 1; disk.entries[p] = Entry(sha: nil, rev: disk.rev, size: 0); changed = true } }
            if changed { try? SafeFile.save(disk, to: file) }
            return changed
        }
    }
    public static func suspicious(gone: Int, of total: Int) -> Bool { gone > 0 && total >= 4 && (gone == total || (gone > 20 && gone * 2 > total)) }
    public func since(_ rev: Int) -> [String: Entry] { lock.withLock { disk.entries.filter { $0.value.rev > rev } } }
    public func live() -> [String: String] { lock.withLock { disk.entries.compactMapValues(\.sha) } }
    public func note(_ p: String, _ sha: String?, size: Int64) { lock.withLock { if disk.entries[p]?.sha != sha { disk.rev += 1; disk.entries[p] = Entry(sha: sha, rev: disk.rev, size: size); try? SafeFile.save(disk, to: file) } } }
}
