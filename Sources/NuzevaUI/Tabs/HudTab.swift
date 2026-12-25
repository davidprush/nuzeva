import SwiftUI
import NuzevaCore
import NuzevaBrain
import NuzevaWorld
import NuzevaGraph
import NuzevaHazards

struct HudTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @Binding var arrange: Bool
    static let start = ["left": ["sitrep", "hazards"], "mid": ["alerts", "previews", "pulse", "dock"], "right": ["intel", "watch"]]
    static let names = ["sitrep": "Sitrep", "hazards": "Hazards", "alerts": "Alerts", "previews": "World and Brain", "pulse": "Second brain", "dock": "Day dock", "intel": "Intel feed", "watch": "Watchlist"]
    static let size: [String: (CGFloat, CGFloat)] = ["sitrep": (300, 1.4), "hazards": (140, 0.8), "alerts": (66, 0), "previews": (200, 1.3), "pulse": (190, 0.7), "dock": (92, 0), "intel": (220, 1.2), "watch": (200, 1)]
    var layout: [String: [String]] {
        var l = e.local.panelOrder.isEmpty ? Self.start : e.local.panelOrder; let have = Set(l.values.flatMap { $0 })
        for (c, ids) in Self.start { for i in ids where !have.contains(i) { l[c, default: []].append(i) } }
        return l.mapValues { $0.filter { Self.names[$0] != nil } }
    }
    func shown(_ c: String) -> [String] { (layout[c] ?? []).filter { !e.local.hiddenPanels.contains($0) } }
    var body: some View {
        VStack(spacing: 8) {
            if arrange { HStack(spacing: 8) { Label2("Arrange panels"); Small("Drag a panel onto another, or use its arrows. Saved on this Mac only."); Spacer(); ForEach(e.local.hiddenPanels, id: \.self) { h in Btn("Show \(Self.names[h] ?? h)") { e.local.hiddenPanels.removeAll { $0 == h } } }; Btn("Reset") { e.local.panelOrder = [:]; e.local.hiddenPanels = []; e.local.panelHeights = [:] }; Btn("Done", .main) { arrange = false } }.padding(.horizontal, 4) }
            Columns([Col("Desk", min: 268) { column("left") }, Col("World and brain", min: 420, weight: 1.6, main: true) { column("mid") }, Col("Intel", min: 262) { column("right") }].filter { c in arrange || !shown(c.name == "Desk" ? "left" : c.name == "Intel" ? "right" : "mid").isEmpty })
        }
    }
    func column(_ c: String) -> some View {
        let ids = shown(c)
        return Group { if ids.isEmpty { Empty("Empty column", "Drop a panel here.").background(C.panel).dropDestination(for: String.self) { x, _ in x.first.map { move($0, to: c, before: nil) }; return true } } else {
            Stack(ids.map { id in let s = Self.size[id]!, m = CGFloat(e.local.panelHeights[id] ?? 1); return Stack.part(s.0 * max(1, m), s.1 * m) { panel(id).overlay { if arrange { handles(id, c) } }.dropDestination(for: String.self) { x, _ in guard arrange, let y = x.first, y != id else { return false }; move(y, to: c, before: id); return true } } }) } }
    }
    func move(_ id: String, to c: String, before: String?) { guard Self.names[id] != nil else { return }; var l = layout; for k in l.keys { l[k]?.removeAll { $0 == id } }; let i = before.flatMap { l[c]?.firstIndex(of: $0) } ?? l[c]?.count ?? 0; l[c, default: []].insert(id, at: i); e.local.panelOrder = l }
    func shift(_ id: String, _ c: String, _ d: Int) { var l = layout; guard let i = l[c]?.firstIndex(of: id), let n = l[c]?.count, (0..<n).contains(i + d) else { return }; l[c]!.swapAt(i, i + d); e.local.panelOrder = l }
    func handles(_ id: String, _ c: String) -> some View {
        let order = ["left", "mid", "right"], i = order.firstIndex(of: c)!
        return ZStack { Color.black.opacity(0.55); VStack(spacing: 6) { Text(Self.names[id]!).font(.ui(12, .semibold)).foregroundStyle(C.text); HStack(spacing: 4) { Btn("\u{2191}") { shift(id, c, -1) }; Btn("\u{2193}") { shift(id, c, 1) }; if i > 0 { Btn("\u{2190}") { move(id, to: order[i - 1], before: nil) } }; if i < 2 { Btn("\u{2192}") { move(id, to: order[i + 1], before: nil) } }; Btn("Taller") { e.local.panelHeights[id] = min(3, (e.local.panelHeights[id] ?? 1) + 0.25) }; Btn("Shorter") { e.local.panelHeights[id] = max(0.5, (e.local.panelHeights[id] ?? 1) - 0.25) }; Btn("Hide", .danger) { e.local.hiddenPanels.append(id) } } } }.draggable(id)
    }
    @ViewBuilder func panel(_ id: String) -> some View { switch id { case "sitrep": Sitrep(); case "hazards": HazardPanel(); case "alerts": AlertBar(); case "previews": Previews(); case "pulse": Pulse(); case "dock": Dock(); case "intel": Intel(); default: WatchPanel() } }
}

