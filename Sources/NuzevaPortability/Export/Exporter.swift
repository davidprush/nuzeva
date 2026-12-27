import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain

/// Files in a vault, found without changing anything. (Vault.scan also updates its stamps and note history.)
struct VaultListing {
    struct Item { var path: String, size: Int64, modified: Date; var isNote: Bool { VaultRules.isNote(path) } }
    let items: [Item]
    init(_ vault: Vault) throws {
        guard vault.isPresent else { throw NuzevaError("The vault folder is not available.") }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]; var failed = false, out: [Item] = []
        guard let w = FileManager.default.enumerator(at: vault.root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .producesRelativePathURLs], errorHandler: { _, _ in failed = true; return true }) else { throw NuzevaError("The vault folder could not be read.") }
        while let u = w.nextObject() as? URL {
            guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true, v.isSymbolicLink != true else { continue }
            let rel = u.relativePath.precomposedStringWithCanonicalMapping; guard VaultRules.safe(rel) else { continue }
            out.append(Item(path: rel, size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate ?? .distantPast))
        }
        if failed { throw NuzevaError("Part of the vault folder could not be read, so nothing was done.") }
        items = out.sorted { $0.path < $1.path }
    }
}

enum NoteFacts {
    static func text(_ d: Data) -> String? { String(data: d, encoding: .utf8) }
    /// Secret when the header says so, in any case, also when the header is never closed.
    static func isSecret(_ text: String) -> Bool {
        let f = FrontMatter(text); func hit(_ s: String?) -> Bool { s?.lowercased() == "secret" }
        return hit(f.string("privacy")) || f.unreadable && text.components(separatedBy: "\n").prefix(40).contains { $0.lowercased().replacing(pattern: "[\\s\"']", with: "") == "privacy:secret" }
    }
    static func updated(_ text: String) -> Date? { Clock.date(FrontMatter(text).string("updated")) }
    static func id(_ text: String) -> String? { FrontMatter(text).string("id") }
}

/// Which desk records say something from a secret note.
enum Withheld {
    static func cites(_ j: JSON, _ secret: Set<String>) -> Bool { switch j { case .string(let s): return secret.contains(s); case .array(let a): return a.contains { cites($0, secret) }; case .object(let o): return o.values.contains { cites($0, secret) }; default: return false } }
    /// The record without anything from a secret note, or nil when all of it has to stay.
    static func open(_ r: DeskRecord, _ secret: Set<String>) -> DeskRecord? {
        guard !secret.isEmpty, cites(r.body, secret) else { return r }
        // A saved story only points at its note.
        if r.kind == "saved", case .object(var o) = r.body { o["notePath"] = nil; var r = r; r.body = .object(o); return cites(r.body, secret) ? nil : r }
        return nil
    }
}

/// Everything portability needs to know about the running Nuzeva.
public struct PortabilityContext: Sendable {
    public var store: DataStore, home: URL, prefs: JSON, prefsWritable: Bool
    /// "standalone", "primary" or "client".
    public var role: String
    public var secretsUnlocked: Bool, marks: MachineMarks
    public var tabs: Set<String>, models: Set<String>, browsers: Set<String>, build: String
    public init(store: DataStore, home: URL, prefs: JSON, prefsWritable: Bool = true, role: String = "standalone", secretsUnlocked: Bool = false, marks: MachineMarks, tabs: Set<String> = [], models: Set<String> = [], browsers: Set<String> = [], build: String = Nuzeva.build) {
        self.store = store; self.home = home; self.prefs = prefs; self.prefsWritable = prefsWritable; self.role = role; self.secretsUnlocked = secretsUnlocked; self.marks = marks; self.tabs = tabs; self.models = models; self.browsers = browsers; self.build = build
    }
    var ownWiki: URL { home.appendingPathComponent("wiki-own.sqlite") }
}

