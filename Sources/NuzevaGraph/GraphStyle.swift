import Foundation
import simd

/// How every dot and line looks right now. Made again when something is picked, hovered, filtered or recolored, and not while drawing.
public struct GraphStyle: Sendable {
    /// Laid out as the shader reads them.
    public struct Node: Sendable, Equatable { public var color: SIMD4<Float>, size: Float, glow: Float, ring: Float, pad: Float = 0 }
    /// dash: 0 a full line, 1 dashes, 2 dots.
    public struct Edge: Sendable, Equatable { public var a: UInt32, b: UInt32, light: Float, color: UInt32, width: Float, dash: Float }
    public let nodes: [Node], edges: [Edge]
    /// Which names to draw, most important first.
    public let labels: [Int]

    public init(_ g: GraphData, _ a: GraphAnalytics, palette p: GraphPalette, mode: GraphColorMode = .group, selected: Int? = nil, cluster: Int? = nil, hover: Int? = nil, visible: Set<Int>? = nil) {
        let light = a.spotlight(selected: selected, cluster: cluster), color = p.colors(g, a, mode), seen = { (i: Int) in visible?.contains(i) ?? true }
        nodes = g.nodes.indices.map { i in
            let core = light?.core.contains(i) ?? true, near = light?.near.contains(i) ?? false, on = seen(i)
            let glow: Float = i == selected ? 1 : i == hover ? 0.8 : !core ? 0 : a.topHubs.contains(i) ? 0.7 : light != nil ? 0.3 : 0.08
            return Node(color: SIMD4(GraphPalette.rgb(color[i]), !on ? 0 : core || i == hover ? 1 : near ? 0.55 : 0.13), size: min(26, 5.6 + 3.2 * a.weight[i].squareRoot()), glow: glow, ring: on && (i == selected || i == hover) ? 1 : 0)
        }
        // A sparse graph can take strong lines. A dense one turns into a mat, so its lines are thinner.
        let rest = max(0.24, min(0.82, 0.88 - Float(g.edges.count) / 3500))
        edges = g.edges.map { e in
            let kind = g.kind(e), touch = selected == e.a || selected == e.b, over = hover == e.a || hover == e.b
            var l = kind == .rule ? max(rest, 0.8) : kind == .suggested ? rest * 0.9 : rest, w: Float = kind == .rule ? 1.9 : kind == .suggested ? 1.8 : 1.6
            if let s = light {
                let inside = s.core.contains(e.a) && s.core.contains(e.b), edge = (s.core.contains(e.a) || s.near.contains(e.a)) && (s.core.contains(e.b) || s.near.contains(e.b))
                if touch || (selected == nil && inside) { l = 0.95; w += selected == nil ? 0.2 : 0.8 } else { l = inside ? 0.42 : edge ? 0.3 : 0.05 }
            }
            if over { l = 1; w += 0.6 }
            if !seen(e.a) || !seen(e.b) { l = 0 }
            return Edge(a: UInt32(e.a), b: UInt32(e.b), light: l, color: e.tie?.color ?? p.edge(kind), width: w, dash: kind == .rule ? 1 : kind == .suggested ? 2 : 0)
        }
        let first = [hover, selected].compactMap { $0 }, order = light.map { s in a.order.filter(s.core.contains) } ?? a.order
        labels = first + order.filter { !first.contains($0) && seen($0) }
    }
}
