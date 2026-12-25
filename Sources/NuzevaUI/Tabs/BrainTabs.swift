import SwiftUI
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaGraph
import NuzevaLibrary
import NuzevaConnect

// MARK: Brain
struct BrainTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var mode = "read"
    @State private var draft = ""
    @State private var base: String?
    @State private var loaded = ""
    @State private var q = ""
    @State private var hits: [SearchHit]?
    @State private var sort = "new"
    @State private var rename: String?
    @State private var near: [(String, Float)] = []
    @State private var showVersions = false
    @State private var timer: Task<Void, Never>?
    @State private var dirty = false
    static let special = ["00 Inbox", "10 Projects", "20 Areas", "30 Resources", "40 Archives", "Daily", "Templates"]
    var folders: [String] { let h = Set(e.visibleNotes.map(\.folder)); return Self.special + h.subtracting(Self.special + [""]).sorted() + (h.contains("") ? [""] : []) }
    var list: [Note] {
        if let hits { return hits.compactMap { e.note($0.path) } }
        let l = e.visibleNotes.filter { n in nav.tag.map { n.tags.contains($0) } ?? (n.folder == nav.folder) }; return sort == "new" ? l : l.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    var body: some View { let sel = nav.note.flatMap { e.note($0) }
        Columns([
            Col("Folders", min: 190, weight: 0.35) { Stack([
                Stack.part(280, 1.5) { Panel("PARA", "folders", pad: false) { Scroll { ForEach(folders, id: \.self) { f in Line(title: f.isEmpty ? "Vault root" : f, trail: "\(e.visibleNotes.filter { $0.folder == f }.count)", dot: GraphBuild.swift(f), selected: nav.tag == nil && nav.folder == f && hits == nil, lines: 1) { nav.folder = f; nav.tag = nil; q = ""; hits = nil }.dropDestination(for: String.self) { x, _ in x.forEach { p in if !f.isEmpty, e.index.notes[p] != nil { e.attempt("Moved to \(f).") { try move(p, "\(f)/\((p as NSString).lastPathComponent)") } } }; return true } }
                    let att = e.index.files.keys.filter { !VaultRules.isNote($0) }.count; if att > 0 { Line(title: "Attachments", trail: "\(att)", dot: C.faint, lines: 1) { if let s = e.store { NSWorkspace.shared.open(s.vault.url("Attachments")) } } } }.padding(4) } },
                Stack.part(160, 1) { Panel("Tags", "top") { let t = e.index.tags(unlocked: e.unlocked).prefix(40); if t.isEmpty { Empty("No tags") } else { Scroll { Flow { ForEach(Array(t), id: \.tag) { x in Button { nav.tag = nav.tag == x.tag ? nil : x.tag; hits = nil; q = "" } label: { Pill("#\(x.tag) \(x.count)", nav.tag == x.tag ? C.cyan : C.purple) }.buttonStyle(.plain) } } } } } },
                Stack.part(66, 0) { Panel("Secret notes") { HStack { Text(e.unlocked ? "Unlocked" : "Hidden").font(.ui(12)).foregroundStyle(C.sub); Spacer(); Btn(e.unlocked ? "Lock" : e.hasPasscode ? "Unlock" : "Set passcode") { if e.unlocked { e.unlocked = false; if let n = nav.note, e.index.notes[n]?.privacy == .secret { nav.note = nil } } else { nav.unlock = true } } } } }]) },
            Col("Notes", min: 250, weight: 0.6) { Panel(hits != nil ? "Search" : nav.tag.map { "#\($0)" } ?? (nav.folder.isEmpty ? "Vault root" : nav.folder), "\(list.count) notes", pad: false, trailing: { Btn(sort == "new" ? "Newest" : "A\u{2013}Z") { sort = sort == "new" ? "az" : "new" } }) { VStack(spacing: 0) {
                Field(e.meaningReady ? "Search by words or meaning" : "Search by words", $q) { search() }.padding(8).onChange(of: q) { if q.trimmed.isEmpty { hits = nil } else { search() } }; Rule()
                if list.isEmpty { Empty(e.indexing ? "Reading the vault\u{2026}" : hits != nil ? "Nothing found" : "No notes here") } else { Scroll { ForEach(list.prefix(600)) { n in Line(title: n.title, sub: hits?.first { $0.path == n.path }?.snippet ?? n.excerpt, trail: Clock.ago(n.updated), dot: n.privacy == .secret ? C.red : n.needsLook ? C.amber : hits?.first { $0.path == n.path }?.byMeaning == true ? C.purple : nil, selected: n.path == nav.note) { pick(n.path) }.draggable(n.path).contextMenu { menu(n) }; Rule() } }.padding(4) } } } },
            Col("Note", min: 400, weight: 1.6, main: true) { if nav.connections { ConnectionsView() } else { Panel("Note", sel.map { ($0.path as NSString).lastPathComponent } ?? "", trailing: { if sel != nil { if dirty { Label2("Editing") }; Seg(items: [("edit", "Edit"), ("read", "Read"), ("split", "Split")], pick: $mode); Menu { if let n = sel { menu(n) } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Note actions") } }) { if let n = sel { note(n) } else { Empty("Pick a note", "Or press New note.") } } } },
            Col("Links", min: 235, weight: 0.5) { Stack([
                Stack.part(190, 1) { ConnectionsPanel() },
                Stack.part(130, 0.8) { let l = sel.map { e.index.incoming[$0.path] ?? [] } ?? []; Panel("Backlinks", "\(l.count)", pad: false) { if l.isEmpty { Empty("No notes link here") } else { Scroll { ForEach(l, id: \.self) { p in if let n = e.note(p) { Line(title: n.title, sub: n.folder, dot: C.blue, lines: 1) { nav.open(note: p, e) } } } }.padding(4) } } },
                Stack.part(170, 0.9) { Panel("Local graph", "1 step", pad: false, trailing: { Btn("Open", .purple) { nav.tab = .graph } }) { if let n = sel { LocalGraph(path: n.path) } else { Empty("") } } },
                Stack.part(130, 0.7) { Panel("Suggested by MLX", "on device", pad: false) { if e.searchModel == nil { Empty("No search model", "Choose one in Settings.") } else if !e.meaningReady { VStack(spacing: 6) { Empty("Not indexed by meaning yet"); Btn("Index now", .purple) { e.attempt("The meaning index is ready.") { _ = try await e.buildMeaning() } }.disabled(!e.modelBusy.isEmpty).padding(.bottom, 10) } } else if near.isEmpty { Empty("No close notes without a link") } else { Scroll { ForEach(near, id: \.0) { p, s in HStack { Line(title: e.note(p)?.title ?? p, sub: String(format: "%.2f close", s), lines: 1) { nav.open(note: p, e) }; Btn("Link", .purple) { if let n = nav.note { e.attempt("Linked.") { try flush(); try e.linkNotes(n, p); near.removeAll { $0.0 == p } } } } }.padding(.trailing, 6) } } } } }]) }
        ]).onAppear { if nav.note == nil { nav.note = list.first?.path ?? e.visibleNotes.first?.path }; load(nav.note) }.onChange(of: e.index.notes.count) { if nav.note == nil { nav.note = list.first?.path } }.onDisappear { try? flush() }
            .onChange(of: nav.note) { o, n in if dirty, let o { save(o) }; load(n) }.onChange(of: e.index.notes[nav.note ?? ""]?.sha) { if !dirty { load(nav.note) } }.onChange(of: nav.folder) { hits = nil }
            .sheet(isPresented: $showVersions) { Versions(path: nav.note ?? "") { showVersions = false } }
            .sheet(isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } })) { VStack(alignment: .leading, spacing: 12) { Text("Rename note").font(.ui(15, .semibold)); Field("Name", Binding(get: { rename ?? "" }, set: { rename = $0 })) { doRename() }; Small("Links in other notes are updated too."); HStack { Spacer(); Btn("Cancel", small: false) { rename = nil }; Btn("Rename", .main, small: false) { doRename() } } }.padding(18).frame(width: 380).background(C.panel).foregroundStyle(C.text) }
    }
    @ViewBuilder func note(_ n: Note) -> some View { VStack(alignment: .leading, spacing: 8) {
        Flow { Pill(n.folder.isEmpty ? "Root" : n.folder.replacing(pattern: #"^\d+ "#, with: ""), C.blue); ForEach(n.tags.prefix(8), id: \.self) { t in Button { nav.tag = t } label: { Pill("#\(t)", C.purple) }.buttonStyle(.plain) }; Menu { ForEach(Privacy.allCases, id: \.self) { p in Button(p.rawValue) { front { $0.set("privacy", p.rawValue) } } } } label: { Pill("Privacy: \(n.privacy.rawValue)", n.privacy == .secret ? C.red : C.green) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(); if n.needsLook { Pill("Header needs a look", C.amber) } }
        HStack(spacing: 8) {
            if mode != "read" { Editor(text: Binding(get: { draft }, set: { if $0 != draft { draft = $0; dirty = draft != loaded; later() } })) { save(n.path) }.background(C.tile).overlay(Rectangle().strokeBorder(C.border)) }
            if mode != "edit" { BarScroll { NoteBody(path: n.path, text: draft).padding(.trailing, 8) } }
        }.frame(maxHeight: .infinity)
    } }
    @ViewBuilder func menu(_ n: Note) -> some View {
        Button("Rename\u{2026}") { pick(n.path); rename = ((n.path as NSString).lastPathComponent as NSString).deletingPathExtension }
        Menu("Move to") { ForEach(Self.special, id: \.self) { f in Button(f) { e.attempt("Moved to \(f).") { try move(n.path, "\(f)/\((n.path as NSString).lastPathComponent)") } } } }
        Button("Earlier versions\u{2026}") { pick(n.path); showVersions = true }; Button("Show in Finder") { if let s = e.store { NSWorkspace.shared.activateFileViewerSelecting([s.vault.url(n.path)]) } }; Divider(); Button("Move to trash") { e.attempt { dirty = false; try e.trash(n.path); if nav.note == n.path { nav.note = nil } } }
    }
    func pick(_ p: String) { nav.note = p }
    func search() { let s = q; Task { let h = await e.find(s, limit: 60); if s == q, !s.trimmed.isEmpty { hits = h } } }
    func load(_ p: String?) { timer?.cancel(); guard let p, e.note(p) != nil else { draft = ""; loaded = ""; base = nil; near = []; dirty = false; return }; draft = e.text(p); loaded = draft; base = Hash.sha256(Data(draft.utf8)); dirty = false
        if let v = e.search?.vector(p) { let skip = Set([p] + e.index.neighbours(p)); near = (e.search?.nearest(v, limit: 6, minimum: 0.45, skip: skip) ?? []).filter { e.note($0.path) != nil }.map { ($0.path, $0.score) } } else { near = [] } }
    func later() { timer?.cancel(); let p = nav.note; timer = Task { try? await Task.sleep(nanoseconds: 1_200_000_000); if !Task.isCancelled, let p, p == nav.note { save(p) } } }
    func save(_ p: String) { e.attempt { try write(p) } }
    func flush() throws { if dirty, let p = nav.note { try write(p) } }
    func write(_ p: String) throws { guard dirty else { return }; let t = draft, at = try e.save(t, to: p, expected: base); if at == p { base = Hash.sha256(Data(t.utf8)); loaded = t; dirty = draft != t } else { dirty = false; nav.note = at } }
    func front(_ f: (inout FrontMatter) -> Void) { var m = FrontMatter(draft); f(&m); m.hadFront = true; draft = m.text; dirty = true; if let p = nav.note { save(p) } }
    func move(_ p: String, _ to: String) throws { try flush(); try e.move(p, to: to); if nav.note == p { nav.note = to; nav.folder = String(to.split(separator: "/").first ?? "") } }
    func doRename() { guard let r = rename?.trimmed, !r.isEmpty, let p = nav.note else { return }; rename = nil; e.attempt("Renamed.") { try move(p, ((p as NSString).deletingLastPathComponent as NSString).appendingPathComponent(VaultRules.fileName(r) + ".md")) } }
}
struct Versions: View { @EnvironmentObject var e: Engine; let path: String, close: () -> Void; @State private var pick: String?
    var body: some View { let l = e.store?.vault.history.entries(path) ?? []; VStack(alignment: .leading, spacing: 10) { Text("Earlier versions").font(.ui(16, .semibold)).foregroundStyle(C.text); HStack(spacing: 10) { Scroll { ForEach(l) { v in Line(title: Clock.format(v.at, "MMM d, HH:mm:ss"), sub: v.origin, selected: pick == v.sha, lines: 1) { pick = v.sha } } }.frame(width: 210); ScrollView { Text(pick.flatMap { e.store?.vault.history.data($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "Pick a version").font(.mono(11.5)).foregroundStyle(C.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }.background(C.tile) }.frame(height: 340)
        HStack { Small("Putting one back keeps the current text as a version too."); Spacer(); Btn("Close", small: false) { close() }; Btn("Put this back", .main, small: false) { if let p = pick, let d = e.store?.vault.history.data(p) { e.attempt("Put back.") { try e.save(String(decoding: d, as: UTF8.self), to: path, expected: e.store?.vault.shaOnDisk(path)) }; close() } }.disabled(pick == nil) } }.padding(18).frame(width: 720).background(C.panel) } }

struct LocalGraph: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav; let path: String
    var body: some View { let n = e.index.neighbours(path).filter { e.note($0) != nil }.prefix(10); if n.isEmpty { Empty("No links yet") } else { GeometryReader { g in let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2), at = n.enumerated().map { i, p -> (String, CGPoint) in let a = Double(i) / Double(n.count) * 2 * .pi - 2.4; return (p, CGPoint(x: c.x + cos(a) * g.size.width * 0.33, y: c.y + sin(a) * g.size.height * 0.33)) }
        ZStack { Canvas { x, _ in for (p, q) in at { var l = Path(); l.move(to: c); l.addLine(to: q); x.stroke(l, with: .color(GraphBuild.swift(e.index.notes[p]?.folder ?? "").opacity(0.7)), lineWidth: 1.2) }; x.fill(Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)), with: .color(.white)); x.fill(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(C.blue)) }
            ForEach(at, id: \.0) { p, q in Button { nav.open(note: p, e) } label: { VStack(spacing: 2) { Circle().fill(GraphBuild.swift(e.index.notes[p]?.folder ?? "")).frame(width: 9, height: 9); Text((e.index.notes[p]?.title ?? "").clipped(16)).font(.mono(9)).foregroundStyle(C.sub).lineLimit(1) } }.buttonStyle(.plain).position(q) } } } } } }

// MARK: Graph
enum GraphBuild {
    static let hues: [String: UInt32] = ["00 Inbox": 0xe3b341, "10 Projects": 0x4493f8, "20 Areas": 0x3fc6cf, "30 Resources": 0x4cc35e, "40 Archives": 0x8b9bb0, "Daily": 0xb78cff, "Templates": 0x7d8ba0, "#tag": 0xff9d5c, "missing": 0x5a6779, "transcript": 0xff8ab4]
    static func hex(_ g: String) -> UInt32 { hues[g] ?? [0xf2a35e, 0x7ee0b5, 0xe68fd3, 0x9fb4ff][abs(g.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % 4] }
    static func color(_ n: GraphNode) -> SIMD3<Float> { C.rgb(hex(n.kind == .tag ? "#tag" : n.kind == .missing ? "missing" : n.kind == .transcript ? "transcript" : n.group)) }
    static func relationHex(_ r: Relation) -> UInt32 { switch r { case .contradicts: return Theme.p.red; case .supports: return Theme.p.green; case .causes, .follows: return Theme.p.amber; default: return Theme.p.purple } }
    static func swift(_ g: String) -> Color { Color(hex(g)) }
    static var back: MTLClearColor { let c = C.rgb(Theme.p.tile); return MTLClearColor(red: Double(c.x), green: Double(c.y), blue: Double(c.z), alpha: 1) }
    @MainActor static func make(_ e: Engine, tags: Bool, suggested: Bool, missing: Bool = false, transcripts: Bool = true, ties: Bool = false) -> GraphData {
        let notes = e.visibleNotes.filter { (transcripts || !$0.isTranscript) && $0.folder != "Templates" }.sorted { $0.path < $1.path }; var nodes = notes.map { GraphNode(id: $0.path, label: $0.title, group: $0.folder, kind: $0.isTranscript ? .transcript : .note) }, at = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1.id, $0) }), edges: [GraphEdge] = [], seen: Set<Int> = []
        func link(_ a: Int, _ b: Int, _ s: Bool = false) { guard a != b, seen.insert(min(a, b) * 1_000_003 + max(a, b)).inserted else { return }; edges.append(GraphEdge(a, b, suggested: s)) }
        for (p, l) in e.index.outgoing { guard let a = at[p] else { continue }; for q in l { if let b = at[q] { link(a, b) } } }
        if tags { for n in notes { for t in n.tags { let id = "#" + t; if at[id] == nil { at[id] = nodes.count; nodes.append(GraphNode(id: id, label: id, group: "#tag", kind: .tag)) }; link(at[n.path]!, at[id]!) } } }
        if missing { for (p, l) in e.index.missing { guard let a = at[p] else { continue }; for m in l { let id = "?" + m; if at[id] == nil { at[id] = nodes.count; nodes.append(GraphNode(id: id, label: m, group: "missing", kind: .missing)) }; link(a, at[id]!) } } }
        if suggested, let s = e.search { for (a, b, _) in s.suggestedPairs(e.index) { if let x = at[a], let y = at[b] { link(x, y, true) } } }
        // Connections found by rules come last: the renderer draws them dashed. A pair you linked yourself stays a plain link.
        if ties { for i in e.openInsights { for (k, x) in i.items.enumerated() { for y in i.items.dropFirst(k + 1) { guard let a = at[x.id], let b = at[y.id], a != b else { continue }; let key = min(a, b) * 1_000_003 + max(a, b); if let old = edges.firstIndex(where: { $0.suggested && $0.tie == nil && min($0.a, $0.b) * 1_000_003 + max($0.a, $0.b) == key }) { edges.remove(at: old); seen.remove(key) }; if seen.insert(key).inserted { edges.append(GraphEdge(a, b, tie: .init(id: i.id, color: relationHex(i.relation)))) } } } } }
        return GraphData(nodes: nodes, edges: edges)
    }
}
struct GraphPane: View {
    @ObservedObject var scene: GraphScene
    let labels: Bool
    var tie: (String?) -> Void = { _ in }
    let pick: (String?) -> Void
    var body: some View { GeometryReader { g in ZStack {
        GraphMetal(scene: scene)
        if labels { Canvas { c, s in _ = scene.frame; guard let l = scene.layout else { return }; let m = scene.camera.matrix(s), d = scene.data
            let near = scene.selected.map { Set(d.neighbours($0) + [$0]) }, top = near.map { Array($0).sorted { d.degree[$0] > d.degree[$1] } } ?? d.nodes.indices.sorted { (d.degree[$0], $1) > (d.degree[$1], $0) }; var used: [CGRect] = []
            for i in top.prefix(near == nil ? Int(26 * max(1, scene.camera.zoom)) : 50) where scene.visible?.contains(i) ?? true { let p = scene.camera.project(l.position(i), s, matrix: m).point, t = c.resolve(Text(d.nodes[i].label.clipped(26)).font(.mono(9.5, i == scene.selected ? .bold : .regular)).foregroundStyle(i == scene.selected ? C.text : C.sub)), z = t.measure(in: s), r = CGRect(x: p.x - z.width / 2, y: p.y + 7 + CGFloat(min(9, d.degree[i])), width: z.width, height: z.height); if used.contains(where: { $0.insetBy(dx: -2, dy: -1).intersects(r) }) { continue }; used.append(r); c.draw(t, at: CGPoint(x: r.midX, y: r.midY)) } }.allowsHitTesting(false) }
        MoveCatcher { x, y in if scene.camera.flat || NSEvent.modifierFlags.contains(.shift) { scene.camera.pan += SIMD2(Float(x / g.size.width * 2), Float(-y / g.size.height * 2)) } else { scene.camera.yaw += Float(x) * 0.008; scene.camera.pitch = max(-1.5, min(1.5, scene.camera.pitch + Float(y) * 0.008)) } } zoom: { scene.camera.zoom = max(0.3, min(14, scene.camera.zoom * Float($0))) } tap: { q in let h = scene.hit(q, g.size); if h == nil, let t = scene.tie(q, g.size) { scene.selected = nil; tie(t.id) } else { tie(nil); scene.selected = h; pick(h.map { scene.data.nodes[$0].id }) } }
    }.accessibilityElement().accessibilityLabel("Brain graph, \(scene.data.nodes.count) notes, \(scene.data.edges.count) links. Drag to turn, scroll to zoom.") }.clipped() }
}
struct GraphTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @StateObject private var scene = GraphScene()
    @State private var flat = false
    @State private var tags = false
    @State private var missing = false
    @State private var suggested = true
    @State private var ties = true
    @State private var picked: String?
    @State private var transcripts = true
    @State private var spin = false
    @State private var off: Set<String> = []
    @State private var f = Forces()
    @State private var q = ""
    @State private var clusters: [[Int]] = []
    @ViewBuilder var groupsPanel: some View { let d = scene.data; let groups = Dictionary(grouping: d.nodes, by: \.group).mapValues(\.count); Panel("Groups", "\(d.nodes.count)", pad: false) { Scroll { ForEach(groups.keys.sorted(), id: \.self) { g in Button { if off.remove(g) == nil { off.insert(g) }; filter() } label: { HStack { Dot(color: g == "#tag" || g == "missing" ? GraphBuild.swift(g) : GraphBuild.swift(g)); Text(g.isEmpty ? "Vault root" : g == "#tag" ? "Tags" : g == "missing" ? "Missing pages" : g).font(.ui(12)).foregroundStyle(off.contains(g) ? C.faint : C.text).strikethrough(off.contains(g)); Spacer(); Text("\(groups[g]!)").font(.mono(10)).foregroundStyle(C.faint) }.padding(.horizontal, 9).padding(.vertical, 6).contentShape(Rectangle()) }.buttonStyle(.plain) } } } }
    @ViewBuilder var showPanel: some View { let d = scene.data; Panel("Show") { VStack(alignment: .leading, spacing: 1) { Check("Tags", $tags); Check("Missing pages", $missing); Check("Suggested links", $suggested); Check("Rule connections", $ties); Check("Transcripts", $transcripts); Check("Turn slowly", $spin) } } }
    @ViewBuilder var forcesPanel: some View { let d = scene.data; Panel("Forces") { VStack(alignment: .leading, spacing: 3) { force("Push apart", $f.repel); force("Pull of links", $f.link); force("Hold to center", $f.center) } } }
    @ViewBuilder var selectedPanel: some View { let d = scene.data; let sel = scene.selected.map { d.nodes[$0] }; Panel("Selected") { if let i = picked.flatMap({ p in e.openInsights.first { $0.id == p } }) { Scroll { InsightDetail(insight: i, compact: true) } } else if let s = sel { if let n = e.note(s.id) { VStack(alignment: .leading, spacing: 8) { Text(n.title).font(.ui(14, .semibold)).foregroundStyle(C.text).lineLimit(2); Flow { Pill(n.folder, GraphBuild.swift(n.folder)); Pill("\(d.degree[scene.selected!]) links") }; Text(n.excerpt).font(.ui(11.5)).foregroundStyle(C.sub).lineLimit(5); Spacer(minLength: 0); HStack { Btn("Open note", .main) { nav.open(note: s.id, e) }; Btn("Ask", .purple) { nav.askSeed = "What do my notes say about \(n.title)?"; nav.tab = .assistant } } } } else { VStack(alignment: .leading, spacing: 8) { Text(s.label).font(.ui(14, .semibold)).foregroundStyle(C.text); if s.kind == .tag { Btn("Show in Brain") { nav.tag = String(s.id.dropFirst()); nav.tab = .brain } } else { Btn("Write this note", .purple) { e.attempt { nav.open(note: try e.newNote(s.label), e) } } } } } } else { Empty("Click a note in the graph") } } }
    @ViewBuilder var connectedPanel: some View { let d = scene.data; let l = scene.selected.map { d.neighbours($0).sorted { d.degree[$0] > d.degree[$1] } } ?? []; Panel("Connected", "\(l.count)", pad: false) { if l.isEmpty { Empty("Nothing selected") } else { Scroll { ForEach(l, id: \.self) { i in Line(title: d.nodes[i].label, trail: "\(d.degree[i])", dot: Color(cg(GraphBuild.color(d.nodes[i]))), lines: 1) { scene.selected = i } } }.padding(4) } } }
    @ViewBuilder var clustersPanel: some View { let d = scene.data; Panel("Clusters", "\(clusters.count)", pad: false) { if clusters.isEmpty { Empty("No clusters yet") } else { Scroll { ForEach(clusters.prefix(20), id: \.self) { c in let top = c.max { (d.degree[$0], $1) < (d.degree[$1], $0) } ?? c[0]; if d.nodes.indices.contains(top) { Line(title: d.nodes[top].label, sub: "\(c.count) notes", lines: 1) { scene.selected = top } } } }.padding(4) } } }
    @ViewBuilder var graphPanel: some View { let d = scene.data; Panel("Brain graph", "\(d.nodes.count) notes \u{00B7} \(d.edges.filter { $0.tie == nil }.count) links" + (d.edges.contains { $0.tie != nil } ? " \u{00B7} \(d.edges.filter { $0.tie != nil }.count) rule connections" : ""), pad: false, trailing: { Field("Find a note", $q) { find() }.frame(width: 150); Seg(items: [(false, "3D"), (true, "2D")], pick: $flat); Btn("Fit") { var c = GraphCamera(); c.flat = flat; c.fit = scene.layout?.extent ?? 10; scene.camera = c } }) { if d.nodes.isEmpty { Empty(e.indexing ? "Reading the vault\u{2026}" : "No notes yet") } else { VStack(spacing: 0) { GraphPane(scene: scene, labels: true, tie: { picked = $0 }) { _ in }; if ties, d.edges.contains(where: { $0.tie != nil }) { Rule(); RelationKey().padding(6) } } } } }
    var columns: [Col] { [
            Col("Show", min: 200, weight: 0.3) { Stack([Stack.part(210, 1.3) { groupsPanel }, Stack.part(196, 0) { showPanel }, Stack.part(170, 0) { forcesPanel }]) },
            Col("Graph", min: 420, weight: 2.2, main: true) { graphPanel },
            Col("Selected", min: 255, weight: 0.6) { Stack([Stack.part(190, 0.8) { selectedPanel }, Stack.part(180, 1.1) { connectedPanel }, Stack.part(170, 0.9) { clustersPanel }]) }] }
    var body: some View { Columns(columns).onAppear { load() }.onChange(of: e.index.notes.values.reduce(0) { $0 ^ $1.sha.hashValue }) { load() }.onChange(of: [tags, missing, suggested, transcripts, ties]) { load() }.onChange(of: e.openInsights.map(\.id)) { load() }.onChange(of: flat) { scene.setFlat(flat) }.onChange(of: f) { scene.setForces(f) }.onChange(of: spin) { scene.spin = spin }.onChange(of: e.unlocked) { load() }
    }
    func cg(_ v: SIMD3<Float>) -> UInt32 { UInt32(v.x * 255) << 16 | UInt32(v.y * 255) << 8 | UInt32(v.z * 255) }
    func force(_ t: String, _ b: Binding<Float>) -> some View { VStack(alignment: .leading, spacing: 0) { Label2(t); Slider(value: b, in: 0.2...3).controlSize(.mini).accessibilityLabel(t) } }
    func load() { scene.colors = GraphBuild.color; scene.background = GraphBuild.back; scene.load(GraphBuild.make(e, tags: tags, suggested: suggested, missing: missing, transcripts: transcripts, ties: ties)); clusters = scene.data.clusters(); filter(); if scene.selected == nil, let n = nav.note, let i = scene.data.nodes.firstIndex(where: { $0.id == n }), nav.tab == .graph { scene.selected = i }; if let p = ProcessInfo.processInfo.environment["NUZEVA_TIE"], picked == nil, let t = scene.data.edges.compactMap(\.tie).first(where: { p == "1" || $0.id == p }) { scene.selected = nil; picked = t.id } }
    func filter() { scene.visible = off.isEmpty ? nil : Set(scene.data.nodes.indices.filter { !off.contains(scene.data.nodes[$0].group) }); scene.restyle() }
    func find() { let s = q.trimmed.lowercased(); guard !s.isEmpty else { return }; if let i = scene.data.nodes.indices.filter({ scene.data.nodes[$0].label.lowercased().contains(s) }).max(by: { scene.data.degree[$0] < scene.data.degree[$1] }) { scene.selected = i } else { e.say("No note is called that.") } }
}

// MARK: Library
struct LibraryTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var channel: String?
    @State private var q = ""
    @State private var chan = ""
    @State private var busy = false
    @State private var wq = ""
    @State private var arts: [WikiArticle] = []
    @State private var found: String?
    @State private var finding = false
    @StateObject private var reader = WikiReader()
    @State private var t: Transcript?
    @State private var inside = ""
    @State private var side = "transcript"
    @State private var filled: String?
    var notes: [Note] { e.visibleNotes.filter(\.isTranscript) }
    static func channel(_ n: Note) -> String { let p = n.path.split(separator: "/"); return p.count > 1 ? String(p[p.count - 2]) : "Other" }
    var body: some View { let by = Dictionary(grouping: notes, by: Self.channel), l = notes.filter { n in (channel == nil || Self.channel(n) == channel) && (q.trimmed.isEmpty || "\(n.title) \(n.body)".localizedCaseInsensitiveContains(q.trimmed)) }
        Columns([
            Col("Channels", min: 225, weight: 0.4) { Stack([
                Stack.part(220, 1.2) { Panel("Channels", "\(notes.count) transcripts", pad: false) { Scroll { Line(title: "All", trail: "\(notes.count)", dot: C.cyan, selected: channel == nil, lines: 1) { channel = nil }; ForEach(by.keys.sorted(), id: \.self) { k in Line(title: k, trail: "\(by[k]!.count)", dot: C.red, selected: channel == k, lines: 1) { channel = k } } }.padding(4) } },
                Stack.part(260, 0.8) { Panel("Sync", e.isPrimary ? "same queue as YTT" : "runs on the Primary") { VStack(alignment: .leading, spacing: 8) { Field("Channel, playlist or video link", $chan) { addChannel() }; HStack { Btn("Follow") { addChannel() }; Btn(busy ? "Syncing" : "Sync now", .purple) { busy = true; Task { do { e.say(try await e.syncTranscripts()) } catch { e.say(error.localizedDescription, bad: true) }; busy = false } }.disabled(busy || e.channels.isEmpty) }
                    Scroll { ForEach(e.channels) { c in HStack { Text(c.name).font(.ui(11.5)).foregroundStyle(C.text).lineLimit(1); Spacer(); Btn("Remove") { e.delete(c) } }.padding(.vertical, 2) } }; Btn("Import captions\u{2026}") { if let u = pickFolder("Choose a caption file: .vtt, .srt, .json3, .srv1, .srv2, .srv3 or .ttml", files: true, folders: false) { e.attempt("Added to the library.") { nav.transcript = try e.importCaptions(u, channel: channel ?? "Imported") } } } } } }]) },
            Col("Transcripts", min: 260, weight: 0.6) { Panel("Transcripts", "\(l.count)", pad: false) { VStack(spacing: 0) { Field("Search what was said", $q).padding(8); Rule(); if l.isEmpty { Empty(notes.isEmpty ? "No transcripts yet" : "Nothing found", notes.isEmpty ? "Follow a channel or import captions." : "") } else { Scroll { ForEach(l.prefix(400)) { n in Line(title: n.title, sub: "\(Self.channel(n)) \u{00B7} \(Clock.day(n.created))", dot: C.red, selected: side == "transcript" && n.path == t?.path) { nav.transcript = n.path; side = "transcript" }; Rule() } }.padding(4) } } } },
            Col("Reader", min: 390, weight: 1.4, main: true) { if side == "wiki" { WikiReaderView(reader: reader, leave: { side = "transcript" }, search: { wq = $0; find() }) } else { transcript() } },
            Col("Wikipedia", min: 260, weight: 0.6) { Stack([
                Stack.part(300, 1.5) { Panel("Offline Wikipedia", e.wikiShown.text, pad: false) { VStack(spacing: 0) { Field("Search the encyclopedia", $wq) { find() }.padding(8); Rule()
                    if let h = e.wikiShown.hint { HStack(alignment: .top) { Small(h, C.amber).frame(maxWidth: .infinity, alignment: .leading); Btn("Retry") { Task { await e.refreshWiki() } } }.padding(8); Rule() }
                    if let f = found, e.wikiShown.hint == nil { HStack(alignment: .top) { Small(f, C.amber).frame(maxWidth: .infinity, alignment: .leading); Btn("Retry") { find() } }.padding(8); Rule() }
                    if finding, arts.isEmpty { Empty("Searching\u{2026}") } else if arts.isEmpty { VStack { Empty(wq.trimmed.isEmpty ? "Search for an article" : found == nil ? "Not in the offline library" : "The search did not finish"); if !wq.trimmed.isEmpty { Btn("Get \u{201C}\(wq.trimmed.clipped(24))\u{201D} and keep it", .purple) { e.attempt("Kept for offline use.") { if let a = try await e.wiki?.add(wq.trimmed) { arts = [a]; open(a); await e.refreshWiki() } } }.padding(.bottom, 12) } } } else { Scroll { ForEach(arts) { a in Line(title: a.title, sub: a.abstract.clipped(110), dot: C.blue, selected: side == "wiki" && reader.wanted?.title == a.title) { open(a) }; Rule() } }.padding(4) } } } },
                Stack.part(140, 0.7) { Panel("Cited", "in your chats", pad: false) { let c = Dictionary(e.chats.flatMap(\.turns).flatMap(\.sources).filter { $0.kind == "wikipedia" || $0.kind == "transcript" }.map { ($0.id, $0) }) { a, _ in a }.values.sorted { $0.title < $1.title }; if c.isEmpty { Empty("Nothing cited yet") } else { Scroll { ForEach(c) { s in Line(title: s.title, sub: s.detail, dot: s.kind == "wikipedia" ? C.blue : C.red, lines: 1) { nav.open(source: s, e) } } }.padding(4) } } }]) }
        ]).onAppear { if let a = nav.article { nav.article = nil; wq = a; find(open: true) }; if nav.transcript == nil { first() }; loadT() }.task(id: "\(e.sync.connected)\(e.isPrimary)") { await e.refreshWiki() }.onChange(of: nav.transcript) { if nav.transcript != filled { side = "transcript" }; filled = nil; loadT() }.onChange(of: nav.article) { if let a = nav.article { nav.article = nil; wq = a; find(open: true) } }.onChange(of: notes.count) { if t == nil { first(); loadT() } }
    }
    /// Shows the first transcript when none was picked. That must not cover an article being opened.
    func first() { filled = notes.first?.path; nav.transcript = filled }
    func loadT() { t = nav.transcript.flatMap { p in e.note(p).map { Transcript(note: $0, text: e.text(p)) } } }
    func transcript() -> some View { Panel("Reader", t?.channel ?? "", trailing: { if t != nil { Field("Find", $inside).frame(width: 130) } }) { if let t { let lines = inside.trimmed.isEmpty ? t.lines : t.lines.filter { $0.text.localizedCaseInsensitiveContains(inside.trimmed) }; VStack(alignment: .leading, spacing: 8) {
        Text(t.title).font(.ui(17, .semibold)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true); HStack { Pill(t.channel, C.red); if !t.duration.isEmpty { Pill(t.duration) }; if !t.published.isEmpty { Pill(t.published) } }
        ScrollViewReader { r in ScrollView { LazyVStack(alignment: .leading, spacing: 0) { ForEach(lines) { l in HStack(alignment: .firstTextBaseline, spacing: 10) { Button { if let u = t.watchURL { openURL(u + (u.contains("?") ? "&" : "?") + "t=\(l.seconds)s") } } label: { Text(l.stamp).font(.mono(11)).foregroundStyle(C.cyan) }.buttonStyle(.plain).help("Open the video here"); Text(l.text).font(.ui(13)).foregroundStyle(C.text).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }.padding(.vertical, 5).padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading).background(nav.seconds == l.seconds ? C.selected : .clear).id(l.id).contextMenu { Button("Save as a quote") { e.attempt("Quote saved.") { try e.newNote("Quote: \(l.text.clipped(50))", body: "> \(l.text)\n\n[[\(((t.path as NSString).lastPathComponent as NSString).deletingPathExtension)]] at \(l.stamp)\n", tags: ["quote"]) } } } } } }.onAppear { jump(r, lines) }.onChange(of: nav.seconds) { jump(r, lines) } }
        HStack { if let u = t.watchURL { Btn("Watch on YouTube") { openURL(u) } }; Btn("Open as note") { nav.note = t.path; nav.folder = String(t.path.split(separator: "/").first ?? ""); nav.tab = .brain }; Btn("Ask about it", .purple) { nav.askSeed = "What is said in \(t.title)?"; nav.tab = .assistant } }
    } } else { Empty("Pick a transcript") } } }
    func jump(_ r: ScrollViewProxy, _ l: [TranscriptLine]) { if let s = nav.seconds, let x = l.first(where: { $0.seconds >= s }) { r.scrollTo(x.id, anchor: .center) } }
    func find(open o: Bool = false) {
        let s = wq; guard !s.trimmed.isEmpty else { arts = []; found = nil; return }; finding = true
        Task { let r = await e.wikiFind(s); guard s == wq else { return }; arts = r.hits; found = r.problem; finding = false; if o { open(arts.first { $0.title.lowercased() == s.lowercased() } ?? WikiArticle(title: s, url: "", abstract: "", text: "")) } }
    }
    func open(_ a: WikiArticle) { side = "wiki"; reader.open(a, e) }
    func addChannel() { let u = chan.trimmed; guard let x = URL(string: u), x.scheme?.hasPrefix("http") == true else { e.say("Paste a full link, starting with https.", bad: true); return }; e.put(TranscriptChannel(id: Hash.sha256(Data(u.utf8)).prefix(16).description, name: x.lastPathComponent.isEmpty ? u : x.lastPathComponent, url: u)); chan = "" }
}

