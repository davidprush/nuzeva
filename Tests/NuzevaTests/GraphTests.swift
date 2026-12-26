import XCTest
import NuzevaCore
import NuzevaBrain
@testable import NuzevaGraph
@testable import NuzevaUI

/// Two clusters of five joined by one note, a pair, a transcript, and a note with no links that a rule and a suggestion point at.
///   0-4 cluster A in "10 Projects", 5-9 cluster B in "20 Areas", 10 the bridge, 11-12 a pair, 13 a transcript, 14 alone.
private func sample(_ now: Date = Date()) -> GraphData {
    func day(_ d: Double) -> Date { now.addingTimeInterval(-d * 86400) }
    var n = (0..<5).map { GraphNode(id: "a\($0)", label: "A\($0)", group: "10 Projects", updated: day(2)) } + (0..<5).map { GraphNode(id: "b\($0)", label: "B\($0)", group: "20 Areas", updated: day(60)) }
    n += [GraphNode(id: "bridge", label: "Bridge", group: "30 Resources", updated: day(20)), GraphNode(id: "p", label: "P", group: "Daily", updated: day(200)), GraphNode(id: "q", label: "Q", group: "Daily", updated: day(900)), GraphNode(id: "t", label: "Talk", group: "30 Resources", kind: .transcript, updated: day(1)), GraphNode(id: "alone", label: "Alone", group: "00 Inbox", updated: day(1))]
    var e: [GraphEdge] = []; for b in [0, 5] { for i in 0..<5 { for j in i + 1..<5 { e.append(GraphEdge(b + i, b + j)) } } }
    e += [GraphEdge(10, 0), GraphEdge(10, 5), GraphEdge(11, 12), GraphEdge(13, 1), GraphEdge(14, 2, suggested: true), GraphEdge(14, 6, tie: .init(id: "rule-1", color: 0xbf5af2))]
    return GraphData(nodes: n, edges: e)
}
/// Notes in groups of 25 with a hub each, some links between the groups, suggestions, rule connections and notes on their own.
func bigGraph(_ n: Int) -> GraphData {
    let folders = ["00 Inbox", "10 Projects", "20 Areas", "30 Resources", "40 Archives", "Daily", "Recipes"], now = Date(); var e: [GraphEdge] = []
    for i in 0..<n where i % 9 != 8 { let hub = i / 25 * 25; if i != hub { e.append(GraphEdge(i, hub)); if i % 3 == 0, i - 1 > hub { e.append(GraphEdge(i, i - 1)) } }; if i % 50 == 7, i + 40 < n { e.append(GraphEdge(i, i + 40)) } }
    for i in stride(from: 8, to: n - 30, by: 45) { e.append(GraphEdge(i, i + 21, suggested: true)) }
    for i in stride(from: 17, to: n - 60, by: 90) { e.append(GraphEdge(i, i + 52, tie: .init(id: "r\(i)", color: 0xbf5af2))) }
    return GraphData(nodes: (0..<n).map { GraphNode(id: "n\($0)", label: "Note \($0)", group: folders[$0 / 25 % folders.count], updated: now.addingTimeInterval(-Double($0) * 86400)) }, edges: e)
}

