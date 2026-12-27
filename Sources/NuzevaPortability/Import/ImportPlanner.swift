import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain

public enum ImportMode: String, Codable, Sendable, CaseIterable { case merge, replace }

/// One line of the preview.
public struct PlanRow: Codable, Sendable, Equatable, Identifiable {
    public var id: String, label: String
    /// beside: imported copies kept next to a note here, because neither is clearly newer.
    public var inBundle = 0, add = 0, update = 0, keep = 0, remove = 0, same = 0, beside = 0
    public init(id: String, label: String) { self.id = id; self.label = label }
    public var changes: Int { add + update + remove + beside }
}

/// What an import would do. Making a plan changes nothing.
public struct ImportPlan: Sendable {
    enum NoteWork: Sendable { case write(from: String, to: String, was: String?, modified: Date?), older(from: String, path: String), trash(String) }
    public let mode: ImportMode
    public internal(set) var rows: [PlanRow] = [], notices: [String] = []
    var prefs: JSON?, keepAttachments: Bool?, desk: [DeskRecord] = [], added: [String] = [], kinds: [String] = [], notes: [NoteWork] = [], articles: [PortableArticle] = [], replaceArticles = false, history: [String: [PortableVersion]] = [:], bytes: Int64 = 0
    var doesArticles: Bool { replaceArticles || !articles.isEmpty }
    public var changes: Int { rows.reduce(0) { $0 + $1.changes } }
    public var trashed: Int { notes.reduce(0) { if case .trash = $1 { return $0 + 1 }; return $0 } }
    public var deskItems: Int { rows.filter { DeskGroup(rawValue: $0.id) != nil }.reduce(0) { $0 + $1.inBundle } }
    public var noteItems: Int { rows.first { $0.id == "notes" }?.inBundle ?? 0 }
}

/// Dates an undo had to move forward so other Macs would follow. Without this, importing the same bundle again would do nothing.
struct UndoMarks: Codable { struct Mark: Codable { var stamp: Date, original: Date? }; var marks: [String: Mark] = [:]
    static func file(_ s: DataStore) -> URL { s.dataURL.appendingPathComponent("import-undo.json") }
    static func load(_ s: DataStore) -> UndoMarks { (try? Data(contentsOf: file(s))).flatMap { try? Coding.decoder.decode(UndoMarks.self, from: $0) } ?? UndoMarks() }
    /// The date the user last changed the record, or nil when only an undone import had made it.
    func date(_ r: DeskRecord) -> Date? { if let m = marks[RecordKey.of(r)], abs(m.stamp.timeIntervalSince(r.updated)) < 0.0005 { return m.original }; return r.updated }
}
enum RecordKey { static func of(_ r: DeskRecord) -> String { r.kind + "\u{1F}" + r.id }; static func split(_ k: String) -> (String, String)? { let p = k.split(separator: "\u{1F}", maxSplits: 1).map(String.init); return p.count == 2 ? (p[0], p[1]) : nil } }

/// When something last ran and what it already reported. That belongs to the Mac it ran on: taking another Mac's would repeat a brief or an alert.
enum RunState {
    private static let keys: [String: Set<String>] = ["automation": ["lastRun", "lastNote", "seen"], "ytt-source": ["lastRun", "lastNote", "lastCount"], "ytt-settings": ["lastRun", "lastNote"], "channel": ["lastSync"]]
    static func core(_ kind: String, _ j: JSON) -> JSON { guard let k = keys[kind], case .object(let o) = j else { return j }; return .object(o.filter { !k.contains($0.key) }) }
    /// The new body with the run state of the old one. A reminder set for another moment has not run yet.
    static func keep(_ kind: String, _ new: JSON, from old: JSON) -> JSON {
        guard let k = keys[kind], case .object(var n) = new, case .object(let o) = old else { return new }
        if kind == "automation", o["mode"]?.string == "once" || n["mode"]?.string == "once", o["onceAt"] != n["onceAt"] { return new }
        for x in k { n[x] = o[x] }; return .object(n)
    }
}

