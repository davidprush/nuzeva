import Foundation
import NuzevaCore

public struct FileStamp: Codable, Sendable, Equatable {
    public var sha: String, size: Int64, modified: Date
}

public enum SaveOutcome: Sendable, Equatable {
    case saved(sha: String)
    /// Someone else changed the file first. Theirs stayed in place and ours was kept beside it.
    case keptBoth(copy: String)
}

public enum VaultRules {
    static let skippedFolders: Set<String> = [".git", ".obsidian", ".trash", ".nuzeva"]
    /// Rejects anything that could leave the vault or touch hidden tool folders such as .git.
    public static func safe(_ rel: String) -> Bool {
        guard !rel.isEmpty, rel.utf8.count < 1000, !rel.hasPrefix("/"), !rel.contains("\0"), !rel.contains("\\") else { return false }
        return rel.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }
    public static func isNote(_ rel: String) -> Bool { rel.lowercased().hasSuffix(".md") }
    public static func fileName(_ title: String) -> String {
        let clean = title.replacing(pattern: #"[\\/:*?"<>|#^\[\]\x00-\x1f]"#, with: " ").replacing(pattern: #"\s+"#, with: " ").trimmed
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return String((clean.isEmpty ? "Untitled" : clean).prefix(120)).trimmed
    }
}

/// Plain files in a folder. Every write checks what is on disk first, so Obsidian, an old Git sync or another Mac
/// can use the same folder without anything being silently overwritten.
public final class Vault: @unchecked Sendable {
    public let root: URL
    public let history: VersionStore
    public let trash: URL
    public let device: String
    private let lock = NSRecursiveLock()
    private var stamps: [String: FileStamp] = [:]
    private var _writable = true
    private let stampFile: URL?

    /// False while a mirror detach freeze is active; blocks every vault write path atomically.
    public var writable: Bool {
        get { lock.withLock { _writable } }
        set { lock.withLock { _writable = newValue } }
    }
    private func requireWritable() throws {
        guard _writable else {
            throw NuzevaError("Writes are frozen while Nuzeva verifies a mirror detach.")
        }
    }

    public init(root: URL, support: URL, stampFile: URL? = nil, device: String) {
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
        self.device = device
        history = VersionStore(root: support.appendingPathComponent("versions", isDirectory: true))
        trash = support.appendingPathComponent("trash", isDirectory: true)
        self.stampFile = stampFile
        if let stampFile { stamps = SafeFile.load([String: FileStamp].self, from: stampFile) ?? [:] }
    }