/// What there is to export, for the sheet.
public struct ExportSummary: Sendable, Equatable {
    public var desk: [DeskGroup: Int] = [:], notes = 0, secret = 0, attachments = 0, attachmentBytes: Int64 = 0, articles = 0
    public init() {}
}
public struct ExportReport: Sendable, Equatable {
    public var counts: Manifest.Counts, bytes: Int64, sha256: String, notes: [String]
    public var text: String { "Exported \(Count.of(counts.deskRecords, "desk item")) and \(Count.of(counts.notes, "note"))\(counts.attachments > 0 ? ", with \(Count.of(counts.attachments, "attachment"))" : ""). Integrity check passed." }
}
public enum Count { public static func of(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" } }

enum Exporter {
    static func summary(_ c: PortabilityContext) throws -> ExportSummary {
        var s = ExportSummary()
        for r in c.store.desk.everything() where !r.deleted { if let g = DeskGroup.byKind[r.kind] { s.desk[g, default: 0] += 1 } }
        let vault = c.store.vault
        for i in try VaultListing(vault).items {
            if !i.isNote { s.attachments += 1; s.attachmentBytes += i.size } else if let t = (try? vault.read(i.path)).flatMap(NoteFacts.text), NoteFacts.isSecret(t) { s.secret += 1 } else { s.notes += 1 }
        }
        s.articles = (try? OwnArticles.count(c.ownWiki)) ?? 0
        return s
    }

    static func export(_ c: PortabilityContext, scope: ExportScope, to url: URL, now: Date = Date(), progress: (Double) -> Void) throws -> ExportReport {
        guard !scope.isEmpty else { throw NuzevaError("Choose something to export first.") }
        if scope.secretNotes, !c.secretsUnlocked { throw NuzevaError("Unlock secret notes before including them.") }
        let fm = FileManager.default, scrub = PrivacyScrubber(c.marks), at = c.store.view, vault = at.vault; var check = PrivacyCheck(scrub)
        let work = fm.temporaryDirectory.appendingPathComponent("nuzeva-export-\(UUID().uuidString)", isDirectory: true); try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        var files: [Manifest.File] = [], sources: [String: URL] = [:], counts = Manifest.Counts(), notes: [String] = []
        func write(_ d: Data, _ path: String, updated: Date? = nil, modified: Date? = nil) throws {
            let u = work.appendingPathComponent(path); try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try d.write(to: u)
            files.append(.init(path: path, bytes: Int64(d.count), sha256: Hash.sha256(d), updated: updated?.timeIntervalSince1970, modified: modified?.timeIntervalSince1970)); sources[path] = u
        }
        if scope.settings {
            let p = PortableSettings.portable(c.prefs); if check.record("Settings", p) { try write(try Coding.encoder.encode(p), "settings/appearance.json") }
            try write(try Coding.encoder.encode(["keepAttachments": at.config.keepAttachments]), "settings/local.json")
        }
        // Notes. The whole vault is read once, also when only desk data is wanted, to know which notes are secret.
        let list = try VaultListing(vault).items; var secret: Set<String> = [], open: [String] = [], unread = 0
        for (n, i) in list.enumerated() where i.isNote {
            guard let d = try? vault.read(i.path) else { throw NuzevaError("\u{201C}\((i.path as NSString).lastPathComponent)\u{201D} could not be read, so the export stopped. No bundle was written.") }
            guard let t = NoteFacts.text(d) else { unread += 1; continue }
            if NoteFacts.isSecret(t) { secret.insert(i.path); if !scope.secretNotes { counts.secretNotesExcluded += 1; continue } }
            guard scope.notes else { continue }
            if check.note(i.path, t) { try write(d, "vault/\(i.path)", updated: NoteFacts.updated(t), modified: i.modified) }
            counts.notes += 1; open.append(i.path)
            progress(0.6 * Double(n) / Double(max(1, list.count)))
        }
        if !scope.notes { counts.secretNotesExcluded = 0 }
        if scope.attachments {
            for i in list where !i.isNote {
                let u = vault.url(i.path), out = "vault/\(i.path)"
                guard let d = try? Data(contentsOf: u, options: .mappedIfSafe) else { throw NuzevaError("\u{201C}\((i.path as NSString).lastPathComponent)\u{201D} could not be read, so the export stopped. No bundle was written.") }
                guard check.file(i.path, d) else { continue }
                files.append(.init(path: out, bytes: Int64(d.count), sha256: Hash.sha256(d), updated: nil, modified: i.modified.timeIntervalSince1970)); sources[out] = u; counts.attachments += 1
            }
        }
        if scope.history, scope.notes { try history(open, scope, vault, &check, write) }
        // Desk records.
        let shut = scope.secretNotes ? [] : secret, kinds = DeskGroup.allCases.filter(scope.desk.contains).flatMap(\.kinds), all = Dictionary(grouping: c.store.desk.everything(), by: \.kind); var gone = 0
        for k in kinds {
            var l: [DeskRecord] = []
            for r in (all[k] ?? []).sorted(by: { $0.id < $1.id }) {
                // Only the id of a deleted item is left, and nobody can edit that. One that says too much stays here.
                if r.deleted { if scrub.find(r.id).isEmpty { l.append(portable(r)) } else { gone += 1 }; continue }
                guard let o = Withheld.open(r, shut) else { counts.recordsWithheld += 1; continue }
                let p = portable(o); counts.deskRecords += 1
                // The name used in the greeting is exported on purpose, also when it is the account name.
                if check.record(title(p, scrub), .object(p.body.object.merging(["id": .string(p.id)]) { a, _ in a }), allowing: k == "prefs" ? ("displayName", .account) : nil) { l.append(p) }
            }
            try write(try Coding.encoder.encode(l), "desk/\(k).json")
        }
        if scope.wikiArticles {
            let a = try OwnArticles.read(c.ownWiki); counts.wikiArticles = a.count
            for x in a { _ = check.record("Added Wikipedia articles: \u{201C}\(scrub.clean(x.title).clipped(80))\u{201D}", try JSON.from(x)) }
            try write(try Coding.encoder.encode(a), "library/wiki-own.json")
        }
        try check.finish()
        // Every written text once more as a whole, in case something was put together from parts that say nothing alone.
        for f in files where !f.path.hasPrefix("vault/") || VaultRules.isNote(f.path) {
            let k = Set(scrub.find(String(decoding: try Data(contentsOf: sources[f.path]!), as: UTF8.self)).keys).subtracting([.account, .macName]).sorted()
            if !k.isEmpty { throw ExportBlocked(items: [.init(name: f.path, found: k.map(\.rawValue))]) }
        }

        if counts.secretNotesExcluded > 0 { notes.append("\(Count.of(counts.secretNotesExcluded, "secret note")) left out.") }
        if counts.recordsWithheld > 0 { notes.append("\(Count.of(counts.recordsWithheld, "desk item")) that quote a secret note left out.") }
        if gone > 0 { notes.append("\(Count.of(gone, "record")) of a deleted item left out because its id names this Mac or a path.") }
        if unread > 0 { notes.append("\(Count.of(unread, "note")) left out because the text is not UTF-8.") }

        files.sort { $0.path < $1.path }
        let m = Manifest(format: Manifest.format, schemaVersion: Manifest.schema, app: .init(name: "Nuzeva", version: Nuzeva.version, build: c.build), createdAt: Manifest.utc(now), exportedFrom: .init(role: c.role),
                         scope: .init(settings: scope.settings, deskKinds: kinds.sorted(), notes: scope.notes, secretNotes: scope.secretNotes, attachments: scope.attachments, noteHistory: scope.history && scope.notes, wikiOwnArticles: scope.wikiArticles, tombstones: true),
                         counts: counts, files: files, contentSHA256: Manifest.content(files), excluded: ExclusionPolicy.excluded)
        let e = Coding.encoder; e.outputFormatting.insert(.prettyPrinted); let md = try e.encode(m)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".nz-\(UUID().uuidString).tmp")
        do {
            let z = try ZipWriter(tmp); try z.add(Manifest.name, data: md)
            for (n, f) in files.enumerated() { try z.add(f.path, file: sources[f.path]!); progress(0.6 + 0.3 * Double(n) / Double(max(1, files.count))) }
            try z.finish(); _ = try OpenBundle(tmp)   // Reads the finished file back and checks every hash.
            if rename(tmp.path, url.path) != 0 { throw NuzevaError("The bundle could not be saved there.") }
        } catch { try? fm.removeItem(at: tmp); throw error }
        progress(1)
        return ExportReport(counts: counts, bytes: (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0, sha256: try Hash.file(url), notes: notes)
    }

    /// Without the Mac's name, its counters, what the last run said, and, for a deleted item, what was in it.
    static func portable(_ r: DeskRecord) -> DeskRecord {
        var b = r.deleted ? JSON.object([:]) : r.body; if case .object(var o) = b, r.kind != "notice", o["lastNote"] != nil { o["lastNote"] = .string(""); b = .object(o) }
        return DeskRecord(id: r.id, kind: r.kind, body: b, updated: r.updated, device: "export", deleted: r.deleted, rev: 0)
    }
    /// How an error names a desk item: its category, as in the sheet, and its title.
    private static func title(_ r: DeskRecord, _ scrub: PrivacyScrubber) -> String {
        let group = DeskGroup.byKind[r.kind]?.label ?? r.kind, t = ["title", "name", "symbol", "query", "text", "key", "url"].lazy.compactMap { r.body[$0]?.string?.trimmed }.first { !$0.isEmpty }
        return r.kind == "prefs" ? group : "\(group): \u{201C}\(scrub.clean(t ?? r.id).replacing(pattern: "\\s+", with: " ").clipped(80))\u{201D}"
    }

    private static func history(_ paths: [String], _ scope: ExportScope, _ vault: Vault, _ check: inout PrivacyCheck, _ write: (Data, String, Date?, Date?) throws -> Void) throws {
        var log: [PortableVersion] = [], done: Set<String> = []
        for p in paths { var bad: Set<PrivateKind> = []
            for e in vault.history.entries(p).reversed() {
                guard let d = vault.history.data(e.sha), let t = NoteFacts.text(d), scope.secretNotes || !NoteFacts.isSecret(t) else { continue }
                let f = check.scrub.find(t); if !f.isEmpty { bad.formUnion(f.keys); continue }
                let sha = Hash.sha256(d); if done.insert(sha).inserted { try write(d, "history/objects/\(sha).md", nil, nil) }
                log.append(PortableVersion(path: p, sha: sha, at: e.at))
            }
            check.add("Note history: \(p)", bad.sorted().map { "\($0.rawValue) (in an earlier version)" })
        }
        try write(try Coding.encoder.encode(log), "history/index.json", nil, nil)
    }
}