/// The feeds, topics and settings every new Nuzeva starts with. One nobody has changed does not count as newer than yours.
enum Starter {
    private static let bodies: [String: JSON] = {
        var o: [String: JSON] = [:]
        func add<T: DeskItem>(_ l: [T]) { for x in l { if let j = try? JSON.from(x) { o[T.kind + "\u{1F}" + x.id] = RunState.core(T.kind, j) } } }
        add(StarterDesk.topics); add(StarterDesk.feeds); add(StarterDesk.watch); add(StarterDesk.automations); add([DeskPrefs()])
        o["ytt-settings\u{1F}main"] = .object(["id": .string("main"), "pausedAll": .bool(false), "newest": .number(50), "languages": .array([.string("en")])])
        return o
    }()
    static func untouched(_ r: DeskRecord) -> Bool { !r.deleted && bodies[RecordKey.of(r)] == RunState.core(r.kind, r.body) }
}

/// Compares a bundle with what is here.
struct ImportPlanner {
    let c: PortabilityContext, bundle: OpenBundle, now: Date, at: StoreView
    init(c: PortabilityContext, bundle: OpenBundle, now: Date, at: StoreView? = nil) { self.c = c; self.bundle = bundle; self.now = now; self.at = at ?? c.store.view }
    static let clientRefusal = NuzevaError("This Mac follows the Primary. Import on the Primary, or unlink this Mac first.")

    /// The rows a bundle can offer, by id: settings, a desk group, notes, attachments, history or articles.
    static func categories(_ b: OpenBundle) -> [String] {
        let kinds = Set(b.deskKinds.compactMap { DeskGroup.byKind[$0] }), v = b.vaultPaths; var o: [String] = []
        if b.files["settings/appearance.json"] != nil || b.files["settings/local.json"] != nil { o.append("settings") }
        o += DeskGroup.allCases.filter(kinds.contains).map(\.rawValue)
        if b.manifest.scope.notes || v.contains(where: VaultRules.isNote) { o.append("notes") }; if b.manifest.scope.attachments || v.contains(where: { !VaultRules.isNote($0) }) { o.append("attachments") }
        if b.files["history/index.json"] != nil { o.append("history") }; if b.files["library/wiki-own.json"] != nil { o.append("articles") }
        return o
    }
    static func label(_ id: String) -> String { DeskGroup(rawValue: id)?.label ?? ["settings": "Settings", "notes": "Notes", "attachments": "Attachments", "history": "Note history", "articles": "Added Wikipedia articles"][id] ?? id }

    func plan(_ mode: ImportMode, only: Set<String>) throws -> ImportPlan {
        if c.role == "client" { throw Self.clientRefusal }
        guard at.isReady else { throw NuzevaError("The data drive is not connected, so nothing can be imported right now.") }
        var p = ImportPlan(mode: mode); let mine = Self.categories(bundle).filter(only.contains)
        if mine.contains("settings") { try settings(&p) }
        let items = try VaultListing(at.vault).items; var secret: Set<String> = [], texts: [String: String] = [:]
        for i in items where i.isNote { if let t = (try? at.vault.read(i.path)).flatMap(NoteFacts.text) { texts[i.path] = t; if NoteFacts.isSecret(t) { secret.insert(i.path) } } }
        for g in DeskGroup.allCases where mine.contains(g.rawValue) { try desk(g, &p, secret) }
        if mine.contains("notes") || mine.contains("attachments") { try vault(&p, mine, items, texts, secret) }
        if mine.contains("history") { try history(&p, items) }
        if mine.contains("articles") { try articles(&p) }
        let odd = bundle.deskKinds.filter { DeskGroup.byKind[$0] == nil } + bundle.unknown
        if !odd.isEmpty { p.notices.append("Skipped: \(Count.of(odd.count, "kind")) of item this version does not know.") }
        if bundle.manifest.counts.secretNotesExcluded > 0 { p.notices.append("\(Count.of(bundle.manifest.counts.secretNotesExcluded, "secret note")) stayed on the Mac that made this bundle.") }
        return p
    }