    public func url(_ rel: String) -> URL { root.appendingPathComponent(rel) }
    public var isPresent: Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: root.path, isDirectory: &d) && d.boolValue }

    /// Lists every file with its content hash. Unchanged files are not read again unless `fresh` is true.
    public func scan(fresh: Bool = false) throws -> [String: FileStamp] {
        guard isPresent else { throw NuzevaError("The vault folder is not available.") }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var unread: [String] = []
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .producesRelativePathURLs], errorHandler: { u, _ in unread.append(u.lastPathComponent); return true }) else { throw NuzevaError("The vault folder could not be read.") }
        let old = lock.withLock { stamps }
        var next: [String: FileStamp] = [:]
        while let item = walker.nextObject() as? URL {
            let v = try? item.resourceValues(forKeys: keys)
            if v?.isDirectory == true { if VaultRules.skippedFolders.contains(item.lastPathComponent) { walker.skipDescendants() }; continue }
            guard v?.isRegularFile == true, v?.isSymbolicLink != true else { continue }
            let rel = item.relativePath.precomposedStringWithCanonicalMapping
            guard VaultRules.safe(rel) else { continue }
            let size = Int64(v?.fileSize ?? 0), modified = v?.contentModificationDate ?? .distantPast
            if !fresh, let o = old[rel], o.size == size, abs(o.modified.timeIntervalSince(modified)) < 0.0001 { next[rel] = o; continue }
            guard let sha = try? Hash.file(item) else { if let o = old[rel] { next[rel] = o }; continue }
            next[rel] = FileStamp(sha: sha, size: size, modified: modified)
            if VaultRules.isNote(rel), size < 4_000_000, let data = try? Data(contentsOf: item) { history.keep(data, sha: sha, path: rel, origin: old[rel] == nil ? "found" : "outside edit") }
        }
        // A folder that could not be read is not the same as a deleted one, so what was known about it stays.
        if !unread.isEmpty { for (k, v) in old where next[k] == nil && k.split(separator: "/").dropLast().contains(where: { unread.contains(String($0)) }) { next[k] = v } }
        guard isPresent else { throw NuzevaError("The vault folder went away during the scan.") }
        lock.withLock { stamps = next }
        if let stampFile { try? SafeFile.save(next, to: stampFile) }
        return next
    }

    public func read(_ rel: String) throws -> Data {
        guard VaultRules.safe(rel) else { throw NuzevaError("That path is not allowed.") }
        return try Data(contentsOf: url(rel))
    }
    public func text(_ rel: String) throws -> String { String(decoding: try read(rel), as: UTF8.self) }
    public func shaOnDisk(_ rel: String) -> String? { guard VaultRules.safe(rel) else { return nil }; return try? Hash.file(url(rel)) }
    public func exists(_ rel: String) -> Bool { FileManager.default.fileExists(atPath: url(rel).path) }
    /// macOS disks usually ignore case, so "a.md" can match "A.md". This tells them apart.
    public func existsExactly(_ rel: String) -> Bool {
        let u = url(rel)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: u.deletingLastPathComponent().path) else { return false }
        let want = u.lastPathComponent.precomposedStringWithCanonicalMapping
        return names.contains { $0.precomposedStringWithCanonicalMapping == want }
    }

    /// expected is the hash the caller last saw, or nil when it believes the file is new.
    @discardableResult
    public func save(_ data: Data, to rel: String, expected: String?, from who: String? = nil) throws -> SaveOutcome {
        guard VaultRules.safe(rel) else { throw NuzevaError("That file name is not allowed: \(rel)") }
        guard isPresent else { throw NuzevaError("The vault folder is not available, so nothing was written.") }
        return try lock.withLock {
            try requireWritable()
            let sha = Hash.sha256(data)
            let current = exists(rel) ? shaOnDisk(rel) : nil
            if current == sha { return .saved(sha: sha) }
            if let current, current != expected {
                let copy = freeName(for: rel, tag: "\(who ?? device) \(Clock.format(Date(), "yyyy-MM-dd HH.mm"))")
                try put(data, sha: sha, rel: copy, origin: "both kept")
                return .keptBoth(copy: copy)
            }
            if current != nil, VaultRules.isNote(rel), let before = try? Data(contentsOf: url(rel)) { history.keep(before, sha: current!, path: rel, origin: "before edit") }
            try put(data, sha: sha, rel: rel, origin: who ?? "edit")
            return .saved(sha: sha)
        }
    }

    private func put(_ data: Data, sha: String, rel: String, origin: String) throws {
        let u = url(rel)
        try SafeFile.write(data, to: u)
        guard (try? Hash.file(u)) == sha else { throw NuzevaError("\(rel) did not read back correctly after saving.") }
        if VaultRules.isNote(rel) { history.keep(data, sha: sha, path: rel, origin: origin) }
        let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        stamps[rel] = FileStamp(sha: sha, size: Int64(v?.fileSize ?? data.count), modified: v?.contentModificationDate ?? Date())
    }

    public func freeName(for rel: String, tag: String) -> String {
        let ext = (rel as NSString).pathExtension, stem = (rel as NSString).deletingPathExtension
        let clean = VaultRules.fileName(tag)
        for i in 1... { let c = "\(stem) (\(clean)\(i > 1 ? " \(i)" : ""))" + (ext.isEmpty ? "" : ".\(ext)"); if !exists(c) { return c } }
        return rel
    }

    public func newPath(folder: String, title: String) -> String {
        let name = VaultRules.fileName(title), dir = folder.isEmpty ? "" : folder + "/"
        var rel = "\(dir)\(name).md"; var i = 2
        while exists(rel) { rel = "\(dir)\(name) (\(i)).md"; i += 1 }
        return rel
    }

    /// Deleting always moves to the trash folder in the data store. The original goes only after the copy reads back the same.
    @discardableResult
    public func moveToTrash(_ rel: String) throws -> URL? {
        guard VaultRules.safe(rel) else { throw NuzevaError("That path is not allowed.") }
        return try lock.withLock {
            try requireWritable()
            guard existsExactly(rel) else { return nil }
            let target = trash.appendingPathComponent(Clock.format(Date(), "yyyy-MM-dd-HHmmss") + "-" + String(ULID.make().suffix(4))).appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url(rel), to: target)
            guard try Hash.file(target) == Hash.file(url(rel)) else { throw NuzevaError("The trash copy did not match, so \(rel) was not deleted.") }
            try FileManager.default.removeItem(at: url(rel))
            stamps[rel] = nil
            return target
        }
    }

    public func rename(_ from: String, to: String) throws {
        guard VaultRules.safe(from), VaultRules.safe(to) else { throw NuzevaError("That file name is not allowed.") }
        try lock.withLock {
            try requireWritable()
            guard existsExactly(from) else { throw NuzevaError("\(from) is no longer there.") }
            if from.lowercased() != to.lowercased(), exists(to) { throw NuzevaError("A file named \(to) already exists.") }
            try FileManager.default.createDirectory(at: url(to).deletingLastPathComponent(), withIntermediateDirectories: true)
            if Darwin.rename(url(from).path, url(to).path) != 0 { throw NuzevaError("Could not rename: \(String(cString: strerror(errno)))") }
            stamps[to] = stamps[from]; stamps[from] = nil
        }
    }

    public static func digest(_ files: [String: String]) -> String {
        Hash.sha256(Data(files.keys.sorted().map { "\($0)\t\(files[$0]!)" }.joined(separator: "\n").utf8))
    }

    public static let paraFolders = ["00 Inbox", "10 Projects", "20 Areas", "30 Resources", "40 Archives", "Daily", "Templates", "Attachments"]
    public static func createFresh(at root: URL) throws {
        for f in paraFolders { try FileManager.default.createDirectory(at: root.appendingPathComponent(f), withIntermediateDirectories: true) }
        for (name, body) in StarterVault.files where !FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) { try SafeFile.write(Data(body.utf8), to: root.appendingPathComponent(name)) }
    }
}