struct Sitrep: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav
    var body: some View { Panel("Sitrep", Clock.format(Date(), "EEE, MMM d")) { VStack(alignment: .leading, spacing: 8) {
        let h = Calendar.current.component(.hour, from: Date()), name = e.prefs.displayName
        Text((h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening") + (name.isEmpty ? "." : ", \(name).")).font(.ui(15, .semibold)).foregroundStyle(C.text)
        HStack(spacing: 6) { Tile(label: "Stories", value: "\(e.ranked.count)"); Tile(label: "New < 2 h", value: "\(e.ranked.filter { ($0.story.published.map { Date().timeIntervalSince($0) } ?? 1e9) < 7200 }.count)", color: C.amber); Tile(label: "Tasks", value: "\(e.openTasks.count)") }
        Label2("World developments")
        if e.ranked.isEmpty { Empty(e.refreshing.contains("news") ? "Fetching feeds\u{2026}" : "No stories yet") } else { Scroll { ForEach(Array(e.ranked.prefix(12).enumerated()), id: \.element.id) { i, r in Button { nav.story = r.id; nav.tab = .news } label: { HStack(alignment: .firstTextBaseline, spacing: 9) { Text(String(format: "%02d", i + 1)).font(.mono(11, .semibold)).foregroundStyle(C.cyan); VStack(alignment: .leading, spacing: 2) { Text(r.story.title).font(.ui(12.5)).foregroundStyle(C.text).lineLimit(2).multilineTextAlignment(.leading); Text(r.story.source).font(.mono(10)).foregroundStyle(C.faint) }; Spacer(minLength: 0) }.padding(.vertical, 5).contentShape(Rectangle()) }.buttonStyle(.plain); Rule() } } }
        HStack { Btn(e.answerModel == nil ? "Write the brief" : "Write the brief with MLX", .purple) { nav.tab = .news; e.attempt("The brief is ready.") { try await e.writeBrief(model: e.answerModel != nil) } }; Btn("Open News \u{2192}") { nav.tab = .news } }
    } } } }
struct HazardPanel: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav
    var body: some View { let l = e.world.hazards.filter { Date().timeIntervalSince($0.at) < 86400 * 2 }.sorted { ($0.severity, $0.at) > ($1.severity, $1.at) }.prefix(20)
        Panel("Hazards", "48 h", pad: false, trailing: { Btn("Globe \u{2192}") { nav.tab = .globe } }) { if l.isEmpty { Empty(e.refreshing.contains("hazards") ? "Fetching\u{2026}" : "Nothing listed") } else { Scroll { ForEach(Array(l)) { h in Line(title: h.title, trail: h.kind == .quake ? "\(h.measure) \u{00B7} \(Clock.ago(h.at))" : h.measure, dot: sevColor(h.severity.rawValue), lines: 1) { nav.hazard = h.id; nav.tab = .globe }; Rule() } }.padding(.horizontal, 4) } } } }