    private func settings(_ p: inout ImportPlan) throws {
        var row = PlanRow(id: "settings", label: Self.label("settings")); row.inBundle = 1
        guard c.prefsWritable else { p.notices.append("The settings file on this Mac could not be read, so settings are left as they are."); row.keep = 1; p.rows.append(row); return }
        var differs = false
        if let b = try bundle.load(JSON.self, "settings/appearance.json") {
            let (j, notes) = PortableSettings.apply(b, over: c.prefs, tabs: c.tabs, models: c.models, browsers: c.browsers); p.notices += notes
            if j != c.prefs { p.prefs = j; differs = true }
        }
        if let k = try bundle.load(JSON.self, "settings/local.json")?["keepAttachments"]?.bool, k != at.config.keepAttachments { p.keepAttachments = k; differs = true }
        if differs { row.update = 1 } else { row.same = 1 }
        p.rows.append(row)
    }

    private func desk(_ g: DeskGroup, _ p: inout ImportPlan, _ secret: Set<String>) throws {
        var row = PlanRow(id: g.rawValue, label: g.label), guarded = 0; let undone = UndoMarks.load(c.store), foreign = PrivacyScrubber(), here = Dictionary(grouping: c.store.desk.everything(), by: \.kind), shut = bundle.manifest.scope.secretNotes ? [] : secret
        for kind in g.kinds where bundle.files["desk/\(kind).json"] != nil {
            p.kinds.append(kind)
            let local = Dictionary((here[kind] ?? []).map { ($0.id, $0) }) { a, _ in a }; var wanted: Set<String> = []
            for r in try bundle.records(kind, now: now) {
                let old = local[r.id]; if !r.deleted { row.inBundle += 1; wanted.insert(r.id) }
                // What this Mac would have written for the same item. Nil when it quotes a secret note, which an open bundle cannot replace.
                let view = old.flatMap { $0.deleted ? $0 : Withheld.open($0, shut) }
                if let old, !old.deleted, view == nil { guarded += 1; if !r.deleted { row.keep += 1 }; wanted.insert(r.id); continue }
                if let old, let view, !old.deleted, !r.deleted, RunState.core(kind, view.body) == RunState.core(kind, r.body) { row.same += 1; continue }
                var n = r; n.id = old?.id ?? r.id; n.body = r.deleted ? .object([:]) : foreign.clean(r.body)
                if kind == "saved", !r.deleted, let o = old?.body["notePath"], r.body["notePath"] == nil, case .object(var b) = n.body { b["notePath"] = o; n.body = .object(b) }
                let live = old.map { !$0.deleted } ?? false; if let old, live, !r.deleted { n.body = RunState.keep(kind, n.body, from: old.body) }
                let date = old.flatMap { Starter.untouched($0) ? nil : undone.date($0) }
                let newer = date.map { r.updated.timeIntervalSince($0) > 0.0005 } ?? true
                if mode(p) == .replace { n.updated = now }
                switch (r.deleted, live) {
                case (true, true): if mode(p) == .replace || newer { row.remove += 1; p.desk.append(n) }; wanted.insert(r.id)
                case (true, false): break
                case (false, false): if mode(p) == .replace || newer { row.add += 1; p.desk.append(n); if old == nil || old!.deleted { p.added.append(RecordKey.of(n)) } } else { row.keep += 1 }
                case (false, true): if mode(p) == .replace || newer { row.update += 1; p.desk.append(n) } else { row.keep += 1 }
                }
            }
            if mode(p) == .replace { for (id, o) in local where !o.deleted && !wanted.contains(id) {
                if Withheld.open(o, shut) == nil { guarded += 1; continue }
                var n = o; n.deleted = true; n.body = .object([:]); n.updated = now; row.remove += 1; p.desk.append(n)
            } }
        }
        if guarded > 0 { p.notices.append("\(Count.of(guarded, "item")) in \(g.label) quote a secret note on this Mac and stay as they are.") }
        p.rows.append(row)
    }
    private func mode(_ p: ImportPlan) -> ImportMode { p.mode }