final class GraphTests: XCTestCase {
    func testHubsAndSize() {
        let g = sample(), a = GraphAnalytics(g); XCTAssertEqual(a.links[0], 5); XCTAssertEqual(a.links[14], 0, "a suggestion is not a link"); XCTAssertEqual(a.links[13], 1)
        XCTAssertEqual(Set(a.hubs.prefix(3)), [0, 1, 5]); XCTAssertEqual(a.hubs.map { a.links[$0] }, a.hubs.map { a.links[$0] }.sorted(by: >)); XCTAssertFalse(a.hubs.contains(11)); XCTAssertTrue(a.topHubs.isSubset(of: Set(a.hubs)))
        // A tag used everywhere is not a note, so it is no hub, and it does not end a note's isolation.
        let t = GraphData(nodes: (0..<6).map { GraphNode(id: "\($0)", label: "", group: "x") } + [GraphNode(id: "#t", label: "#t", group: "#tag", kind: .tag)], edges: (0..<6).map { GraphEdge($0, 6) } + [GraphEdge(0, 1), GraphEdge(0, 2)]), b = GraphAnalytics(t); XCTAssertEqual(b.hubs, [0]); XCTAssertEqual(b.isolated, [3, 4, 5])
        let s = GraphStyle(g, a, palette: GraphPalette(.dark)); XCTAssertGreaterThan(s.nodes[0].size, s.nodes[13].size); XCTAssertGreaterThan(s.nodes[13].size, 5); XCTAssertGreaterThan(s.nodes[0].glow, s.nodes[11].glow, "hubs have a halo")
    }
    func testBridges() throws {
        let a = GraphAnalytics(sample()), b = try XCTUnwrap(a.bridges.first { $0.node == 10 }); XCTAssertEqual(b.clusters, 2); XCTAssertEqual(b.groups, 3); XCTAssertGreaterThan(b.score, 0)
        XCTAssertEqual(a.bridges.first?.node, 10, "the note between the clusters comes first"); for i in [2, 3, 4, 11, 12, 13, 14] { XCTAssertFalse(a.bridges.contains { $0.node == i }, "\(i)") }
        // Folders count too, when there is no cluster.
        let f = GraphAnalytics(GraphData(nodes: ["x", "y"].map { GraphNode(id: $0, label: $0, group: $0) } + [GraphNode(id: "m", label: "m", group: "x")], edges: [GraphEdge(2, 0), GraphEdge(2, 1)])); XCTAssertEqual(f.bridges.first { $0.node == 2 }?.groups, 2)
    }
    func testIsolatedAndFilter() {
        let g = sample(), a = GraphAnalytics(g); XCTAssertEqual(a.isolated, [14])
        XCTAssertEqual(g.nodes.indices.filter { a.passes($0, .isolated, g) }, [14]); XCTAssertEqual(g.nodes.indices.filter { a.passes($0, .linked, g) }, Array(0..<14)); XCTAssertTrue(g.nodes.indices.allSatisfy { a.passes($0, .all, g) })
        let s = GraphStyle(g, a, palette: GraphPalette(.dark), visible: [14]); XCTAssertEqual(s.nodes[0].color.w, 0); XCTAssertEqual(s.nodes[14].color.w, 1); XCTAssertEqual(s.labels, [14]); XCTAssertTrue(s.edges.allSatisfy { $0.light == 0 })
    }
    func testEdgeKinds() {
        let g = sample(), a = GraphAnalytics(g); XCTAssertEqual(g.edges.suffix(4).map(g.kind), [.direct, .transcript, .suggested, .rule])
        for look in GraphLook.allCases { let p = GraphPalette(look), s = GraphStyle(g, a, palette: p), e = s.edges.suffix(4).map { $0 }
            XCTAssertEqual(e.map(\.dash), [0, 0, 2, 1]); XCTAssertEqual(e.last?.color, 0xbf5af2, "a rule keeps the color of its relation"); XCTAssertEqual(Set(e.map(\.color)).count, 4); XCTAssertTrue(s.edges.allSatisfy { $0.light > 0.6 })
            for (i, x) in GraphEdgeKind.allCases.enumerated() { XCTAssertGreaterThanOrEqual(GraphPalette.contrast(p.edge(x), p.canvas), 3, "\(look) \(x)"); for y in GraphEdgeKind.allCases.dropFirst(i + 1) { XCTAssertGreaterThan(GraphPalette.distance(p.edge(x), p.edge(y)), 0.08, "\(look) \(x) \(y)") } }
        }
    }
    func testColorsAreClearInEveryLook() {
        let names = ["00 Inbox", "10 Projects", "20 Areas", "30 Resources", "40 Archives", "Daily", "#tag", "transcript"]
        for look in GraphLook.allCases { let p = GraphPalette(look)
            let sets: [(String, [UInt32], Double)] = [("group", names.map(p.group), 0.08), ("cluster", (0..<12).map { p.cluster($0) }, 0.05), ("reach", GraphReach.allCases.map(p.reach), 0.1), ("age", GraphAge.allCases.map { p.age($0) }, 0.1)]
            for (n, l, apart) in sets { for (i, c) in l.enumerated() { XCTAssertGreaterThanOrEqual(GraphPalette.contrast(c, p.canvas), 3, "\(look) \(n) \(i)"); for (j, d) in l.enumerated() where j > i { XCTAssertGreaterThan(GraphPalette.distance(c, d), apart, "\(look) \(n) \(i) and \(j)") } } }
            XCTAssertGreaterThanOrEqual(GraphPalette.contrast(p.neutral, p.canvas), 3)
            let own = p.groups(["Alpha", "Beta", "Gamma", "Delta", "Recipes", "Travel", "10 Projects"]); XCTAssertEqual(Set(own.values).count, 7, "folders with other names get their own colors"); XCTAssertEqual(own["10 Projects"], p.group("10 Projects"))
        }
    }
    func testColorModes() {
        let g = sample(), a = GraphAnalytics(g)
        for look in [GraphLook.dark, .light] { let p = GraphPalette(look), c = { p.colors(g, a, $0) }
            let group = c(.group); XCTAssertEqual(group[0], p.group("10 Projects")); XCTAssertEqual(group[5], p.group("20 Areas")); XCTAssertEqual(group[13], p.group("transcript"))
            let cl = c(.cluster); XCTAssertEqual(cl[1], p.cluster(a.clusterOf[1])); XCTAssertEqual(cl[1], cl[3]); XCTAssertNotEqual(cl[1], cl[6]); XCTAssertEqual(cl[14], p.neutral)
            let hubs = c(.hubs); XCTAssertEqual(hubs[14], p.reach(.none)); XCTAssertEqual(hubs[11], p.reach(.one)); XCTAssertEqual(hubs[10], p.reach(.few)); XCTAssertEqual(hubs[0], p.reach(.many))
            let age = c(.recency); XCTAssertEqual([age[0], age[10], age[5], age[11], age[12]], GraphAge.allCases.map { p.age($0) })
        }
        XCTAssertEqual([0, 1, 2, 3, 4, 7, 8, 90].map { GraphReach(links: $0) }, [.none, .one, .few, .few, .many, .many, .hub, .hub]); XCTAssertNotEqual(GraphPalette(.dark).group("20 Areas"), GraphPalette(.light).group("20 Areas"))
    }
    func testSpotlight() throws {
        let g = sample(), a = GraphAnalytics(g); XCTAssertNil(a.spotlight(selected: nil, cluster: nil))
        XCTAssertEqual(a.spotlight(selected: 10, cluster: nil), .init(core: [10, 0, 5], near: [])); XCTAssertEqual(a.spotlight(selected: 14, cluster: nil)?.core, [14, 2, 6], "suggestions and rules are part of the neighbourhood")
        let k = try XCTUnwrap(a.clusterOf[1]), s = try XCTUnwrap(a.spotlight(selected: nil, cluster: k)); XCTAssertEqual(s.core, Set(a.clusters[k])); XCTAssertTrue(s.core.isSuperset(of: [0, 1, 2, 3, 4])); XCTAssertTrue(s.near.isDisjoint(with: s.core)); XCTAssertTrue(s.near.contains(14)); XCTAssertFalse(s.core.contains(6))
        let v = GraphStyle(g, a, palette: GraphPalette(.dark), cluster: k); XCTAssertEqual(v.nodes[1].color.w, 1); XCTAssertLessThan(v.nodes[8].color.w, 0.2); XCTAssertEqual(Set(v.labels), s.core)
        for (e, x) in zip(g.edges, v.edges) { if s.core.contains(e.a), s.core.contains(e.b) { XCTAssertGreaterThan(x.light, 0.9) } else if !s.core.contains(e.a), !s.core.contains(e.b), !s.near.contains(e.a) { XCTAssertLessThan(x.light, 0.1) } }
        let w = GraphStyle(g, a, palette: GraphPalette(.dark), selected: 10, hover: 3); XCTAssertEqual(w.nodes[10].glow, 1); XCTAssertEqual(w.nodes[10].ring, 1); XCTAssertEqual(w.nodes[3].ring, 1); XCTAssertEqual(w.nodes[3].color.w, 1); XCTAssertLessThan(w.nodes[8].color.w, 0.2); XCTAssertEqual(w.labels.prefix(2), [3, 10]); XCTAssertNil(a.spotlight(selected: nil, cluster: 99))
    }
    func testConnectedPanel() {
        let g = sample(), a = GraphAnalytics(g); let none = ConnectedState(g, a, selected: nil); XCTAssertEqual(none.message, "Nothing selected"); XCTAssertTrue(none.hints.isEmpty)
        let alone = ConnectedState(g, a, selected: 14, similar: [.init(node: 6, reason: .words), .init(node: 11, reason: .words), .init(node: 14, reason: .words)]); XCTAssertEqual(alone.message, "No direct links"); XCTAssertTrue(alone.direct.isEmpty)
        XCTAssertEqual(alone.hints, [.init(node: 6, reason: .rule("rule-1")), .init(node: 2, reason: .suggested), .init(node: 11, reason: .words)], "rules first, each note once, never itself")
        let linked = ConnectedState(g, a, selected: 2); XCTAssertNil(linked.message); XCTAssertEqual(Set(linked.direct), [0, 1, 3, 4]); XCTAssertEqual(linked.hints.map(\.node), [14])
        XCTAssertEqual(ConnectedState(GraphData(nodes: g.nodes, edges: []), GraphAnalytics(GraphData(nodes: g.nodes, edges: [])), selected: 3).message, "No direct links"); XCTAssertEqual(ConnectedState(g, a, selected: 99).message, "Nothing selected")
    }
    func testAnalyticsOf750Notes() {
        let g = bigGraph(750), t = Date(), a = GraphAnalytics(g), one = Date().timeIntervalSince(t) * 1000, u = Date(); let p = GraphPalette(.dark)
        for (k, m) in GraphColorMode.allCases.enumerated() { _ = GraphStyle(g, a, palette: p, mode: m, selected: k * 100, hover: 5) }
        let style = Date().timeIntervalSince(u) * 1000 / 4; print("GRAPH 750 notes, \(g.edges.count) lines: analytics \(one) ms, one restyle \(style) ms"); XCTAssertLessThan(one, 250); XCTAssertLessThan(style, 60); XCTAssertGreaterThan(a.clusters.count, 10); XCTAssertFalse(a.bridges.isEmpty); XCTAssertFalse(a.isolated.isEmpty)
    }
    /// A dot is whole wherever it lands: the same left and right, top and bottom, with a ring that is hollow.
    @MainActor func testDotsAreRound() throws {
        let s = GraphScene(); s.load(GraphData(nodes: [GraphNode(id: "a", label: "", group: "10 Projects")], edges: [])); let w = 2600; s.selected = 0; s.camera.center = try XCTUnwrap(s.layout).position(0)
        for shift in [SIMD2<Float>(0, 0), [0.31, -0.23], [-0.52, 0.4]] { s.camera.pan = shift; let p = try XCTUnwrap(s.image(width: w, height: w, density: 4)), x = Int((1 + shift.x) * Float(w / 2)), y = Int((1 - shift.y) * Float(w / 2))
            func v(_ dx: Int, _ dy: Int) -> Int { let k = ((y + dy) * w + x + dx) * 4; return Int(p[k]) + Int(p[k + 1]) + Int(p[k + 2]) }
            let ring = (0..<70).max { v($0, 0) < v($1, 0) }!; XCTAssertGreaterThan(ring, 12); XCTAssertGreaterThan(v(ring, 0), 600); for (dx, dy) in [(-ring, 0), (0, ring), (0, -ring)] { XCTAssertGreaterThan((-2...2).map { v(dx + (dx == 0 ? 0 : $0), dy + (dy == 0 ? 0 : $0)) }.max()!, 500, "\(shift) \(dx) \(dy)") }
            XCTAssertLessThan(v(ring * 5 / 6, 0), 500, "there is a gap between the dot and its ring") }
    }
    @MainActor func testSceneDrawsAndFlies() throws {
        let s = GraphScene(); s.load(bigGraph(750)); let w = 1000, h = 700
        func shown(_ p: [UInt8]) -> Int { let c = GraphPalette.rgb(s.palette.canvas) * 255; var n = 0; for i in stride(from: 0, to: p.count, by: 4) where abs(Float(p[i + 2]) - c.x) + abs(Float(p[i + 1]) - c.y) + abs(Float(p[i]) - c.z) > 90 { n += 1 }; return n }
        for look in GraphLook.allCases { s.palette = GraphPalette(look); XCTAssertGreaterThan(shown(try XCTUnwrap(s.image(width: w, height: h))), 12_000, "\(look)") }
        s.palette = GraphPalette(.dark); func bright() throws -> Int { let p = try XCTUnwrap(s.image(width: w, height: h)); return stride(from: 0, to: p.count, by: 4).filter { Int(p[$0]) + Int(p[$0 + 1]) + Int(p[$0 + 2]) > 330 }.count }; let all = try bright()
        s.cluster = 0; XCTAssertLessThan(try bright(), all / 3, "the rest is dimmed")
        let c = Set(s.analytics.clusters[0]); s.fly(to: c); for _ in 0..<900 { s.advance() }; XCTAssertGreaterThan(s.camera.zoom, 1.2); let size = CGSize(width: w, height: h)
        for i in c { let q = s.camera.project(try XCTUnwrap(s.layout).position(i), size).point; XCTAssertTrue(CGRect(origin: .zero, size: size).contains(q), "\(i) is in view") }
        s.cluster = nil; s.fly(to: nil); for _ in 0..<900 { s.advance() }; XCTAssertEqual(s.camera.zoom, 1, accuracy: 0.02); XCTAssertEqual(s.camera.center.x, 0, accuracy: 0.2)
        // The names a load keeps, and the cost of one frame with everything moving.
        s.selected = 3; let id = s.data.nodes[3].id; s.load(GraphData(nodes: Array(s.data.nodes.dropFirst()), edges: [GraphEdge(1, 2)])); XCTAssertEqual(s.selected.map { s.data.nodes[$0].id }, id); s.load(bigGraph(750))
        s.layout?.heat(1); let t = Date(); for _ in 0..<120 { s.advance(); _ = s.image(width: w, height: h) }; let ms = Date().timeIntervalSince(t) * 1000 / 120; print("GRAPH 750 notes: \(ms) ms a frame, layout, draw and read back"); XCTAssertLessThan(ms, 16.6)
    }
}
@MainActor final class GraphPageTests: XCTestCase {
        /// Suggestions come back after a restart from what an earlier run saved, and search does not change because of it.
    func testSuggestionsSurviveARestart() throws {
        let d = tempDir(), v = tempDir("vault"); for n in ["One", "Two", "Three"] { put("---\ntitle: \(n)\n---\nText of \(n).\n", v.appendingPathComponent("30 Resources/\(n).md")) }
        let k = Vault(root: v, support: tempDir(), device: "T"), x = BrainIndex(vault: k, files: try k.scan()), l = x.visible(unlocked: false).sorted { $0.title < $1.title }, f = d.appendingPathComponent("search.sqlite")
        let a = try SearchIndex(f); try a.update(x); try a.store([(l[0], [1, 0]), (l[1], [0, 1]), (l[2], [0.1, 0.99])], model: "m"); XCTAssertEqual(a.graphPairs(x).count, 1)
        let b = try SearchIndex(f); try b.update(x); XCTAssertTrue(b.graphPairs(x).isEmpty); b.prepareGraph(x, model: "m"); let p = b.graphPairs(x); XCTAssertEqual(p.count, 1); XCTAssertEqual(Set([p[0].0, p[0].1]), [l[1].path, l[2].path])
        XCTAssertEqual(b.vectorCount, 0); XCTAssertNil(b.vector(l[0].path)); XCTAssertNotNil(b.graphVector(l[0].path)); XCTAssertEqual(b.graphNearest([0, 1], limit: 5, minimum: 0.5, skip: []).count, 2); XCTAssertTrue(b.suggestedPairs(x).isEmpty)
    }
    /// The case from the page: a note without links offers what reads like it, and never says that nothing is selected.
    func testIsolatedNoteOffersSimilarNotes() async throws {
        let v = tempDir("vault"); for (p, s) in [("Coast quake one", "A small quake off the coast of Shoreham."), ("Coast quake two", "A second quake near the same coast."), ("Bread", "Flour, water and salt."), ("Oven", "Heat for [[Bread]].")] { put("---\ntitle: \(p)\n---\n\(s)\n", v.appendingPathComponent("30 Resources/\(p).md")) }
        let h = tempDir(), p = AppPaths(home: h.appendingPathComponent("home")), e = Engine(paths: p, headless: true, name: "T", http: StubHTTP()); defer { e.stop() }
        try await e.use(try DataStore.create(paths: p, dataFolder: h.appendingPathComponent("Nuzeva"), adoptVault: v, device: "T", starter: false), port: 0, browse: false, loops: false)
        for _ in 0..<200 { if e.index.notes.count == 4, !e.indexing, e.search?.count() == 4 { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        let g = GraphBuild.make(e, tags: false, suggested: true, ties: true), i = try XCTUnwrap(g.nodes.firstIndex { $0.label == "Coast quake one" }); XCTAssertNotNil(g.nodes[i].updated); XCTAssertEqual(GraphBuild.make(e, tags: false, suggested: true, ties: true), g, "the same vault gives the same graph")
        let s = ConnectedState(g, GraphAnalytics(g), selected: i, similar: GraphBuild.similar(e, g, i)); XCTAssertEqual(s.message, "No direct links"); XCTAssertEqual(s.hints.first.map { g.nodes[$0.node].label }, "Coast quake two"); XCTAssertEqual(s.hints.first?.reason, .words); XCTAssertFalse(s.hints.contains { g.nodes[$0.node].label == "Bread" })
    }
}