enum StarterVault {
    static let files: [String: String] = [
        "Templates/Daily.md": "---\ntitle: \"{{date:YYYY-MM-DD}}\"\ncreated: \"{{date:YYYY-MM-DDTHH:mm:ssZ}}\"\npara: areas\ntags: [\"daily\"]\nprivacy: local\nsource: nuzeva\n---\n\n## Focus\n\n## Tasks\n- [ ] \n\n## Log\n",
        "Templates/Note.md": "---\nid: \"{{id}}\"\ntitle: \"{{title}}\"\ncreated: \"{{date:YYYY-MM-DDTHH:mm:ssZ}}\"\nupdated: \"{{date:YYYY-MM-DDTHH:mm:ssZ}}\"\npara: inbox\ntags: []\nprivacy: local\nsource: nuzeva\n---\n\n# {{title}}\n",
        "Templates/Meeting.md": "---\ntitle: \"{{title}}\"\ncreated: \"{{date:YYYY-MM-DDTHH:mm:ssZ}}\"\npara: projects\ntags: [\"meeting\"]\nprivacy: local\nsource: nuzeva\n---\n\n## Who\n\n## Notes\n\n## Actions\n- [ ] \n",
        "Templates/Project.md": "---\ntitle: \"{{title}}\"\ncreated: \"{{date:YYYY-MM-DDTHH:mm:ssZ}}\"\npara: projects\ntags: [\"project\"]\nprivacy: local\nstatus: active\nsource: nuzeva\n---\n\n## Goal\n\n## Done when\n- \n\n## Next actions\n- [ ] \n\n## Notes\n",
        "00 Inbox/Welcome to Nuzeva.md": "---\ntitle: Welcome to Nuzeva\npara: inbox\ntags: [\"start\"]\nprivacy: local\nsource: nuzeva\n---\n\n# Welcome to Nuzeva\n\nYour notes are plain Markdown files in this folder. Any editor can open them.\n\n- Link notes with double brackets, like [[How notes are organized]]\n- [ ] Write your first note\n- [ ] Open the GRAPH tab to see how notes connect\n",
        "30 Resources/How notes are organized.md": "---\ntitle: How notes are organized\npara: resources\ntags: [\"start\"]\nprivacy: local\nsource: nuzeva\n---\n\n# How notes are organized\n\n- **00 Inbox** is for quick captures.\n- **10 Projects** have an end.\n- **20 Areas** are ongoing.\n- **30 Resources** are reference.\n- **40 Archives** are finished.\n\nBack to [[Welcome to Nuzeva]].\n"
    ]
}