    private func vault(_ p: inout ImportPlan, _ mine: [String], _ items: [VaultListing.Item], _ texts: [String: String], _ secret: Set<String>) throws {
        let v = at.vault, here = Dictionary(items.map { ($0.path.lowercased(), $0) }) { a, _ in a }
        let ids = Dictionary(texts.compactMap { k, t in NoteFacts.id(t).map { ($0, k) } }) { a, _ in a }
        var notes = PlanRow(id: "notes", label: Self.label("notes")), other = PlanRow(id: "attachments", label: Self.label("attachments")), wanted: Set<String> = [], twins = 0, opened = 0, paths = 0; let foreign = PrivacyScrubber()
        for b in bundle.vaultPaths {
            let isNote = VaultRules.isNote(b); guard mine.contains(isNote ? "notes" : "attachments") else { continue }
            var row = PlanRow(id: "", label: ""); row.inBundle = 1; defer { if isNote { notes.join(row) } else { other.join(row) } }
            let f = bundle.files["vault/\(b)"]!, dated = f.modified.flatMap { $0.isFinite ? min(Date(timeIntervalSince1970: $0), now) : nil }
            wanted.insert(b.lowercased())
            var text = ""
            if isNote { guard let t = NoteFacts.text(try bundle.data("vault/\(b)")) else { throw ZipReader.damaged }; text = t; if !foreign.find(t).isEmpty { paths += 1 } }
            guard let i = here[b.lowercased()] else {
                guard Self.inside(b, v) else { throw NuzevaError("The bundle would write through a linked folder in the vault. Nothing was imported.") }
                if isNote, let id = NoteFacts.id(text), ids[id] != nil { twins += 1 }
                row.add = 1; p.notes.append(.write(from: b, to: b, was: nil, modified: dated)); p.bytes += f.bytes; continue
            }
            let disk = v.shaOnDisk(i.path)
            if isNote, let t = texts[i.path] {
                if Hash.sha256(Data(t.utf8)) == f.sha256 { row.same = 1; continue }
                // A note made secret here is never replaced by an open copy.
                if secret.contains(i.path), !NoteFacts.isSecret(text) { opened += 1; row.keep = 1; continue }
            } else if disk == f.sha256 { row.same = 1; continue }
            if mode(p) == .replace { row.update = 1; p.notes.append(.write(from: b, to: i.path, was: disk, modified: dated)); p.bytes += f.bytes; continue }
            switch Self.newer(isNote ? NoteFacts.updated(text) : nil, dated, than: isNote ? texts[i.path].flatMap(NoteFacts.updated) : nil, i.modified) {
            case true?: row.update = 1; p.notes.append(.write(from: b, to: i.path, was: disk, modified: dated)); p.bytes += f.bytes
            case false?: row.keep = 1; if isNote { p.notes.append(.older(from: b, path: i.path)) }
            case nil:
                let stem = ((i.path as NSString).deletingPathExtension + " (imported ").lowercased()
                if here.contains(where: { $0.key.hasPrefix(stem) && (texts[$0.value.path].map { Hash.sha256(Data($0.utf8)) } ?? v.shaOnDisk($0.value.path)) == f.sha256 }) { row.same = 1; continue }
                row.beside = 1; p.notes.append(.write(from: b, to: v.freeName(for: i.path, tag: "imported \(Clock.day(now))"), was: nil, modified: dated)); p.bytes += f.bytes
            }
        }
        if mode(p) == .replace { var kept = 0
            for i in items where mine.contains(i.isNote ? "notes" : "attachments") && !wanted.contains(i.path.lowercased()) {
                // What an export leaves out on purpose is not missing from the bundle, so it stays.
                let holds = i.isNote ? (texts[i.path] == nil || secret.contains(i.path) && !bundle.manifest.scope.secretNotes) : false
                if holds { kept += 1; continue }
                if i.isNote { notes.remove += 1 } else { other.remove += 1 }; p.notes.append(.trash(i.path))
            }
            if kept > 0 { p.notices.append("\(Count.of(kept, "file")) that an export leaves out, such as secret notes, stay on this Mac.") }
            if notes.remove + other.remove > 0 { p.notices.append("\(Count.of(notes.remove + other.remove, "file")) only on this Mac move to Nuzeva's trash folder.") }
        }
        if notes.beside + other.beside > 0 { p.notices.append("\(Count.of(notes.beside + other.beside, "note")) will be kept here and the imported copy saved beside it.") }
        if twins > 0 { p.notices.append("\(Count.of(twins, "possible duplicate")): the same note id is here under another name. Both are kept.") }
        if opened > 0 { p.notices.append("\(Count.of(opened, "note")) secret on this Mac stay as they are.") }
        if paths > 0 { p.notices.append("\(Count.of(paths, "note")) in the bundle mention a path or a key from another Mac. The text is imported as it is.") }
        if mine.contains("notes") { p.rows.append(notes) }; if mine.contains("attachments") { p.rows.append(other) }
    }
    /// The header's own date decides when both have one, else the file's. Nil when the dates say nothing.
    static func newer(_ header: Date?, _ file: Date?, than h: Date?, _ f: Date) -> Bool? {
        if let header, let h, abs(header.timeIntervalSince(h)) >= 1 { return header > h }
        if let file, abs(file.timeIntervalSince(f)) >= 1 { return file > f }
        return nil
    }
    /// False when a folder on the way is a link that leads out of the vault.
    static func inside(_ rel: String, _ v: Vault) -> Bool {
        var u = v.url(rel).deletingLastPathComponent(); while !FileManager.default.fileExists(atPath: u.path), u.path.count > v.root.path.count { u = u.deletingLastPathComponent() }
        let r = u.resolvingSymlinksInPath().standardizedFileURL.path; return r == v.root.path || r.hasPrefix(v.root.path + "/")
    }

