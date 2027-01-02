import Foundation
import NuzevaCore

public struct Snapshot: Codable, Sendable, Identifiable, Equatable {
    public var id: String, at: Date, reason: String, files: [String: String], verified: Bool, notesOnly: Bool
}

/// Full copies of the vault and desk data. On one APFS drive macOS shares the blocks, so they take little room.
public struct Snapshots: Sendable {
    let root: URL
    public init(dataFolder: URL) { root = dataFolder.appendingPathComponent("snapshots", isDirectory: true) }
    public func folder(_ s: Snapshot) -> URL { root.appendingPathComponent(s.id) }

    public func list() -> [Snapshot] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .compactMap { SafeFile.load(Snapshot.self, from: $0.appendingPathComponent("manifest.json")) }.sorted { $0.at > $1.at }
    }

    @discardableResult
    public func take(vault: Vault, desk: URL?, reason: String, keep: Int = 14) throws -> Snapshot {
        guard vault.writable else {
            throw NuzevaError("Writes are frozen while Nuzeva verifies a mirror detach.")
        }
        let fm = FileManager.default
        let all = try vault.scan()
        let sameDrive = (try? PlaceRef(url: vault.root).volumeUUID) == (try? PlaceRef(url: root.deletingLastPathComponent()).volumeUUID)
        let bulk = all.filter { !VaultRules.isNote($0.key) }.reduce(Int64(0)) { $0 + $1.value.size }
        let notesOnly = !sameDrive && bulk > 2_000_000_000
        var id = Clock.format(Date(), "yyyy-MM-dd-HHmmss"), n = 2
        while fm.fileExists(atPath: root.appendingPathComponent(id).path) { id = Clock.format(Date(), "yyyy-MM-dd-HHmmss") + "-\(n)"; n += 1 }
        let dir = root.appendingPathComponent(id), work = root.appendingPathComponent(".making-\(id)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            var files: [String: String] = [:]
            for (rel, s) in all where !notesOnly || VaultRules.isNote(rel) {
                let dst = work.appendingPathComponent("vault/\(rel)")
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: vault.url(rel), to: dst)
                let sha = try Hash.file(dst)
                // A file edited during the copy is recorded as copied; anything else must match.
                guard sha == s.sha || sha == vault.shaOnDisk(rel) else { throw NuzevaError("The snapshot of \(rel) did not match.") }
                files[rel] = sha
            }
            if let desk, fm.fileExists(atPath: desk.path) { try fm.copyItem(at: desk, to: work.appendingPathComponent("desk")) }
            let snap = Snapshot(id: id, at: Date(), reason: reason, files: files, verified: true, notesOnly: notesOnly)
            try SafeFile.save(snap, to: work.appendingPathComponent("manifest.json"))
            if fm.fileExists(atPath: dir.path) { throw NuzevaError("A snapshot was already taken this second.") }
            try fm.moveItem(at: work, to: dir)
            for old in list().filter({ $0.reason == "nightly" }).dropFirst(keep) { try? fm.removeItem(at: folder(old)) }
            return snap
        } catch { try? fm.removeItem(at: work); throw error }
    }

    /// Brings back the snapshot's files. Newer notes that are not in it stay, and what was there is snapshotted first.
    public func restore(_ s: Snapshot, vault: Vault, desk: DeskStore?) throws -> Int {
        for (rel, sha) in s.files { guard try Hash.file(folder(s).appendingPathComponent("vault/\(rel)")) == sha else { throw NuzevaError("The snapshot is damaged at \(rel). Nothing was changed.") } }
        try take(vault: vault, desk: desk?.folder, reason: "before restore")
        var n = 0
        for (rel, sha) in s.files {
            let now = vault.exists(rel) ? vault.shaOnDisk(rel) : nil
            if now == sha { continue }
            try vault.save(try Data(contentsOf: folder(s).appendingPathComponent("vault/\(rel)")), to: rel, expected: now, from: "restore")
            n += 1
        }
        if let desk { n += try desk.restore(from: folder(s).appendingPathComponent("desk")) }
        return n
    }
}
