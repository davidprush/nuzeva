import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain

public struct AdoptSources: Sendable, Equatable {
    public var nuzehub: URL?, export: [URL] = [], vault: URL?, wiki: URL?
    public init(nuzehub: URL? = nil, export: [URL] = [], vault: URL? = nil, wiki: URL? = nil) { self.nuzehub = nuzehub; self.export = export; self.vault = vault; self.wiki = wiki }
}

public struct AdoptReport: Codable, Sendable, Equatable {
    public struct Line: Codable, Sendable, Equatable, Identifiable { public var id: String { title }; public var title: String, detail: String, state: String
        public init(_ t: String, _ d: String, _ s: String) { title = t; detail = d; state = s } }
    public var at = Date(), lines: [Line] = [], notes = 0, attachments = 0, transcripts = 0, secret = 0, vaultBytes: Int64 = 0, vaultDigest = ""
    public var desk: [String: Int] = [:], needsLook: [String] = [], keysFound: [String] = [], gitSync = false, problems: [String] = [], snapshotID: String?, finished = false
    public init() {}
}

/// Looks at existing data without writing anything, then adopts it. The vault, transcripts and Wikipedia file stay where they are.
/// NuzeHub's desk data is copied, because the format is different. Originals are never changed or deleted.
public enum Adopter {
    /// Usual places, so most people do not need to pick folders.
    public static func suggest(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AdoptSources {
        let fm = FileManager.default; var s = AdoptSources()
        func first(_ list: [String]) -> URL? { list.map { home.appendingPathComponent($0) }.first { fm.fileExists(atPath: $0.path) } }
        s.vault = first(["SecondBrain", "Documents/SecondBrain"])
        s.nuzehub = first(["NuzeHub/data/instance.json", "nuzehub/data/instance.json", "Documents/NuzeHub/data/instance.json", "Projects/nuzehub/data/instance.json", "Library/Application Support/NuzeHub/data/instance.json"])
        s.wiki = first(["SecondBrain-data/wiki/wikipedia.sqlite"])
        for v in VolumeInfo.external() {
            let root = URL(fileURLWithPath: v.path)
            func ext(_ l: [String]) -> URL? { l.map { root.appendingPathComponent($0) }.first { fm.fileExists(atPath: $0.path) } }
            if s.vault == nil { s.vault = ext(["SecondBrain"]) }
            if s.nuzehub == nil { s.nuzehub = ext(["NuzeHub/data/instance.json", "nuzehub/data/instance.json"]) }
            if s.wiki == nil { s.wiki = ext(["SecondBrain-data/wiki/wikipedia.sqlite", "wiki/wikipedia.sqlite"]) }
        }
        return s
    }

    static func instanceFile(_ u: URL) -> URL? {
        let fm = FileManager.default; var dir: ObjCBool = false
        guard fm.fileExists(atPath: u.path, isDirectory: &dir) else { return nil }
        if !dir.boolValue { return u }
        return [u.appendingPathComponent("instance.json"), u.appendingPathComponent("data/instance.json")].first { fm.fileExists(atPath: $0.path) }
    }

    // MARK: Dry run
    public static func dryRun(_ s: AdoptSources) -> AdoptReport {
        var r = AdoptReport()
        if let hub = s.nuzehub {
            do {
                guard let f = instanceFile(hub) else { throw NuzevaError("No instance.json was found there.") }
                let imp = try NuzeHubImport(data: try Data(contentsOf: f))
                r.desk = imp.counts; r.keysFound = imp.keys.keys.sorted()
                r.lines.append(.init("NuzeHub data folder", "found: feeds \(imp.feeds.count), topics \(imp.topics.count), tasks \(imp.tasks.count), saved \(imp.saved.count)", "READY"))
            } catch { r.lines.append(.init("NuzeHub data folder", error.localizedDescription, "PROBLEM")); r.problems.append("NuzeHub: \(error.localizedDescription)") }
        } else { r.lines.append(.init("NuzeHub data folder", "choose the folder, or skip", "SKIPPED")) }
        for e in s.export {
            do { let imp = try NuzeHubImport(data: try Data(contentsOf: e)); r.lines.append(.init("NuzeHub export", "\(e.lastPathComponent): \(imp.total) items", "READY")); r.desk.merge(imp.counts) { max($0, $1) } }
            catch { r.lines.append(.init("NuzeHub export", "\(e.lastPathComponent) could not be read", "PROBLEM")); r.problems.append("\(e.lastPathComponent): \(error.localizedDescription)") }
        }
        if let v = s.vault {
            do {
                let scan = try scanVault(v)
                r.notes = scan.notes; r.attachments = scan.attachments; r.transcripts = scan.transcripts; r.secret = scan.secret; r.vaultBytes = scan.bytes; r.vaultDigest = scan.digest; r.needsLook = scan.odd
                r.gitSync = FileManager.default.fileExists(atPath: v.appendingPathComponent(".git").path)
                r.lines.append(.init("SecondBrain vault", "found: \(scan.notes) notes, \(scan.attachments) attachments", "READY"))
                r.lines.append(.init("Transcript store", scan.transcripts == 0 ? "none in this vault" : "found: \(scan.transcripts) transcripts", scan.transcripts == 0 ? "SKIPPED" : "READY"))
            } catch { r.lines.append(.init("SecondBrain vault", error.localizedDescription, "PROBLEM")); r.problems.append("Vault: \(error.localizedDescription)") }
        } else { r.lines.append(.init("SecondBrain vault", "choose the folder, or skip", "SKIPPED")) }
        if let w = s.wiki {
            do {
                let n = try SQLite(w, readOnly: true).run("SELECT value FROM meta WHERE key='articles'").first?.text("value") ?? "?"
                r.lines.append(.init("Offline Wikipedia", "found: \(n) articles", "READY"))
            } catch { r.lines.append(.init("Offline Wikipedia", "that file is not a Wikipedia library", "PROBLEM")); r.problems.append("Wikipedia: \(error.localizedDescription)") }
        } else { r.lines.append(.init("Offline Wikipedia", "choose the library file, or skip", "SKIPPED")) }
        r.lines.append(.init("Notes needing a look", r.needsLook.isEmpty ? "none" : "\(r.needsLook.count) with unreadable front matter, kept as is", r.needsLook.isEmpty ? "READY" : "REVIEW"))
        return r
    }

    struct VaultScan { var notes = 0, attachments = 0, transcripts = 0, secret = 0, bytes: Int64 = 0, digest = "", odd: [String] = [] }
    /// Reads only. No cache, no index and no hidden file is left behind.
    static func scanVault(_ root: URL) throws -> VaultScan {
        let none = FileManager.default.temporaryDirectory.appendingPathComponent("nuzeva-dry-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: none) }
        let v = Vault(root: root, support: none, device: "dry run"), files = try v.scan()
        var s = VaultScan()
        for (p, f) in files {
            s.bytes += f.size
            guard VaultRules.isNote(p) else { s.attachments += 1; continue }
            s.notes += 1
            let n = Note(path: p, text: String(decoding: (try? v.read(p)) ?? Data(), as: UTF8.self), sha: f.sha, modified: f.modified)
            if n.isTranscript { s.transcripts += 1 }; if n.privacy == .secret { s.secret += 1 }; if n.needsLook { s.odd.append(p) }
        }
        s.digest = Vault.digest(files.mapValues(\.sha)); s.odd.sort()
        return s
    }

    // MARK: Adopt
    /// Snapshot first, then desk data, then a check that the vault is byte for byte what the dry run saw.
    public static func adopt(_ s: AdoptSources, paths: AppPaths, dataFolder: URL, device: String, expecting: AdoptReport? = nil) throws -> (DataStore, AdoptReport) {
        var r = dryRun(s)
        guard r.problems.isEmpty else { throw NuzevaError(r.problems.joined(separator: "\n")) }
        if let e = expecting, e.vaultDigest != r.vaultDigest { throw NuzevaError("The vault changed since the dry run. Look at the new count, then continue.") }
        if let v = s.vault, (dataFolder.resolvingSymlinksInPath().path + "/").hasPrefix(v.resolvingSymlinksInPath().path + "/") { throw NuzevaError("Choose a data folder outside the vault.") }
        let store = try DataStore.create(paths: paths, dataFolder: dataFolder, adoptVault: s.vault, wiki: s.wiki, device: device, starter: false)
        r.snapshotID = try Snapshots(dataFolder: dataFolder).take(vault: store.vault, desk: store.desk.folder, reason: "before adoption").id
        let before = try store.vault.scan().mapValues(\.sha)
        guard s.vault == nil || Vault.digest(before) == r.vaultDigest else { throw NuzevaError("The vault changed while it was being adopted. Nothing was written to it. Run the dry run again.") }
        for f in [s.nuzehub.flatMap(instanceFile)].compactMap({ $0 }) + s.export {
            let imp = try NuzeHubImport(data: try Data(contentsOf: f))
            try imp.write(to: store)
            // The whole file is kept too, without its secrets, so nothing NuzeHub knew is lost even where Nuzeva has no place for it.
            try SafeFile.write(try Coding.encoder.encode(imp.withoutSecrets), to: dataFolder.appendingPathComponent("imports/\(Clock.format(Date(), "yyyyMMdd-HHmmss"))-\(f.lastPathComponent)"), permissions: 0o600)
        }
        try store.seedDesk()
        // Every file that was there must still be there, byte for byte. NuzeHub notes may have been added beside them.
        let after = try store.vault.scan()
        if let bad = before.first(where: { after[$0.key]?.sha != $0.value }) { throw NuzevaError("\(bad.key) does not match the dry run. The snapshot \(r.snapshotID ?? "") holds the state before adoption.") }
        for i in r.lines.indices where r.lines[i].state == "READY" { r.lines[i].state = r.lines[i].title.hasPrefix("NuzeHub") ? "IMPORTED" : "ADOPTED" }
        r.finished = true
        try SafeFile.save(r, to: dataFolder.appendingPathComponent("adoption-report.json"))
        return (store, r)
    }

    /// Adds a NuzeHub file or export to a store that is already in use. Items already here are left alone.
    public static func importDesk(_ file: URL, into store: DataStore) throws -> Int {
        try store.requireWritable()
        let imp = try NuzeHubImport(data: try Data(contentsOf: file)); try imp.write(to: store)
        try SafeFile.writeDurable(try Coding.encoder.encode(imp.withoutSecrets), to: store.dataURL.appendingPathComponent("imports/\(Clock.format(Date(), "yyyyMMdd-HHmmss"))-\(file.lastPathComponent)"), permissions: 0o600)
        return imp.total
    }

    /// Finds the old 10-minute Git sync, so it can be turned off from Nuzeva. Nothing is changed here.
    public static func gitSyncAgents(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [(label: String, file: URL)] {
        let dir = home.appendingPathComponent("Library/LaunchAgents")
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).compactMap { u in
            guard u.pathExtension == "plist", let d = NSDictionary(contentsOf: u), let label = d["Label"] as? String else { return nil }
            let args = ((d["ProgramArguments"] as? [String]) ?? []).joined(separator: " ")
            return args.contains("sb-sync") || label.contains("sb-sync") ? (label, u) : nil
        }
    }
    public static func turnOffGitSync(_ label: String) throws {
        for a in [["bootout", "gui/\(getuid())/\(label)"], ["disable", "gui/\(getuid())/\(label)"]] {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = a; p.standardError = Pipe(); try p.run(); p.waitUntilExit()
            if a[0] == "disable", p.terminationStatus != 0 { throw NuzevaError("The old Git sync could not be turned off.") }
        }
    }
}
