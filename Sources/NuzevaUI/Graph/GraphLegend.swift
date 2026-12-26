import SwiftUI
import NuzevaCore
import NuzevaConnect
import NuzevaGraph

/// One short row for what the dots mean and one for the lines. Shows only what is in the picture.
struct GraphLegend: View {
    let data: GraphData, analytics: GraphAnalytics, palette: GraphPalette, mode: GraphColorMode
    struct Dots: Identifiable { let id: String, color: UInt32 }
    var dots: [Dots] {
        switch mode {
        case .group:
            let t = palette.groups(Set(data.nodes.map(\.group))), kinds = Set(data.nodes.map(\.kind))
            var l = Array(t.keys.filter { $0 != "#tag" && $0 != "missing" }.sorted().prefix(8)).map { Dots(id: $0.isEmpty ? "Vault root" : $0, color: t[$0]!) }
            for (k, n, g) in [(GraphNode.Kind.transcript, "Transcripts", "transcript"), (.tag, "Tags", "#tag"), (.missing, "Missing pages", "missing")] where kinds.contains(k) { l.append(Dots(id: n, color: palette.group(g))) }
            return l
        case .cluster: return analytics.clusters.indices.prefix(6).compactMap { k in analytics.head(k).map { Dots(id: data.nodes[$0].label.clipped(20), color: palette.cluster(k)) } } + [Dots(id: "In no cluster", color: palette.cluster(nil))]
        case .hubs: return GraphReach.allCases.map { Dots(id: $0.label, color: palette.reach($0)) }
        case .recency: return GraphAge.allCases.map { Dots(id: $0.label, color: palette.age($0)) }
        }
    }
    struct Stroke: Identifiable { let id: String, color: Color, dash: [CGFloat] }
    var strokes: [Stroke] {
        let kinds = Set(data.edges.map(data.kind)), ties = Set(data.edges.compactMap { $0.tie?.color })
        let plain = [GraphEdgeKind.direct, .transcript, .suggested].filter(kinds.contains).map { Stroke(id: $0.label, color: Color(palette.edge($0)), dash: $0 == .suggested ? [2.5, 2.5] : []) }
        return plain + [("Rule: supports", Relation.supports), ("Rule: contradicts", .contradicts), ("Rule: causes or follows", .causes), ("Rule: same subject", .pattern)].filter { ties.contains(GraphBuild.relationHex($0.1)) }.map { Stroke(id: $0.0, color: relationColor($0.1), dash: [5, 3.5]) }
    }
    var body: some View { VStack(alignment: .leading, spacing: 5) {
        Flow(gap: 10) { ForEach(dots) { d in HStack(spacing: 5) { Circle().fill(Color(d.color)).frame(width: 8, height: 8); Small(d.id, C.sub).lineLimit(1) }.fixedSize() } }
        if !data.edges.isEmpty { Flow(gap: 10) { ForEach(strokes) { s in HStack(spacing: 5) { GraphStroke().stroke(s.color, style: StrokeStyle(lineWidth: 2, dash: s.dash)).frame(width: 22, height: 2); Small(s.id, C.sub).lineLimit(1) }.fixedSize() } } }
    }.padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine).accessibilityLabel("Legend") }
}
private struct GraphStroke: Shape { func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } } }
