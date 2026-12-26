import SwiftUI
import NuzevaCore
import NuzevaBrain
import NuzevaConnect
import NuzevaGraph

struct GraphTab: View {
    enum Insight: String, CaseIterable { case hubs, bridges, isolated }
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
    @State private var show = GraphFilter.all
    @State private var insight = Insight.hubs
    @State private var similar: [ConnectedState.Hint] = []
    @State private var f = Forces()
    @State private var q = ""
    @State private var asked = false

    // MARK: Left
    var groupsPanel: some View { let d = scene.data, count = Dictionary(grouping: d.nodes, by: \.group).mapValues(\.count), color = scene.palette.groups(Set(count.keys))
        return Panel("Groups", "\(d.nodes.count)", pad: false) { Scroll { ForEach(count.keys.sorted(), id: \.self) { g in Button { if off.remove(g) == nil { off.insert(g) }; filter() } label: { HStack {
            // The dot has a color only while the graph is colored by group, so it never says something the picture does not.
            Circle().fill(scene.mode == .group ? Color(color[g] ?? scene.palette.neutral) : C.faint.opacity(0.6)).frame(width: 8, height: 8)
            Text(g.isEmpty ? "Vault root" : g == "#tag" ? "Tags" : g == "missing" ? "Missing pages" : g).font(.ui(12)).foregroundStyle(off.contains(g) ? C.faint : C.text).strikethrough(off.contains(g)).lineLimit(1); Spacer(); Text("\(count[g]!)").font(.mono(10)).foregroundStyle(C.faint)
        }.padding(.horizontal, 9).padding(.vertical, 6).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityValue(off.contains(g) ? "hidden" : "shown") } } } }
    var showPanel: some View { Panel("Show") { VStack(alignment: .leading, spacing: 1) {
        Seg(items: [(GraphFilter.all, "All"), (.linked, "Linked"), (.isolated, "Isolated")], pick: $show).padding(.bottom, 5)
        Check("Tags", $tags); Check("Missing pages", $missing); Check("Suggested links", $suggested); Check("Rule connections", $ties); Check("Transcripts", $transcripts); Check("Turn slowly", $spin) } } }
    var forcesPanel: some View { Panel("Forces") { VStack(alignment: .leading, spacing: 3) { force("Push apart", $f.repel); force("Pull of links", $f.link); force("Hold to center", $f.center) } } }

    // MARK: Middle
    var counts: String { let d = scene.data, k = d.edges.map(d.kind), s = k.filter { $0 == .suggested }.count, r = k.filter { $0 == .rule }.count, n = d.nodes.filter { $0.kind == .note || $0.kind == .transcript }.count
        return "\(n) notes \u{00B7} \(k.count - s - r) links" + (s > 0 ? " \u{00B7} \(s) suggested" : "") + (r > 0 ? " \u{00B7} \(r) rule connections" : "") }
    var graphPanel: some View { let d = scene.data
        return Panel("Brain graph", counts, pad: false, trailing: { Field("Find a note", $q) { find() }.frame(width: 150); Seg(items: [(false, "3D"), (true, "2D")], pick: $flat); Btn("Fit") { fit() } }) {
            if d.nodes.isEmpty { Empty(e.indexing ? "Reading the vault\u{2026}" : "No notes yet") } else { VStack(spacing: 0) {
                HStack(spacing: 8) { Label2("Color by"); Seg(items: GraphColorMode.allCases.map { ($0, $0.label) }, pick: $scene.mode); Spacer(minLength: 0) }.padding(.horizontal, 10).padding(.vertical, 6); Rule()
                GraphPane(scene: scene, labels: true, tie: { picked = $0 }) { _ in }.overlay(alignment: .topLeading) { focusBar }
                Rule(); GraphLegend(data: d, analytics: scene.analytics, palette: scene.palette, mode: scene.mode) } } } }
    /// Says which cluster is in focus, with the way out.
    @ViewBuilder var focusBar: some View { if let k = scene.cluster, let h = scene.analytics.head(k) {
        HStack(spacing: 8) { Circle().fill(Color(scene.palette.cluster(k))).frame(width: 8, height: 8); Text(scene.data.nodes[h].label.clipped(30)).font(.ui(12, .semibold)).foregroundStyle(C.text).lineLimit(1); Small("\(scene.analytics.clusters[k].count) notes", C.sub).lineLimit(1).fixedSize(); Btn("Show all") { focus(nil) } }
            .padding(.leading, 10).padding(.trailing, 5).padding(.vertical, 5).background(RoundedRectangle(cornerRadius: Theme.mac ? 8 : 0).fill(C.panel)).overlay(RoundedRectangle(cornerRadius: Theme.mac ? 8 : 0).strokeBorder(C.border)).padding(10) } }

    // MARK: Right
    @ViewBuilder var selectedPanel: some View { let d = scene.data; Panel("Selected") {
        if let i = picked.flatMap({ p in e.openInsights.first { $0.id == p } }) { Scroll { InsightDetail(insight: i, compact: true) } }
        else if let x = scene.selected, d.nodes.indices.contains(x) { let s = d.nodes[x]; if let n = e.note(s.id) { VStack(alignment: .leading, spacing: 8) {
            Text(n.title).font(.ui(14, .semibold)).foregroundStyle(C.text).lineLimit(2)
            Flow { Pill(n.folder.isEmpty ? "Vault root" : n.folder, Color(scene.palette.groups(Set(d.nodes.map(\.group)))[n.folder] ?? scene.palette.neutral)); Pill(links(scene.analytics.direct[x].count)); if scene.analytics.topHubs.contains(x) { Pill("Hub", C.amber) }; if scene.analytics.bridges.contains(where: { $0.node == x }) { Pill("Bridge", C.cyan) } }
            Text(n.excerpt).font(.ui(11.5)).foregroundStyle(C.sub).lineLimit(4); Spacer(minLength: 0)
            HStack { Btn("Open note", .main) { nav.open(note: s.id, e) }; Btn("Ask", .purple) { nav.askSeed = "What do my notes say about \(n.title)?"; nav.tab = .assistant } } } }
        else { VStack(alignment: .leading, spacing: 8) { Text(s.label).font(.ui(14, .semibold)).foregroundStyle(C.text); if s.kind == .tag { Btn("Show in Brain") { nav.tag = String(s.id.dropFirst()); nav.tab = .brain } } else { Btn("Write this note", .purple) { e.attempt { nav.open(note: try e.newNote(s.label), e) } } } } } }
        else { Empty("Click a note in the graph") } } }
    var connectedPanel: some View { let d = scene.data, s = ConnectedState(d, scene.analytics, selected: scene.selected, similar: similar), color = scene.palette.colors(d, scene.analytics, scene.mode)
        return Panel("Connected", "\(s.direct.count)", pad: false) {
            if s.selected == nil || (s.direct.isEmpty && s.hints.isEmpty) { Empty(s.message ?? "", s.selected == nil ? "" : "Nothing similar was found either.") } else { Scroll {
                if let m = s.message { Text(m).font(.ui(12.5, .medium)).foregroundStyle(C.sub).padding(.horizontal, 7).padding(.vertical, 6) }
                ForEach(s.direct, id: \.self) { i in Line(title: d.nodes[i].label, trail: "\(scene.analytics.direct[i].count)", dot: Color(color[i]), lines: 1) { go(i) } }
                if !s.hints.isEmpty { Label2("Could connect").padding(.horizontal, 7).padding(.top, 6).padding(.bottom, 2)
                    ForEach(s.hints) { h in HStack(spacing: 4) { Line(title: d.nodes[h.node].label, sub: h.reason.label, dot: hintColor(h), lines: 1) { go(h.node) }; if case .rule(let id) = h.reason { Btn("Why") { scene.selected = nil; picked = id }.help("Shows the words that connect them") } }.padding(.trailing, 6) } }
            }.padding(4) } } }
    var insightsPanel: some View { let d = scene.data, a = scene.analytics
        return Panel("Insights", insight == .hubs ? "most connected" : insight == .bridges ? "join clusters or folders" : "\(a.isolated.count) without links", pad: false) { VStack(alignment: .leading, spacing: 0) {
            Seg(items: [(Insight.hubs, "Hubs"), (.bridges, "Bridges"), (.isolated, "Isolated")], pick: $insight).padding(7); Rule()
            switch insight {
            case .hubs: if a.hubs.isEmpty { Empty("No note has two links yet") } else { Scroll { ForEach(a.hubs.prefix(15), id: \.self) { i in Line(title: d.nodes[i].label, trail: links(a.links[i]), dot: Color(scene.palette.reach(GraphReach(links: a.links[i]))), selected: scene.selected == i, lines: 1) { go(i) } } }.padding(4) }
            case .bridges: if a.bridges.isEmpty { Empty("No note joins two parts yet") } else { Scroll { ForEach(a.bridges.prefix(15), id: \.node) { b in Line(title: d.nodes[b.node].label, sub: "\(b.clusters) cluster\(b.clusters == 1 ? "" : "s") \u{00B7} \(b.groups) folder\(b.groups == 1 ? "" : "s")", trail: links(a.links[b.node]), selected: scene.selected == b.node, lines: 1) { go(b.node) } } }.padding(4) }
            case .isolated: if a.isolated.isEmpty { Empty("Every note has a link") } else { Scroll { ForEach(a.isolated.prefix(300), id: \.self) { i in Line(title: d.nodes[i].label, sub: d.nodes[i].group, selected: scene.selected == i, lines: 1) { go(i) } } }.padding(4) }
            } } } }
    var clustersPanel: some View { let a = scene.analytics
        return Panel("Clusters", "\(a.clusters.count)", pad: false, trailing: { if scene.cluster != nil { Btn("Show all") { focus(nil) } } }) { if a.clusters.isEmpty { Empty("No clusters yet") } else { Scroll { ForEach(a.clusters.indices.prefix(30), id: \.self) { k in if let h = a.head(k) { Line(title: scene.data.nodes[h].label, sub: "\(a.clusters[k].count) notes", dot: scene.mode == .cluster ? Color(scene.palette.cluster(k)) : C.faint, selected: scene.cluster == k, lines: 1) { focus(scene.cluster == k ? nil : k) } } } }.padding(4) } } }

    var columns: [Col] { [
        Col("Show", min: 200, weight: 0.3) { Stack([Stack.part(180, 1.3) { groupsPanel }, Stack.part(226, 0) { showPanel }, Stack.part(170, 0) { forcesPanel }]) },
        Col("Graph", min: 420, weight: 2.2, main: true) { graphPanel },
        Col("Selected", min: 255, weight: 0.6) { Stack([Stack.part(185, 0.6) { selectedPanel }, Stack.part(180, 1.1) { connectedPanel }, Stack.part(165, 0.9) { insightsPanel }, Stack.part(140, 0.7) { clustersPanel }]) }] }
    var body: some View { Columns(columns).onAppear { load() }.onDisappear { scene.hover = nil }.onChange(of: e.index.notes.values.reduce(0) { $0 ^ $1.sha.hashValue }) { load() }.onChange(of: [tags, missing, suggested, transcripts, ties]) { load() }.onChange(of: e.openInsights.map(\.id)) { load() }
        .onChange(of: flat) { scene.setFlat(flat); if let k = scene.cluster { scene.fly(to: Set(scene.analytics.clusters[k])) } }.onChange(of: f) { scene.setForces(f) }.onChange(of: spin) { scene.spin = spin }.onChange(of: e.unlocked) { load() }
        .onChange(of: show) { filter(); if scene.selected == nil, scene.cluster == nil { scene.fly(to: show == .all ? nil : scene.visible) } }.onChange(of: scene.selected) { look() } }
    func links(_ n: Int) -> String { n == 1 ? "1 link" : "\(n) links" }
    func hintColor(_ h: ConnectedState.Hint) -> Color { if case .rule(let id) = h.reason { return e.openInsights.first { $0.id == id }.map { relationColor($0.relation) } ?? C.purple }; return Color(scene.palette.edge(.suggested)) }
    func force(_ t: String, _ b: Binding<Float>) -> some View { VStack(alignment: .leading, spacing: 0) { Label2(t); Slider(value: b, in: 0.2...3).controlSize(.mini).accessibilityLabel(t) } }

    // MARK: Doing
    func load() {
        scene.palette = GraphBuild.palette; scene.load(GraphBuild.make(e, tags: tags, suggested: suggested, missing: missing, transcripts: transcripts, ties: ties)); filter()
        if scene.selected == nil, let n = nav.note, let i = scene.data.nodes.firstIndex(where: { $0.id == n }), nav.tab == .graph { scene.selected = i }
        if let p = ProcessInfo.processInfo.environment["NUZEVA_TIE"], picked == nil, let t = scene.data.edges.compactMap(\.tie).first(where: { p == "1" || $0.id == p }) { scene.selected = nil; picked = t.id }
        look(); if !asked, !scene.data.nodes.isEmpty, let s = ProcessInfo.processInfo.environment["NUZEVA_GRAPH"] { asked = true; open(s) }
    }
    func filter() { let d = scene.data; scene.visible = off.isEmpty && show == .all ? nil : Set(d.nodes.indices.filter { !off.contains(d.nodes[$0].group) && scene.analytics.passes($0, show, d) }) }
    /// Picks a note from a list and brings it into view, also when a filter hid it.
    func go(_ i: Int) {
        picked = nil; if let v = scene.visible, !v.contains(i) { off.remove(scene.data.nodes[i].group); if !scene.analytics.passes(i, show, scene.data) { show = .all }; filter() }
        if let k = scene.cluster, scene.analytics.clusterOf[i] != k { scene.cluster = nil }
        scene.selected = i; scene.fly(to: scene.analytics.spotlight(selected: i, cluster: nil)?.core)
    }
    func focus(_ k: Int?) { picked = nil; scene.selected = nil; scene.cluster = k; if let k { show = .all; off = []; filter(); scene.fly(to: Set(scene.analytics.clusters[k])) } else { scene.fly(to: nil) } }
    func fit() { if let k = scene.cluster { scene.fly(to: Set(scene.analytics.clusters[k])) } else { scene.fly(to: scene.visible) } }
    /// A note without links gets offers from the search as well.
    func look() { guard let i = scene.selected, scene.analytics.direct.indices.contains(i), scene.analytics.direct[i].isEmpty else { if !similar.isEmpty { similar = [] }; return }; similar = GraphBuild.similar(e, scene.data, i) }
    func find() { let s = q.trimmed.lowercased(); guard !s.isEmpty else { return }; if let i = scene.analytics.order.first(where: { scene.data.nodes[$0].label.lowercased().contains(s) }) { go(i) } else { e.say("No note is called that.") } }
    /// For pictures and checks: NUZEVA_GRAPH="view=2d;color=hubs;cluster=0;select=Title;show=isolated;list=bridges;spin=1".
    func open(_ s: String) { for p in s.split(separator: ";") { let kv = p.split(separator: "=", maxSplits: 1).map(String.init); guard kv.count == 2 else { continue }; let v = kv[1]
        switch kv[0] { case "view": flat = v == "2d"; case "color": scene.mode = GraphColorMode(rawValue: v) ?? .group; case "cluster": if let k = Int(v), scene.analytics.clusters.indices.contains(k) { focus(k) }; case "select": if let i = scene.data.nodes.firstIndex(where: { $0.label == v }) { go(i) }; case "show": show = GraphFilter(rawValue: v) ?? .all; case "list": insight = Insight(rawValue: v) ?? .hubs; case "spin": spin = v == "1"; default: break } } }
}
