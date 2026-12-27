import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain

/// The record of one import, kept with the snapshot taken before it. It stays on this Mac.
public struct ImportBackup: Codable, Sendable, Equatable, Identifiable {
    /// applying means Nuzeva stopped in the middle, so Undo is offered at the next start.
    public enum State: String, Codable, Sendable { case applying, done, undone }
    public var id: String, at: Date, bundle: String, mode: ImportMode, state: State, rows: [PlanRow], notices: [String]
    /// What the snapshot holds.
    public var notes: Int, deskItems: Int
    var kinds: [String], addedRecords: [String], addedFiles: [String], doesFiles: Bool, doesSettings: Bool, doesArticles: Bool, keepAttachments: Bool?
    public var text: String {
        func n(_ f: (PlanRow) -> Int) -> Int { rows.reduce(0) { $0 + f($1) } }
        var p = ["\(n(\.add)) added", "\(n(\.update)) updated"]; if n(\.remove) > 0 { p.append("\(n(\.remove)) removed") }; if n(\.keep) > 0 { p.append("\(n(\.keep)) kept as they were here") }; if n(\.beside) > 0 { p.append("\(n(\.beside)) saved beside") }
        return "Imported: " + p.joined(separator: ", ") + "."
    }
}

/// The backups taken before imports: an ordinary snapshot with the settings file and the import's own record beside it.
struct BackupStore {
    let root: URL
    init(_ at: StoreView) { root = at.dataURL.appendingPathComponent("snapshots", isDirectory: true) }
    func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    func extra(_ id: String) -> URL { folder(id).appendingPathComponent("import", isDirectory: true) }
    func save(_ b: ImportBackup) throws { try SafeFile.save(b, to: extra(b.id).appendingPathComponent("backup.json"), permissions: 0o600) }
    func list() -> [ImportBackup] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { !$0.hasPrefix(".") }
            .compactMap { n in (try? Data(contentsOf: extra(n).appendingPathComponent("backup.json"))).flatMap { try? Coding.decoder.decode(ImportBackup.self, from: $0) }.flatMap { $0.id == n ? $0 : nil } }.sorted { $0.at > $1.at }
    }
    /// Checks every file of the snapshot against its hash and reads its desk records.
    func verified(_ id: String) throws -> (Snapshot, [DeskRecord]) {
        let bad = NuzevaError("The backup is damaged, so nothing was changed.")
        guard let d = try? Data(contentsOf: folder(id).appendingPathComponent("manifest.json")), let s = try? Coding.decoder.decode(Snapshot.self, from: d) else { throw bad }
        for (rel, sha) in s.files { guard (try? Hash.file(folder(id).appendingPathComponent("vault/\(rel)"))) == sha else { throw bad } }
        var l: [DeskRecord] = []; let desk = folder(id).appendingPathComponent("desk")
        for f in (try? FileManager.default.contentsOfDirectory(at: desk, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" && !f.lastPathComponent.contains("unreadable") { guard let d = try? Data(contentsOf: f), let r = try? Coding.decoder.decode([DeskRecord].self, from: d) else { throw bad }; l += r }
        return (s, l)
    }
}

struct ImportApplier {
    /// at is where this import or undo began. If the drive goes away it stops there, and never continues in the copy on the internal disk.
    let c: PortabilityContext, savePrefs: @Sendable (Data) async throws -> Void, at: StoreView
    init(c: PortabilityContext, savePrefs: @escaping @Sendable (Data) async throws -> Void) { self.c = c; self.savePrefs = savePrefs; at = c.store.view }
    private var store: DataStore { c.store }
    private var backups: BackupStore { BackupStore(at) }

    private func ready() throws {
        if c.role == "client" { throw ImportPlanner.clientRefusal }
        guard at.isReady else { throw NuzevaError("The data drive is not connected, so nothing can be imported right now.") }
    }

    func apply(_ bundle: OpenBundle, _ mode: ImportMode, only: Set<String>, now: Date, stopAfter: Int? = nil, progress: (Double) -> Void) async throws -> ImportBackup {
        try ready()
        let planner = ImportPlanner(c: c, bundle: bundle, now: now, at: at); var p = try planner.plan(mode, only: only); try room(p)
        // The backup comes first and is read back before anything changes.
        let failed = NuzevaError("The backup before import could not be made, so nothing was imported."); var b: ImportBackup
        do {
            let snap = try Snapshots(dataFolder: at.dataURL).take(vault: at.vault, desk: store.desk.folder, reason: "before import"), x = backups.extra(snap.id); try FileManager.default.createDirectory(at: x, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Planned again now, so an edit made while the snapshot was taken is part of the plan.
            p = try planner.plan(mode, only: only)
            var added: [String] = []; for case .write(_, let to, nil, _) in p.notes { added.append(to) }
            // A very large vault on another drive is snapshotted without attachments, so the ones about to change are copied here.
            for w in p.notes { let path: String; switch w { case .write(_, let to, _?, _): path = to; case .trash(let t): path = t; default: continue }
                if snap.files[path] == nil { let u = x.appendingPathComponent("files/\(path)"); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try FileManager.default.copyItem(at: at.vault.url(path), to: u) } }
            let ui = c.home.appendingPathComponent("ui.json"), raw = try (try? Data(contentsOf: ui)) ?? Coding.encoder.encode(c.prefs); try SafeFile.write(raw, to: x.appendingPathComponent("ui.json"), permissions: 0o600)
            if p.doesArticles { try SafeFile.save(try OwnArticles.read(c.ownWiki), to: x.appendingPathComponent("wiki-own.json")) }
            let (_, desk) = try backups.verified(snap.id)
            b = ImportBackup(id: snap.id, at: snap.at, bundle: bundle.name, mode: mode, state: .applying, rows: p.rows, notices: p.notices, notes: snap.files.keys.filter(VaultRules.isNote).count, deskItems: desk.filter { !$0.deleted }.count, kinds: p.kinds, addedRecords: p.added, addedFiles: added, doesFiles: !p.notes.isEmpty, doesSettings: p.prefs != nil, doesArticles: p.doesArticles, keepAttachments: p.keepAttachments == nil ? nil : at.config.keepAttachments)
            try backups.save(b)
        } catch { throw failed }
        progress(0.2)
        do {
            var done = 0
            for (n, w) in p.notes.enumerated() { try note(w, bundle); done += 1; if done == stopAfter { throw NuzevaError("stopped") }; progress(0.2 + 0.6 * Double(n) / Double(p.notes.count)) }
            for (path, l) in p.history { _ = at.vault.history.absorb(try l.map { ($0.at, try bundle.data("history/objects/\($0.sha).md")) }, path: path, origin: "import") }
            try store.desk.overwrite(p.desk)
            if p.doesArticles { try OwnArticles.write(p.articles, to: c.ownWiki, replacing: p.replaceArticles) }
            if let k = p.keepAttachments { try store.setKeepAttachments(k) }
            if let j = p.prefs { try await savePrefs(try Coding.encoder.encode(j)) }
            b.state = .done; try backups.save(b); progress(1); return b
        } catch {
            let why = error.localizedDescription
            do { _ = try await undo(b.id) } catch { throw NuzevaError("The import stopped: \(why) Putting things back did not finish either. Use Undo under Import backups.") }
            throw NuzevaError("The import stopped: \(why) Everything was put back as it was.")
        }
    }

    private func room(_ p: ImportPlan) throws {
        let data = VolumeInfo.of(at.dataURL), vault = VolumeInfo.of(at.vault.root), full = NuzevaError("There is not enough room for this import and its backup.")
        // On one drive macOS shares the snapshot's blocks. Across drives it is a full copy.
        let apart = (try? PlaceRef(url: at.vault.root).volumeUUID) != (try? PlaceRef(url: at.dataURL).volumeUUID); var copy: Int64 = 0; if apart { copy = try VaultListing(at.vault).items.reduce(Int64(0)) { $0 + $1.size } }
        if let f = data?.free, f < copy + p.bytes + 100_000_000 { throw full }; if let f = vault?.free, f < p.bytes + 100_000_000 { throw full }
    }

    private func write(_ d: Data, _ to: String, was: String?, modified: Date?, from who: String) throws {
        let v = at.vault; guard ImportPlanner.inside(to, v) else { throw NuzevaError("a folder in the vault leads somewhere else.") }
        if case .keptBoth = try v.save(d, to: to, expected: was, from: who) { throw NuzevaError("\u{201C}\((to as NSString).lastPathComponent)\u{201D} was changed during the import.") }
        if let modified { try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: v.url(to).path) }
    }
    private func note(_ w: ImportPlan.NoteWork, _ bundle: OpenBundle) throws {
        switch w {
        case .write(let from, let to, let was, let modified): try write(try bundle.data("vault/\(from)"), to, was: was, modified: modified, from: "import")
        // The version here is newer. The older one joins its history, so nothing is lost.
        case .older(let from, let path): let d = try bundle.data("vault/\(from)"); _ = at.vault.history.absorb([(bundle.files["vault/\(from)"]?.modified.map { Date(timeIntervalSince1970: $0) } ?? bundle.manifest.created ?? Date(), d)], path: path, origin: "import")
        case .trash(let path): _ = try at.vault.moveToTrash(path)
        }
    }

    /// Puts notes, desk items and settings back as they were before the import. Files and items made since then stay.
    func undo(_ id: String) async throws -> ImportBackup {
        try ready()
        guard var b = backups.list().first(where: { $0.id == id }) else { throw NuzevaError("That backup is no longer there.") }
        guard b.state != .undone else { throw NuzevaError("This import was already undone.") }
        let (snap, saved) = try backups.verified(id), fm = FileManager.default, v = at.vault, x = backups.extra(id), now = Date()
        try Snapshots(dataFolder: at.dataURL).take(vault: v, desk: store.desk.folder, reason: "before undo")
        if b.doesFiles {
            func back(_ from: URL, _ rel: String, _ sha: String) throws {
                let was = v.exists(rel) ? v.shaOnDisk(rel) : nil, date = (try? fm.attributesOfItem(atPath: from.path)[.modificationDate]) as? Date
                if was != sha { try write(try Data(contentsOf: from), rel, was: was, modified: date, from: "undo import") } else if let date { try? fm.setAttributes([.modificationDate: date], ofItemAtPath: v.url(rel).path) }
            }
            for (rel, sha) in snap.files.sorted(by: { $0.key < $1.key }) { try back(backups.folder(id).appendingPathComponent("vault/\(rel)"), rel, sha) }
            let more = x.appendingPathComponent("files")
            if let w = fm.enumerator(at: more, includingPropertiesForKeys: [.isRegularFileKey], options: [.producesRelativePathURLs]) { while let u = w.nextObject() as? URL { if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { let f = more.appendingPathComponent(u.relativePath); try back(f, u.relativePath, try Hash.file(f)) } } }
            for p in b.addedFiles where snap.files[p] == nil && v.exists(p) { _ = try v.moveToTrash(p) }
        }
        let had = Dictionary(saved.map { (RecordKey.of($0), $0) }) { a, _ in a }, here = Dictionary(store.desk.everything().map { (RecordKey.of($0), $0) }) { a, _ in a }; var fix: [DeskRecord] = []
        for r in saved where b.kinds.contains(r.kind) { var r = r; let h = here[RecordKey.of(r)]
            // What ran since the import has run, also after an undo.
            if let h, !h.deleted, !r.deleted { r.body = RunState.keep(r.kind, r.body, from: h.body) }
            if h?.deleted != r.deleted || h?.body != r.body && !r.deleted { r.updated = now; fix.append(r) }
        }
        for k in b.addedRecords where had[k] == nil { if var r = here[k], !r.deleted { r.deleted = true; r.body = .object([:]); r.updated = now; fix.append(r) } }
        var marks = UndoMarks.load(store); let old = marks
        for r in try store.desk.overwrite(fix) { let k = RecordKey.of(r); marks.marks[k] = .init(stamp: r.updated, original: had[k].flatMap(old.date)) }
        if !fix.isEmpty { try SafeFile.save(marks, to: UndoMarks.file(store)) }
        if b.doesArticles, let d = try? Data(contentsOf: x.appendingPathComponent("wiki-own.json")), let l = try? Coding.decoder.decode([PortableArticle].self, from: d) { try OwnArticles.write(l, to: c.ownWiki, replacing: true) }
        if let k = b.keepAttachments { try store.setKeepAttachments(k) }
        if b.doesSettings { try await savePrefs(try Data(contentsOf: x.appendingPathComponent("ui.json"))) }
        b.state = .undone; try backups.save(b); return b
    }
}

/// What the app asks of portability. The rest of Nuzeva does not know how it works.
public protocol PortabilityService: Sendable {
    func summary() throws -> ExportSummary
    func export(_ scope: ExportScope, to url: URL, progress: @escaping (Double) -> Void) throws -> ExportReport
    func plan(_ bundle: OpenBundle, _ mode: ImportMode, only: Set<String>) throws -> ImportPlan
    func apply(_ bundle: OpenBundle, _ mode: ImportMode, only: Set<String>, progress: @escaping (Double) -> Void) async throws -> ImportBackup
    func undo(_ id: String) async throws -> ImportBackup
    func backups() -> [ImportBackup]
    func forget(_ id: String) throws
}

public struct Portability: PortabilityService {
    public let context: PortabilityContext
    /// Stores the settings file's new contents. The app does it, so the window follows at once.
    let savePrefs: @Sendable (Data) async throws -> Void
    public init(_ c: PortabilityContext, savePrefs: @escaping @Sendable (Data) async throws -> Void) { context = c; self.savePrefs = savePrefs }
    private var applier: ImportApplier { ImportApplier(c: context, savePrefs: savePrefs) }

    public static func fileName(_ d: Date = Date()) -> String { "Nuzeva-Export-\(Clock.format(d, "yyyy-MM-dd-HHmm")).nuzevabundle" }
    public static func categories(_ b: OpenBundle) -> [String] { ImportPlanner.categories(b) }
    public func summary() throws -> ExportSummary { try Exporter.summary(context) }
    public func export(_ scope: ExportScope, to url: URL, progress: @escaping (Double) -> Void = { _ in }) throws -> ExportReport { try Exporter.export(context, scope: scope, to: url, progress: progress) }
    public func plan(_ bundle: OpenBundle, _ mode: ImportMode, only: Set<String>) throws -> ImportPlan { try ImportPlanner(c: context, bundle: bundle, now: Date()).plan(mode, only: only) }
    public func apply(_ bundle: OpenBundle, _ mode: ImportMode, only: Set<String>, progress: @escaping (Double) -> Void = { _ in }) async throws -> ImportBackup { try await applier.apply(bundle, mode, only: only, now: Date(), progress: progress) }
    public func undo(_ id: String) async throws -> ImportBackup { try await applier.undo(id) }
    public func backups() -> [ImportBackup] { BackupStore(context.store.view).list() }
    public func forget(_ id: String) throws { guard backups().contains(where: { $0.id == id }) else { return }; try FileManager.default.removeItem(at: BackupStore(context.store.view).folder(id)) }
}
