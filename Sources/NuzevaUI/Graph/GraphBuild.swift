import SwiftUI
import NuzevaCore
import NuzevaBrain
import NuzevaConnect
import NuzevaGraph

/// Turns the Brain into a graph, and gives folders their color everywhere in the app.
enum GraphBuild {
    static var palette: GraphPalette { GraphPalette(GraphLook(rawValue: Theme.resolved) ?? .slate) }
    static func swift(_ g: String) -> Color { Color(palette.group(g)) }
    static func relationHex(_ r: Relation) -> UInt32 { switch r { case .contradicts: return Theme.p.red; case .supports: return Theme.p.green; case .causes, .follows: return Theme.p.amber; default: return Theme.p.purple } }
    @MainActor static func make(_ e: Engine, tags: Bool, suggested: Bool, missing: Bool = false, transcripts: Bool = true, ties: Bool = false) -> GraphData {
        let notes = e.visibleNotes.filter { (transcripts || !$0.isTranscript) && $0.folder != "Templates" }.sorted { $0.path < $1.path }
        var nodes = notes.map { GraphNode(id: $0.path, label: $0.title, group: $0.folder, kind: $0.isTranscript ? .transcript : .note, updated: $0.updated) }, at = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1.id, $0) }), edges: [GraphEdge] = [], seen: Set<Int> = []
        func key(_ a: Int, _ b: Int) -> Int { min(a, b) * 1_000_003 + max(a, b) }
        func link(_ a: Int, _ b: Int, _ s: Bool = false) { guard a != b, seen.insert(key(a, b)).inserted else { return }; edges.append(GraphEdge(a, b, suggested: s)) }
        func node(_ id: String, _ label: String, _ group: String, _ kind: GraphNode.Kind) -> Int { if let i = at[id] { return i }; at[id] = nodes.count; nodes.append(GraphNode(id: id, label: label, group: group, kind: kind)); return nodes.count - 1 }
        // In a fixed order, so the same vault gives the same graph and the picture does not move when nothing changed.
        for n in notes { for q in e.index.outgoing[n.path] ?? [] { if let b = at[q] { link(at[n.path]!, b) } } }
        if tags { for n in notes { for t in n.tags { link(at[n.path]!, node("#" + t, "#" + t, "#tag", .tag)) } } }
        if missing { for p in e.index.missing.keys.sorted() { if let a = at[p] { for m in e.index.missing[p]! { link(a, node("?" + m, m, "missing", .missing)) } } } }
        if suggested, let s = e.search { for (a, b, _) in s.graphPairs(e.index) { if let x = at[a], let y = at[b] { link(x, y, true) } } }
        // Connections found by rules come last and are drawn dashed. A pair you linked yourself stays a plain link.
        if ties { for i in e.openInsights { for (k, x) in i.items.enumerated() { for y in i.items.dropFirst(k + 1) {
            guard let a = at[x.id], let b = at[y.id], a != b else { continue }; let k = key(a, b)
            if let old = edges.firstIndex(where: { $0.suggested && $0.tie == nil && key($0.a, $0.b) == k }) { edges.remove(at: old); seen.remove(k) }
            if seen.insert(k).inserted { edges.append(GraphEdge(a, b, tie: .init(id: i.id, color: relationHex(i.relation)))) }
        } } } }
        return GraphData(nodes: nodes, edges: edges)
    }
    /// Notes that read like this one, for a note without links. Uses the meaning index when there is one, otherwise the word search. No model runs.
    @MainActor static func similar(_ e: Engine, _ g: GraphData, _ i: Int, limit: Int = 6) -> [ConnectedState.Hint] {
        guard let n = e.note(g.nodes[i].id), let s = e.search else { return [] }
        let at = Dictionary(uniqueKeysWithValues: g.nodes.enumerated().map { ($1.id, $0) }), skip = Set([n.path] + e.index.neighbours(n.path))
        func hints(_ l: [String], _ r: ConnectedState.Reason) -> [ConnectedState.Hint] { Array(l.filter { !skip.contains($0) && e.note($0) != nil }.compactMap { at[$0] }.prefix(limit)).map { .init(node: $0, reason: r) } }
        if let v = s.graphVector(n.path) { let l = hints(s.graphNearest(v, limit: limit * 3, minimum: 0.45, skip: skip).map(\.path), .meaning); if !l.isEmpty { return l } }
        return hints(s.words(n.title, limit: limit * 3).map(\.path), .words)
    }
}