/// Keeps every note version Nuzeva has seen, compressed and stored once per content.
public final class VersionStore: @unchecked Sendable {
    public struct Entry: Codable, Sendable, Identifiable, Equatable { public var id: String { sha + String(at.timeIntervalSince1970) }; public var path: String, sha: String, at: Date, origin: String }
    let root: URL
    private let lock = NSLock()
    init(root: URL) { self.root = root }
    private func object(_ sha: String) -> URL { root.appendingPathComponent("objects/\(sha.prefix(2))/\(sha).lz") }
    private func log(_ path: String) -> URL { root.appendingPathComponent("log/\(Hash.sha256(Data(path.utf8)).prefix(24)).json") }

    public func keep(_ data: Data, sha: String, path: String, origin: String) {
        lock.withLock {
            let o = object(sha)
            if !FileManager.default.fileExists(atPath: o.path) {
                guard let packed = data.isEmpty ? Data() : try? (data as NSData).compressed(using: .lzfse) as Data else { return }
                guard (try? SafeFile.write(packed, to: o)) != nil else { return }
            }
            var list = SafeFile.load([Entry].self, from: log(path)) ?? []
            if list.last?.sha == sha { return }
            list.append(Entry(path: path, sha: sha, at: Date(), origin: origin))
            try? SafeFile.save(list, to: log(path))
        }
    }
    /// Adds earlier versions from somewhere else, in date order. Versions already here are left alone. Returns how many were new.
    public func absorb(_ found: [(at: Date, data: Data)], path: String, origin: String) -> Int {
        lock.withLock {
            var list = SafeFile.load([Entry].self, from: log(path)) ?? [], n = 0
            for f in found {
                let sha = Hash.sha256(f.data); if list.contains(where: { $0.sha == sha }) { continue }
                let o = object(sha)
                if !FileManager.default.fileExists(atPath: o.path) { guard let packed = f.data.isEmpty ? Data() : try? (f.data as NSData).compressed(using: .lzfse) as Data, (try? SafeFile.write(packed, to: o)) != nil else { continue } }
                list.append(Entry(path: path, sha: sha, at: f.at, origin: origin)); n += 1
            }
            if n > 0 { try? SafeFile.save(list.sorted { $0.at < $1.at }, to: log(path)) }
            return n
        }
    }
    public func entries(_ path: String) -> [Entry] { lock.withLock { (SafeFile.load([Entry].self, from: log(path)) ?? []).reversed() } }
    public func data(_ sha: String) -> Data? {
        guard let packed = try? Data(contentsOf: object(sha)) else { return nil }
        if packed.isEmpty { return Data() }
        guard let d = try? (packed as NSData).decompressed(using: .lzfse) as Data, Hash.sha256(d) == sha else { return nil }
        return d
    }
}
