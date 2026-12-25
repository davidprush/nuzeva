import SwiftUI
import MetalKit
import NuzevaCore

/// Owns the layout, the camera and the frame loop. The loop stops when the picture is still.
@MainActor public final class GraphScene: NSObject, ObservableObject, MTKViewDelegate {
    struct U { var m: simd_float4x4, scale: Float, dim: Float, view: SIMD2<Float> = .zero }
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float4x4 m; float scale; float dim; float2 view; };
    struct N { float4 color; float size; float glow; float2 pad; };
    struct E { uint a; uint b; float light; uint tie; };
    struct O { float4 pos [[position]]; float size [[point_size]]; float4 color; float glow; };
    vertex O node(uint i [[vertex_id]], const device float4* p [[buffer(0)]], const device N* n [[buffer(1)]], constant U& u [[buffer(2)]]) {
        O o; o.pos = u.m * float4(p[i].xyz, 1); float near = clamp(1.0 / o.pos.w, 0.5, 1.9); o.size = clamp(n[i].size * u.scale * near, 3.0 * u.scale, 90.0 * u.scale) * 2.0; o.color = n[i].color; o.color.rgb *= clamp(near, 0.55, 1.15); o.glow = n[i].glow; return o; }
    fragment float4 dot_(O in [[stage_in]], float2 c [[point_coord]]) {
        float d = length(c - 0.5) * 2.0; if (d > 1.0) discard_fragment();
        float core = 1.0 - smoothstep(0.44, 0.52, d); float halo = pow(1.0 - d, 2.0) * (0.35 + in.glow * 0.65);
        float shade = 1.0 - 0.35 * smoothstep(0.0, 0.5, length(c - float2(0.42, 0.4)) * 1.3); float3 rgb = in.color.rgb * (core > 0.01 ? shade : 1.0) + core * in.glow * 0.25;
        return float4(rgb, in.color.a * max(core, halo)); }
    struct K { float4 pos [[position]]; float4 color; float along [[center_no_perspective]]; float dash [[flat]]; };
    vertex K edge(uint i [[vertex_id]], uint k [[instance_id]], const device float4* p [[buffer(0)]], const device N* n [[buffer(1)]], constant U& u [[buffer(2)]], const device E* e [[buffer(3)]]) {
        uint a = e[k].a, b = e[k].b, t = e[k].tie; float4 pa = u.m * float4(p[a].xyz, 1), pb = u.m * float4(p[b].xyz, 1); K o; o.dash = t ? 1 : 0; o.along = 0;
        if (t == 0) { o.pos = i == 0 ? pa : pb; o.color = float4(mix(n[i == 0 ? a : b].color.rgb, float3(0.45, 0.62, 0.85), 0.55), e[k].light); return o; }
        // Rule connections: a dashed band a little wider than a link, measured in pixels.
        float2 sa = pa.xy / max(pa.w, 0.01) * u.view * 0.5, sb = pb.xy / max(pb.w, 0.01) * u.view * 0.5, d = sb - sa; float len = max(length(d), 0.001); float2 side = float2(-d.y, d.x) / len * u.scale;
        bool far = i == 1 || i == 2 || i == 4; float s = (i == 0 || i == 1 || i == 3) ? 1.0 : -1.0; float4 q = far ? pb : pa; q.xy += side * s / (u.view * 0.5) * q.w; o.pos = q; o.along = far ? len / u.scale : 0;
        o.color = float4(float3((t >> 16) & 255, (t >> 8) & 255, t & 255) / 255.0, e[k].light); return o; }
    fragment float4 edgeC(K in [[stage_in]]) { if (in.dash > 0 && fract(in.along / 9.0) > 0.58) discard_fragment(); return in.color; }
    """
    struct NodeLook { var color: SIMD4<Float>, size: Float, glow: Float, pad: SIMD2<Float> = .zero }
    struct EdgeLook { var a: UInt32, b: UInt32, light: Float, tie: UInt32 = 0 }

    @Published public var camera = GraphCamera() { didSet { wake() } }
    @Published public private(set) var frame = 0
    @Published public var selected: Int? { didSet { if oldValue != selected { restyle() } } }
    public private(set) var data = GraphData(nodes: [], edges: [])
    public private(set) var layout: GraphLayout?
    public var colors: (GraphNode) -> SIMD3<Float> = { _ in [0.4, 0.6, 1] }
    public var spin = false { didSet { wake() } }
    public var background = MTLClearColor(red: 0.03, green: 0.05, blue: 0.085, alpha: 1) { didSet { wake() } }
    weak var view: MTKView?
    private var queue: MTLCommandQueue?, nodePipe: MTLRenderPipelineState?, edgePipe: MTLRenderPipelineState?, nodeBuf: MTLBuffer?, edgeBuf: MTLBuffer?, idle = 0
    public var visible: Set<Int>?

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
        let old = selected.flatMap { data.nodes.indices.contains($0) ? data.nodes[$0].id : nil }
        let fresh = keep.isEmpty, f = layout?.forces
        data = g; layout = GraphLayout(g, keep: keep); layout?.flat = camera.flat; if let f { layout?.forces = f }
        selected = old.flatMap { id in g.nodes.firstIndex { $0.id == id } }
        if fresh { layout?.step(g.nodes.count > 3000 ? 40 : 140); camera.fit = layout?.extent ?? 10 }
        restyle()
    }
    public func setFlat(_ on: Bool) { camera.flat = on; layout?.flat = on; layout?.heat(0.7); wake() }
    public func setForces(_ f: Forces) { layout?.forces = f; layout?.heat(0.6); wake() }
    public func restyle() {
        guard let d = queue?.device, !data.nodes.isEmpty else { wake(); return }
        let near = selected.map { Set(data.neighbours($0) + [$0]) }
        let n = data.nodes.indices.map { i -> NodeLook in
            let on = near?.contains(i) ?? true, seen = visible?.contains(i) ?? true
            return NodeLook(color: SIMD4(colors(data.nodes[i]), seen ? (on ? 1 : 0.28) : 0), size: 5 + 2.6 * sqrt(Float(data.degree[i])), glow: i == selected ? 1 : near != nil && on ? 0.5 : 0.1)
        }
        let e = data.edges.map { e -> EdgeLook in
            let seen = visible.map { $0.contains(e.a) && $0.contains(e.b) } ?? true, touch = selected == e.a || selected == e.b
            return EdgeLook(a: UInt32(e.a), b: UInt32(e.b), light: !seen ? 0 : touch || (e.tie != nil && near == nil) ? 0.95 : e.tie != nil ? 0.25 : near == nil ? (data.nodes.count > 2000 ? 0.12 : e.suggested ? 0.16 : 0.34) : 0.07, tie: e.tie.map { max(1, $0.color) } ?? 0)
        }
        nodeBuf = d.makeBuffer(bytes: n, length: n.count * MemoryLayout<NodeLook>.stride); edgeBuf = e.isEmpty ? nil : d.makeBuffer(bytes: e, length: e.count * MemoryLayout<EdgeLook>.stride)
        wake()
    }
    func wake() { idle = 0; view?.isPaused = false }
    public nonisolated func mtkView(_ v: MTKView, drawableSizeWillChange s: CGSize) { MainActor.assumeIsolated { wake() } }
    public nonisolated func draw(in v: MTKView) { MainActor.assumeIsolated { render(v) } }
    private func render(_ v: MTKView) {
        if let l = layout, !l.settled { l.step(1); idle = 0; let want = l.extent; if abs(want - camera.fit) > 0.02 * camera.fit { camera.fit += (want - camera.fit) * 0.05 } }
        if spin, !camera.flat { camera.yaw += 0.003 }
        idle += 1; frame &+= 1
        if idle > 6, !spin { v.isPaused = true }
        guard let l = layout, let p = v.currentRenderPassDescriptor, let d = v.currentDrawable, let cb = queue?.makeCommandBuffer() else { return }
        p.colorAttachments[0].clearColor = background; p.colorAttachments[0].loadAction = .clear
        guard let e = cb.makeRenderCommandEncoder(descriptor: p) else { return }
        if l.count > 0, let nodeBuf, let nodePipe, let edgePipe {
            var u = U(m: camera.matrix(v.drawableSize), scale: Float(v.window?.backingScaleFactor ?? 2) * min(1.5, max(0.55, pow(camera.zoom, 0.4) * (l.count > 1500 ? 0.55 : 1))), dim: 1, view: SIMD2(Float(v.drawableSize.width), Float(v.drawableSize.height)))
            e.setVertexBuffer(l.positionBuffer, offset: 0, index: 0); e.setVertexBuffer(nodeBuf, offset: 0, index: 1); e.setVertexBytes(&u, length: MemoryLayout<U>.stride, index: 2)
            if let edgeBuf { e.setRenderPipelineState(edgePipe); e.setVertexBuffer(edgeBuf, offset: 0, index: 3); let links = data.edges.firstIndex { $0.tie != nil } ?? data.edges.count
                if links > 0 { e.drawPrimitives(type: .line, vertexStart: 0, vertexCount: 2, instanceCount: links) }
                if links < data.edges.count { e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: data.edges.count - links, baseInstance: links) } }
            e.setRenderPipelineState(nodePipe); e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: l.count)
        }
        e.endEncoding(); cb.present(d); cb.commit()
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