    private func history(_ p: inout ImportPlan, _ items: [VaultListing.Item]) throws {
        var row = PlanRow(id: "history", label: Self.label("history")); let names = Dictionary(items.map { ($0.path.lowercased(), $0.path) }) { a, _ in a }
        for e in try bundle.load([PortableVersion].self, "history/index.json") ?? [] {
            guard VaultRules.safe(e.path), e.at.timeIntervalSince1970.isFinite, bundle.files["history/objects/\(e.sha).md"]?.sha256 == e.sha else { throw ZipReader.damaged }
            let path = names[e.path.lowercased()] ?? e.path; row.inBundle += 1
            if at.vault.history.entries(path).contains(where: { $0.sha == e.sha }) { row.same += 1 } else { row.add += 1; p.history[path, default: []].append(e) }
        }
        p.rows.append(row)
    }
    private func articles(_ p: inout ImportPlan) throws {
        var row = PlanRow(id: "articles", label: Self.label("articles")); let l = try bundle.load([PortableArticle].self, "library/wiki-own.json") ?? [], here = Dictionary(try OwnArticles.read(c.ownWiki).map { ($0.title, $0) }) { a, _ in a }
        row.inBundle = l.count; var new: [PortableArticle] = []
        for a in l { if let h = here[a.title] { if h.text == a.text { row.same += 1 } else if mode(p) == .replace { row.update += 1 } else { row.keep += 1 } } else { row.add += 1; new.append(a) } }
        if mode(p) == .replace { row.remove = here.keys.filter { k in !l.contains { $0.title == k } }.count; if row.changes > 0 { p.articles = l; p.replaceArticles = true } } else { p.articles = new }
        p.rows.append(row)
    }
}
extension PlanRow { mutating func join(_ o: PlanRow) { inBundle += o.inBundle; add += o.add; update += o.update; keep += o.keep; remove += o.remove; same += o.same; beside += o.beside } }
/// The words for a category id.
public enum PlanLabels { public static func of(_ id: String) -> String { ImportPlanner.label(id) } }
