import SwiftUI
import MetalKit
import NuzevaCore

/// Ticks once for each drawn frame. Kept apart from the scene, so that only the names are laid out again for a frame and not the whole page.
@MainActor public final class GraphClock: ObservableObject { @Published public fileprivate(set) var frame = 0 }

/// Owns the layout, the camera and the frame loop. The loop stops when the picture is still.
@MainActor public final class GraphScene: NSObject, ObservableObject, MTKViewDelegate {
    struct U { var m: simd_float4x4, canvas: SIMD4<Float>, view: SIMD2<Float>, scale: Float, depth: Float }
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float4x4 m; float4 canvas; float2 view; float scale; float depth; };
    struct N { float4 color; float size; float glow; float ring; float pad; };
    struct E { uint a; uint b; float light; uint color; float width; float dash; };
    // 0 in front, 1 at the back. w is 1 at the point the camera looks at.
    static float back(float w, constant U& u) { return clamp((w - 0.94) / 0.4, 0.0, 1.0) * u.depth; }
    // Far things fade into the canvas, so they get quiet and not dirty. Near things get a little stronger.
    static float3 air(float3 c, float w, constant U& u) {
        float front = clamp((1.0 - w) / 0.3, 0.0, 1.0) * u.depth; bool day = u.canvas.r > 0.5;
        c = day ? c * (1.0 - 0.1 * front) : mix(c, float3(1), 0.06 * front); return mix(c, u.canvas.rgb, 0.52 * back(w, u)); }
    struct O { float4 pos [[position]]; float size [[point_size]]; float4 color; float glow; float ring; float px; float3 canvas; };
    vertex O node(uint i [[vertex_id]], const device float4* p [[buffer(0)]], const device N* n [[buffer(1)]], constant U& u [[buffer(2)]]) {
        O o; o.pos = u.m * float4(p[i].xyz, 1); float near = clamp(1.0 / max(o.pos.w, 0.01), 0.6, 1.8); if (u.depth == 0) near = 1;
        o.size = clamp(n[i].size * u.scale * near, 3.0 * u.scale, 90.0 * u.scale) * 2.4; o.color = float4(air(n[i].color.rgb, o.pos.w, u), n[i].color.a); o.glow = n[i].glow; o.ring = n[i].ring; o.px = 2.0 / o.size; o.canvas = u.canvas.rgb; return o; }
    fragment float4 dot_(O in [[stage_in]], float2 c [[point_coord]]) {
        if (in.color.a <= 0.0) discard_fragment();
        float d = length(c - 0.5) * 2.0; if (d > 1.0) discard_fragment(); float px = in.px;
        bool day = in.canvas.r > 0.5; float core = 1.0 - smoothstep(0.42 - px, 0.42 + px, d), rim = 1.0 - smoothstep(0.50 - px, 0.50 + px, d);
        float halo = pow(1.0 - d, 1.7) * (0.12 + in.glow * (day ? 0.75 : 0.95));
        float lit = 1.0 - smoothstep(0.0, 0.34, length(c - float2(0.43, 0.41))); float3 ball = in.color.rgb * (day ? 0.94 : 0.9) + lit * (day ? 0.2 : 0.24);
        // A thin gap in the canvas color keeps dots apart where they overlap.
        float3 rgb = mix(in.color.rgb, mix(in.canvas, ball, core), rim); float a = max(rim * (core > 0.5 ? 1.0 : 0.75), halo);
        if (in.ring > 0) { float r = 1.0 - smoothstep(px, px * 2.2, abs(d - 0.66)); rgb = mix(rgb, day ? float3(0.07) : float3(1), r); a = max(a, r); }
        return float4(rgb, in.color.a * a); }
    struct K { float4 pos [[position]]; float4 color; float along [[center_no_perspective]]; float side [[center_no_perspective]]; float wide [[flat]]; float dash [[flat]]; };
    // Every line is a band measured in pixels, so it has the same width on every display.
    vertex K edge(uint i [[vertex_id]], uint k [[instance_id]], const device float4* p [[buffer(0)]], constant U& u [[buffer(2)]], const device E* e [[buffer(3)]]) {
        E x = e[k]; float4 pa = u.m * float4(p[x.a].xyz, 1), pb = u.m * float4(p[x.b].xyz, 1); K o; o.dash = x.dash;
        float2 sa = pa.xy / max(pa.w, 0.01) * u.view * 0.5, sb = pb.xy / max(pb.w, 0.01) * u.view * 0.5, d = sb - sa; float len = max(length(d), 0.001); float2 across = float2(-d.y, d.x) / len;
        bool far = i == 1 || i == 2 || i == 4; float s = (i == 0 || i == 1 || i == 3) ? 1.0 : -1.0; float4 q = far ? pb : pa; float w = x.width * u.scale * 0.5; q.xy += across * s * (w + 1.0) / (u.view * 0.5) * q.w;
        o.pos = q; o.along = far ? len / u.scale : 0; o.side = s * (w + 1.0); o.wide = w; float t = back(q.w, u);
        o.color = float4(air(float3((x.color >> 16) & 255, (x.color >> 8) & 255, x.color & 255) / 255.0, q.w, u), x.light * (1.0 - 0.35 * t)); return o; }
    fragment float4 edgeC(K in [[stage_in]]) {
        if (in.color.a <= 0.0 || (in.dash == 1 && fract(in.along / 9.0) > 0.58) || (in.dash == 2 && fract(in.along / 5.0) > 0.5)) discard_fragment();
        return float4(in.color.rgb, in.color.a * (1.0 - smoothstep(in.wide - 0.5, in.wide + 0.5, abs(in.side)))); }
    """

    public var camera = GraphCamera() { didSet { if !steering { goal = nil }; wake() } }
    public let clock = GraphClock()
    @Published public var selected: Int? { didSet { if oldValue != selected { restyle() } } }
    /// The cluster in focus, by its place in the analytics.
    @Published public var cluster: Int? { didSet { if oldValue != cluster { restyle() } } }
    @Published public var mode = GraphColorMode.group { didSet { if oldValue != mode { restyle() } } }
    @Published public private(set) var data = GraphData(nodes: [], edges: [])
    public private(set) var analytics = GraphAnalytics(GraphData(nodes: [], edges: []))
    public private(set) var layout: GraphLayout?
    public private(set) var labels: [Int] = []
    public var hover: Int? { didSet { if oldValue != hover { restyle() } } }
    public var palette = GraphPalette(.dark) { didSet { if oldValue != palette { restyle() } } }
    public var visible: Set<Int>? { didSet { if oldValue != visible { restyle() } } }
    public var spin = false { didSet { wake() } }
    weak var view: MTKView?
    /// Where the camera is going by itself. Any move by hand ends it.
    enum Goal { case home, notes(Set<Int>) }
    private var goal: Goal?, steering = false
    private var queue: MTLCommandQueue?, nodePipe: MTLRenderPipelineState?, edgePipe: MTLRenderPipelineState?, nodeBuf: MTLBuffer?, edgeBuf: MTLBuffer?, turns: [MTLBuffer] = [], turn = 0, idle = 0

    public override init() {
        super.init()
        guard let d = MTLCreateSystemDefaultDevice(), let lib = try? d.makeLibrary(source: Self.source, options: nil) else { return }
        queue = d.makeCommandQueue()
        func pipe(_ v: String, _ f: String) -> MTLRenderPipelineState? {
            let p = MTLRenderPipelineDescriptor(); p.vertexFunction = lib.makeFunction(name: v); p.fragmentFunction = lib.makeFunction(name: f); let c = p.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm; c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .sourceAlpha; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? d.makeRenderPipelineState(descriptor: p)
        }
        nodePipe = pipe("node", "dot_"); edgePipe = pipe("edge", "edgeC")
    }
    public func load(_ g: GraphData) {
        guard g != data || layout == nil else { return }
        var keep: [String: SIMD3<Float>] = [:]
        if let l = layout { for i in data.nodes.indices { keep[data.nodes[i].id] = l.position(i) } }
        func name(_ i: Int?) -> String? { i.flatMap { data.nodes.indices.contains($0) ? data.nodes[$0].id : nil } }
        let old = name(selected), head = name(cluster.flatMap { analytics.head($0) })
        let fresh = keep.isEmpty, f = layout?.forces
        hover = nil; visible = nil; goal = nil; selected = nil; cluster = nil
        analytics = GraphAnalytics(g); data = g; layout = GraphLayout(g, keep: keep); layout?.flat = camera.flat; if let f { layout?.forces = f }
        func find(_ id: String?) -> Int? { id.flatMap { id in g.nodes.firstIndex { $0.id == id } } }
        selected = find(old); cluster = find(head).flatMap { analytics.clusterOf[$0] }
        if fresh { layout?.step(g.nodes.count > 3000 ? 40 : 140); steer { $0.fit = layout?.extent ?? 10 } }
        restyle()
    }
    public func setFlat(_ on: Bool) { steer { $0.flat = on }; layout?.flat = on; layout?.heat(0.7); wake() }
    public func setForces(_ f: Forces) { layout?.forces = f; layout?.heat(0.6); wake() }

    // MARK: Moving the camera
    private func steer(_ f: (inout GraphCamera) -> Void) { steering = true; f(&camera); steering = false }
    /// Glides to some notes, or back to the whole graph.
    public func fly(to notes: Set<Int>?) { hover = nil; goal = notes.map { $0.isEmpty ? .home : .notes($0) } ?? .home; if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { glide(1) }; wake() }
    /// The middle and the zoom that show these notes with some room around them.
    func frame(_ notes: Set<Int>) -> (center: SIMD3<Float>, zoom: Float) {
        guard let l = layout, !notes.isEmpty else { return (.zero, 1) }
        let p = notes.filter { $0 < l.count }.map(l.position), c = p.reduce(.zero, +) / Float(max(1, p.count)), r = p.map { simd_distance($0, c) }.max() ?? 1
        return (c, min(6, max(0.6, camera.fit * 0.8 / max(r, camera.fit * 0.1))))
    }
    private func glide(_ k: Float) {
        guard let goal else { return }
        let to: (center: SIMD3<Float>, zoom: Float) = { if case .notes(let n) = goal { return frame(n) }; return (.zero, 1) }()
        steer { $0.center += (to.center - $0.center) * k; $0.zoom *= pow(to.zoom / $0.zoom, k); $0.pan *= 1 - k }
        if layout?.settled ?? true, simd_distance(camera.center, to.center) < 0.004 * camera.fit, abs(camera.zoom / to.zoom - 1) < 0.004 { self.goal = nil }
    }

    public func restyle() {
        guard let d = queue?.device, !data.nodes.isEmpty, analytics.links.count == data.nodes.count else { labels = []; wake(); return }
        let s = GraphStyle(data, analytics, palette: palette, mode: mode, selected: selected, cluster: cluster, hover: hover, visible: visible)
        labels = s.labels; nodeBuf = d.makeBuffer(bytes: s.nodes, length: s.nodes.count * MemoryLayout<GraphStyle.Node>.stride); edgeBuf = s.edges.isEmpty ? nil : d.makeBuffer(bytes: s.edges, length: s.edges.count * MemoryLayout<GraphStyle.Edge>.stride)
        wake()
    }
    func wake() { idle = 0; view?.isPaused = false }
    public nonisolated func mtkView(_ v: MTKView, drawableSizeWillChange s: CGSize) { MainActor.assumeIsolated { wake() } }
    public nonisolated func draw(in v: MTKView) { MainActor.assumeIsolated { render(v) } }
    private func render(_ v: MTKView) {
        advance()
        if idle > 6, !spin { v.isPaused = true }
        guard let p = v.currentRenderPassDescriptor, let d = v.currentDrawable, let cb = queue?.makeCommandBuffer() else { return }
        encode(cb, p, size: v.drawableSize, density: Float(v.window?.backingScaleFactor ?? 2)); cb.present(d); cb.commit()
    }
    /// One frame of movement: the layout, the camera and the slow turn.
    func advance() {
        if let l = layout, !l.settled { l.step(1); idle = 0; let want = l.extent; if abs(want - camera.fit) > 0.02 * camera.fit { steer { $0.fit += (want - $0.fit) * 0.05 } } }
        if goal != nil { glide(0.11) }
        if spin, !camera.flat { steer { $0.yaw += 0.003 } }
        idle += 1; clock.frame &+= 1
    }
    private func encode(_ cb: MTLCommandBuffer, _ p: MTLRenderPassDescriptor, size: CGSize, density: Float) {
        let c = GraphPalette.rgb(palette.canvas); p.colorAttachments[0].clearColor = MTLClearColor(red: Double(c.x), green: Double(c.y), blue: Double(c.z), alpha: 1); p.colorAttachments[0].loadAction = .clear
        guard let e = cb.makeRenderCommandEncoder(descriptor: p) else { return }; defer { e.endEncoding() }
        guard let l = layout, l.count > 0, l.count == data.nodes.count, let nodeBuf, let nodePipe, let edgePipe else { return }
        let room = min(1, max(0.5, Float(min(size.width, size.height)) / density / 620))   // Smaller dots in a small view.
        var u = U(m: camera.matrix(size), canvas: SIMD4(c, 1), view: SIMD2(Float(size.width), Float(size.height)), scale: density * room * min(1.5, max(0.55, pow(camera.zoom, 0.4) * (l.count > 1500 ? 0.55 : l.count > 500 ? 0.95 : 1))), depth: camera.flat ? 0 : 1)
        e.setVertexBuffer(l.positionBuffer, offset: 0, index: 0); e.setVertexBuffer(nodeBuf, offset: 0, index: 1); e.setVertexBytes(&u, length: MemoryLayout<U>.stride, index: 2)
        if let edgeBuf { e.setRenderPipelineState(edgePipe); e.setVertexBuffer(edgeBuf, offset: 0, index: 3); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: data.edges.count) }
        e.setRenderPipelineState(nodePipe)
        if !camera.flat, let o = backToFront(l, u.m) { e.drawIndexedPrimitives(type: .point, indexCount: l.count, indexType: .uint32, indexBuffer: o, indexBufferOffset: 0) } else { e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: l.count) }
    }
    /// Far dots first, so that near ones cover them.
    private func backToFront(_ l: GraphLayout, _ m: simd_float4x4) -> MTLBuffer? {
        let n = l.count, need = n * 4; if turns.first.map({ $0.length < need }) ?? true { turns = (0..<3).compactMap { _ in queue?.device.makeBuffer(length: need) } }
        guard turns.count == 3 else { return nil }; turn = (turn + 1) % 3
        let r = SIMD4(m.columns.0.w, m.columns.1.w, m.columns.2.w, 0), depth = (0..<n).map { simd_dot(r, SIMD4(l.position($0), 0)) }, o = turns[turn].contents().assumingMemoryBound(to: UInt32.self)
        for (k, i) in (0..<n).sorted(by: { depth[$0] > depth[$1] }).enumerated() { o[k] = UInt32(i) }
        return turns[turn]
    }
    /// One frame as BGRA pixels, for tests.
    func image(width: Int, height: Int, density: Float = 2) -> [UInt8]? {
        guard let q = queue else { return nil }; let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false); t.usage = [.renderTarget]; t.storageMode = .shared
        guard let x = q.device.makeTexture(descriptor: t), let cb = q.makeCommandBuffer() else { return nil }
        let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = x; p.colorAttachments[0].storeAction = .store; encode(cb, p, size: CGSize(width: width, height: height), density: density); cb.commit(); cb.waitUntilCompleted()
        var out = [UInt8](repeating: 0, count: width * height * 4); x.getBytes(&out, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0); return out
    }

    /// The rule connection under a point, when no note is.
    public func tie(_ q: CGPoint, _ size: CGSize) -> GraphEdge.Tie? {
        guard let l = layout else { return nil }; let m = camera.matrix(size); var best: (GraphEdge.Tie, Double)?
        for e in data.edges { guard let t = e.tie, visible.map({ $0.contains(e.a) && $0.contains(e.b) }) ?? true else { continue }
            let a = camera.project(l.position(e.a), size, matrix: m).point, b = camera.project(l.position(e.b), size, matrix: m).point, dx = b.x - a.x, dy = b.y - a.y, k = max(0, min(1, ((q.x - a.x) * dx + (q.y - a.y) * dy) / max(1e-6, dx * dx + dy * dy))), d = hypot(a.x + dx * k - q.x, a.y + dy * k - q.y); if d < 7, d < best?.1 ?? 99 { best = (t, d) } }
        return best?.0
    }
    public func hit(_ q: CGPoint, _ size: CGSize) -> Int? {
        guard let l = layout else { return nil }; let m = camera.matrix(size)
        var best: (Int, Double)?
        for i in 0..<l.count where visible?.contains(i) ?? true { let p = camera.project(l.position(i), size, matrix: m).point, d = hypot(p.x - q.x, p.y - q.y); if d < 16, d < best?.1 ?? 99 { best = (i, d) } }
        return best?.0
    }
}

public struct GraphMetal: NSViewRepresentable {
    let scene: GraphScene
    public init(scene: GraphScene) { self.scene = scene }
    public func makeNSView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice()); v.colorPixelFormat = .bgra8Unorm; v.preferredFramesPerSecond = 60; v.delegate = scene; scene.view = v; scene.wake(); return v
    }
    public func updateNSView(_ v: MTKView, context: Context) { if scene.view !== v { scene.view = v; v.delegate = scene; scene.wake() } }
}