// MARK: Assistant
struct AssistantTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var q = ""
    @State private var scope = AskScope()
    @State private var live = ""
    @State private var busy = false
    @State private var job: Task<Void, Never>?
    @State private var open: String?
    @State private var topic = ""
    @State private var form = "blog"
    @State private var about: WikiArticle?
    var chat: ChatLog? { nav.chat.flatMap { id in e.chats.first { $0.id == id } } }
    var body: some View {
        Columns([
            Col("Context", min: 220, weight: 0.45) { Stack([
                Stack.part(165, 0) { Panel("Context", "what it may read") { VStack(alignment: .leading, spacing: 1) { Check("Notes", $scope.notes); Check("News", $scope.news); Check("Transcripts", $scope.transcripts); Check("Wikipedia", $scope.library); Small("Secret notes are never read.") } } },
                Stack.part(200, 1) { Panel("Chats", "\(e.chats.count)", pad: false, trailing: { Btn("New") { nav.chat = nil } }) { if e.chats.isEmpty { Empty("No chats yet") } else { Scroll { ForEach(e.chats) { c in Line(title: c.title, sub: Clock.ago(c.at), selected: c.id == nav.chat, lines: 1) { nav.chat = c.id }.contextMenu { Button("Delete") { if nav.chat == c.id { nav.chat = nil }; e.delete(c) }; Button("Save as note") { save(c) } } } }.padding(4) } } }]) },
            Col("Ask", min: 420, weight: 1.8, main: true) { Panel("Ask", chat?.title ?? "New chat", trailing: { if let c = chat { Btn("Save as note") { save(c) } } }) { VStack(spacing: 10) {
                ScrollViewReader { r in ScrollView { VStack(alignment: .leading, spacing: 14) {
                    if chat == nil, !busy { VStack(alignment: .leading, spacing: 8) { Text("Ask your notes, the news and your library.").font(.ui(16, .semibold)).foregroundStyle(C.text); Small("It finds sources first and shows them. " + (e.answerModel == nil ? "With no model chosen, it lists the matches." : "Then \(e.answerModel!.name) answers on this Mac."), C.sub); ForEach(["What is still open in my projects?", "What happened today that touches my notes?", "What did I save this week?"], id: \.self) { s in Btn(s) { q = s; send() } } }.padding(.vertical, 20) }
                    ForEach(chat?.turns ?? []) { t in turn(t) }
                    if busy { VStack(alignment: .leading, spacing: 6) { Label2(live.isEmpty ? "Finding sources" : "Writing"); if !live.isEmpty { Text(live).font(.ui(13)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true) } } }
                    Color.clear.frame(height: 1).id("end")
                }.frame(maxWidth: .infinity, alignment: .leading) }.onChange(of: chat?.turns.count) { r.scrollTo("end") }.onChange(of: live) { r.scrollTo("end") } }
                if let a = about { HStack { Pill("About: \(a.title.clipped(50))", C.cyan); Small("Wikipedia, offline"); Spacer(); Btn("Remove") { about = nil } } }
                HStack { Field("Ask a question", $q) { send() }; if busy { Btn("Stop", .danger, small: false) { job?.cancel(); busy = false } } else { Btn("Ask", .main, small: false) { send() }.disabled(q.trimmed.isEmpty) } } } } },
            Col("Ideas", min: 260, weight: 0.7) { Stack([
                Stack.part(280, 1.5) { Panel("Ideas", "\(e.ideas.count)") { VStack(alignment: .leading, spacing: 8) { HStack { Field("About what?", $topic) { think() }; Btn("Suggest", .purple) { think() }.disabled(topic.trimmed.isEmpty || !e.modelBusy.isEmpty) }; Seg(items: [("blog", "Post"), ("video", "Video"), ("project", "Project")], pick: $form)
                    if e.ideas.isEmpty { Empty("No ideas yet", "They need an answer model.") } else { Scroll { ForEach(e.ideas) { i in VStack(alignment: .leading, spacing: 4) { Text(i.title).font(.ui(12.5, .medium)).foregroundStyle(C.text); if !i.body.isEmpty { Text(i.body).font(.ui(11.5)).foregroundStyle(C.sub) }; HStack(spacing: 6) { if i.origin.hasPrefix("mlx") { Pill("MLX", C.purple) }; Pill(i.form); Spacer(); Btn(i.saved ? "Saved" : "Save") { e.attempt("Saved as a note.") { try e.newNote(i.title, body: "# \(i.title)\n\n\(i.body)\n", tags: ["idea"]); var x = i; x.saved = true; e.put(x) } }.disabled(i.saved); Btn("Drop") { e.delete(i) } } }.padding(.vertical, 7); Rule() } } } } } },
                Stack.part(190, 0.6) { Panel("Model", e.modelBusy.isEmpty ? "idle" : e.modelBusy) { VStack(alignment: .leading, spacing: 8) { let m = e.models.filter { !$0.forSearch }; if m.isEmpty { Small("No answer model is on this Mac. Answers list the matches until you choose one.", C.sub) } else { Picker("", selection: $e.local.answerModel) { Text("None").tag("-"); ForEach(m) { Text("\($0.name) (\(Bytes.text($0.bytes)))").tag($0.id) } }.labelsHidden() }; Small("Runs in its own process on this Mac. If it stops, the app keeps going."); HStack { Btn("Models") { nav.tab = .settings }; Btn("Free memory") { Task { await e.worker.stop() } } } } } }]) }
        ]).onAppear { seed() }.onChange(of: nav.askSeed) { seed() }
    }
    func seed() { if let s = nav.askSeed { about = nav.askAbout; nav.askAbout = nil; q = s; nav.askSeed = nil; nav.chat = nil } else if nav.chat == nil, !busy { nav.chat = e.chats.first?.id } }
    @ViewBuilder func turn(_ t: ChatTurn) -> some View {
        if t.role == "user" { Text(t.text).font(.ui(13, .medium)).foregroundStyle(C.text).padding(10).background(C.selected).overlay(Rectangle().strokeBorder(C.border)).frame(maxWidth: .infinity, alignment: .trailing).textSelection(.enabled) }
        else { VStack(alignment: .leading, spacing: 8) {
            HStack { Pill(t.origin.hasPrefix("mlx:") ? "MLX \u{00B7} \(t.origin.dropFirst(4).split(separator: "/").last ?? "")" : t.origin == "nuzehub" ? "From NuzeHub" : "Search only", t.origin.hasPrefix("mlx") ? C.purple : C.sub) }
            RichText(s: t.text); if t.origin.hasPrefix("mlx"), !t.sources.isEmpty, t.text.range(of: #"\[\d+\]"#, options: .regularExpression) == nil { Small("The model did not cite a source here. Check it against the list.", C.amber) }
            if !t.sources.isEmpty { Flow { ForEach(t.sources) { s in Button { nav.open(source: s, e) } label: { Pill("\(s.n) \(s.title.clipped(28))", s.kind == "note" ? C.blue : s.kind == "news" ? C.amber : s.kind == "transcript" ? C.red : C.cyan) }.buttonStyle(.plain).help("\(s.detail): \(s.text.clipped(300))") } } }
        } }
    }
    func send() { let s = q; guard !s.trimmed.isEmpty, !busy else { return }; q = ""; busy = true; live = ""; job = Task { do { let c = try await e.ask(s, in: chat, scope: scope, about: about) { p in Task { @MainActor in live += p } }; nav.chat = c.id } catch { if !Task.isCancelled { e.say(error.localizedDescription, bad: true); q = s } }; busy = false; live = "" } }
    func think() { let t = topic; e.attempt { try await e.ideas(from: t, form: form) } }
    func save(_ c: ChatLog) { e.attempt("Saved to your inbox.") { try e.newNote("Chat: \(c.title)", body: "# \(c.title)\n\n" + c.turns.map { "**\($0.role == "user" ? "You" : "Nuzeva")**\n\n\($0.text)\n" + $0.sources.map { "\n[\($0.n)] \($0.kind == "note" ? "[[\((($0.ref as NSString).lastPathComponent as NSString).deletingPathExtension)]]" : $0.title)" }.joined() }.joined(separator: "\n\n") + "\n", tags: ["chat"]) } }
}