struct AlertBar: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav; @State private var i = 0; let clock = Timer.publish(every: 9, on: .main, in: .common).autoconnect()
    var body: some View { let l: [(String, String, () -> Void)] = e.notices.filter { Date().timeIntervalSince($0.at) < 86400 && $0.level != "info" }.prefix(3).map { n in (n.level == "bad" ? "ALERT" : "NOTICE", "\(n.title)\(n.body.isEmpty ? "" : " \u{00B7} \(n.body)")", { nav.tab = Tab(rawValue: n.link) ?? .day }) } + e.ranked.map(\.story).filter { NuzevaFeedsBreaking($0) }.prefix(3).map { s in ("BREAKING", s.title, { nav.story = s.url; nav.tab = .news }) }
        Panel("Alerts", Clock.format(Date(), "HH:mm")) { if l.isEmpty { Text("All quiet. Nothing needs you right now.").font(.ui(12.5)).foregroundStyle(C.sub) } else { let x = l[i % l.count]; Button(action: x.2) { HStack(spacing: 8) { Text(x.0).font(.mono(11, .bold)).foregroundStyle(C.amber); Text(x.1).font(.ui(12.5)).foregroundStyle(C.text).lineLimit(1); Spacer(); Text("\(i % l.count + 1) / \(l.count)").font(.mono(10)).foregroundStyle(C.faint) }.contentShape(Rectangle()) }.buttonStyle(.plain) } }.onReceive(clock) { _ in i += 1 } } }
struct Previews: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav; @State private var cam = GlobeCamera(lat: 22, lon: -30, zoom: 0.98)
    var body: some View { HStack(spacing: 8) {
        Panel("World", "3D globe", pad: false, trailing: { Btn("Open globe") { nav.tab = .globe } }) { GlobePane(camera: $cam, look: .init(), hazards: e.world.hazards.filter { $0.severity >= .elevated && Date().timeIntervalSince($0.at) < 86400 * 2 }, stories: [:], pins: [], labels: false) { h in nav.hazard = h; nav.tab = .globe } }
        Panel("Brain", "3D graph", pad: false, trailing: { Btn("Open graph", .purple) { nav.tab = .graph } }) { GraphPreview() }
    }.onAppear { if let h = e.world.hazards.first(where: { $0.severity == .severe }) { cam.lon = h.lon; cam.lat = h.lat * 0.5 } } } }
struct GraphPreview: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav; @StateObject private var scene = GraphScene()
    var body: some View { GraphPane(scene: scene, labels: false) { p in if let p { nav.open(note: p, e) } }.onAppear { load() }.onChange(of: e.index.notes.count) { load() } }
    func load() { scene.colors = GraphBuild.color; scene.background = GraphBuild.back; scene.load(GraphBuild.make(e, tags: false, suggested: false)); scene.spin = !e.index.notes.isEmpty } }
struct Pulse: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav
    var body: some View { let n = e.visibleNotes, day = Clock.day(); Panel("Second brain", "pulse", trailing: { Label2("From your vault") }) { VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 6) { Tile(label: "Inbox", value: "\(n.filter { $0.folder == "00 Inbox" }.count)", color: C.amber); Tile(label: "Edited today", value: "\(n.filter { Clock.day($0.updated) == day }.count)"); Tile(label: "Links", value: "\(e.index.linkCount)", color: C.purple); Tile(label: "Index", value: e.indexing ? "\u{2026}" : "100%", color: C.green) }
        if n.isEmpty { Empty(e.indexing ? "Reading the vault\u{2026}" : "No notes yet") } else { Scroll { ForEach(n.filter { !$0.isTranscript && $0.folder != "Templates" }.prefix(8)) { x in Line(title: x.title, sub: "\(e.index.neighbours(x.path).count) links \u{00B7} edited \(Clock.ago(x.updated))", trail: x.folder.replacing(pattern: #"^\d+ "#, with: "").uppercased(), dot: GraphBuild.swift(x.folder), lines: 1) { nav.open(note: x.path, e) } } } }
    } } } }
struct Dock: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav
    var body: some View { let done = e.tasks.filter { $0.isDone() }.count, all = e.tasks.count; Panel("Day dock") { HStack(spacing: 14) {
        VStack(alignment: .leading, spacing: 3) { Label2("Next event"); Text(e.nextEvent.map { "\(Clock.format($0.start, Calendar.current.isDateInToday($0.start) ? "HH:mm" : "EEE HH:mm")) \($0.title)" } ?? "Nothing planned").font(.ui(12, .medium)).foregroundStyle(C.text).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .leading, spacing: 4) { Label2("Tasks \(done) / \(all)"); Text(e.openTasks.first?.title ?? "All done").font(.ui(12)).foregroundStyle(C.text).lineLimit(1); GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(C.border); Capsule().fill(C.button).frame(width: all == 0 ? 0 : g.size.width * CGFloat(done) / CGFloat(all)) } }.frame(height: 4) }.frame(maxWidth: .infinity, alignment: .leading)
        FocusButtons()
    } } } }
