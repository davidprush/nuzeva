import SwiftUI
import NuzevaCore
import NuzevaGraph

/// The picture itself: dots and lines on Metal, names on top, and the mouse.
struct GraphPane: View {
    @ObservedObject var scene: GraphScene
    let labels: Bool
    var tie: (String?) -> Void = { _ in }
    let pick: (String?) -> Void
    var body: some View { GeometryReader { g in ZStack {
        GraphMetal(scene: scene)
        if labels { GraphNames(scene: scene, clock: scene.clock).allowsHitTesting(false) }
        MoveCatcher { x, y in if scene.camera.flat || NSEvent.modifierFlags.contains(.shift) { scene.camera.pan += SIMD2(Float(x / g.size.width * 2), Float(-y / g.size.height * 2)) } else { scene.camera.yaw += Float(x) * 0.008; scene.camera.pitch = max(-1.5, min(1.5, scene.camera.pitch + Float(y) * 0.008)) } }
            zoom: { scene.camera.zoom = max(0.3, min(14, scene.camera.zoom * Float($0))) }
            tap: { q in let h = scene.hit(q, g.size); if h == nil, let t = scene.tie(q, g.size) { scene.selected = nil; tie(t.id) } else { tie(nil); scene.selected = h; pick(h.map { scene.data.nodes[$0].id }) } }
    }.onContinuousHover { p in if case .active(let q) = p { scene.hover = scene.hit(q, g.size) } else { scene.hover = nil } }
        .accessibilityElement().accessibilityLabel("Brain graph, \(scene.data.nodes.count) notes, \(scene.data.edges.count) links. Drag to turn, scroll to zoom.") }.clipped() }
}
/// Names of the notes that matter most right now. Drawn for each frame, from an order worked out before.
private struct GraphNames: View {
    let scene: GraphScene
    @ObservedObject var clock: GraphClock
    var body: some View { Canvas { c, s in
        _ = clock.frame; guard let l = scene.layout, l.count == scene.data.nodes.count else { return }
        let m = scene.camera.matrix(s), d = scene.data, focus = scene.selected != nil || scene.cluster != nil, room = focus ? 44 : Int(26 * max(1, min(6, scene.camera.zoom))); var used: [CGRect] = [], drawn = 0
        c.addFilter(.shadow(color: Color(scene.palette.canvas), radius: 1.5))
        for i in scene.labels.prefix(room * 4) { if drawn >= room { break }
            let q = scene.camera.project(l.position(i), s, matrix: m), p = q.point; guard p.x > -40, p.y > -20, p.x < s.width + 40, p.y < s.height + 20 else { continue }
            let strong = i == scene.selected || i == scene.hover, far = scene.camera.flat || strong ? 0 : Double(min(1, max(0, (q.depth - 0.98) / 0.36)))
            let t = c.resolve(Text(d.nodes[i].label.clipped(strong ? 48 : 26)).font(.mono(strong ? 11 : 9.5, strong ? .bold : scene.analytics.topHubs.contains(i) ? .semibold : .regular)).foregroundStyle((strong || scene.analytics.topHubs.contains(i) ? C.text : C.sub).opacity(1 - 0.3 * far)))
            let z = t.measure(in: s), r = CGRect(x: p.x - z.width / 2, y: p.y + 6 + CGFloat(min(12, 2 + 2 * scene.analytics.weight[i].squareRoot())), width: z.width, height: z.height)
            if used.contains(where: { $0.insetBy(dx: -3, dy: -1).intersects(r) }) { continue }; used.append(r); drawn += 1; c.draw(t, at: CGPoint(x: r.midX, y: r.midY)) }
    } }
}