struct FocusButtons: View { @EnvironmentObject var e: Engine
    var body: some View { if let f = e.focusEnd { TimelineView(.periodic(from: .now, by: 1)) { t in let s = max(0, Int(f.timeIntervalSince(t.date))); HStack(spacing: 6) { Text(String(format: "%02d:%02d", s / 60, s % 60)).font(.mono(15, .semibold)).foregroundStyle(C.cyan); Btn("Stop") { e.focusEnd = nil } } } } else { HStack(spacing: 5) { Btn("Focus 25 m") { e.focusEnd = Date().addingTimeInterval(1500) }; Btn("50 m") { e.focusEnd = Date().addingTimeInterval(3000) } } } } }
struct Intel: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav
    var body: some View { let l = e.ranked.map(\.story).sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }.prefix(60)
        Panel("Intel feed", "\(l.count) of \(e.world.stories.count)", pad: false, trailing: { Btn("All") { nav.tab = .news } }) { if l.isEmpty { Empty(e.refreshing.contains("news") ? "Fetching feeds\u{2026}" : "No stories yet") } else { Scroll { ForEach(Array(l)) { s in Line(title: s.title, sub: "\(s.source) \u{00B7} \(Clock.ago(s.published))", trail: s.country ?? "", dot: C.blue, trailColor: C.cyan) { nav.story = s.url; nav.tab = .news }; Rule() } }.padding(.horizontal, 4) } } } }
struct WatchPanel: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav
    var body: some View { Panel("Watchlist", e.world.quotesAt.map { Clock.ago($0) } ?? "", pad: false, trailing: { Btn("Charts") { nav.tab = .markets } }) { if e.watch.isEmpty { Empty("No symbols", "Add some in Markets.") } else { Scroll { ForEach(e.watch) { w in QuoteRow(symbol: w.id, selected: false) { nav.symbol = w.id; nav.tab = .markets }; Rule() } }.padding(.horizontal, 4) } } } }
struct QuoteRow: View { @EnvironmentObject var e: Engine; let symbol: String, selected: Bool; let action: () -> Void
    var body: some View { let q = e.quote(symbol); Button(action: action) { HStack(spacing: 8) { Text(e.label(symbol)).font(.mono(11, .medium)).foregroundStyle(C.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading); if let q { Spark(points: q.points, up: q.percent >= 0).frame(width: 48, height: 18); Text(Fmt.price(q.price)).font(.mono(11)).foregroundStyle(C.text).lineLimit(1).fixedSize(); Text(Fmt.percent(q.percent)).font(.mono(10.5)).foregroundStyle(q.percent >= 0 ? C.green : C.red).frame(width: 58 * Theme.scale, alignment: .trailing) } else { Text(e.world.quotesFailed[symbol] == nil ? "waiting" : "no data").font(.mono(10.5)).foregroundStyle(C.faint) } }.padding(.horizontal, 7).frame(minHeight: 29).background(selected ? C.selected : .clear).contentShape(Rectangle()) }.buttonStyle(.plain) } }
