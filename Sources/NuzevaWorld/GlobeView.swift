import SwiftUI
import MetalKit
import NuzevaCore

public struct GlobeLook: Sendable, Equatable { public var borders = true, night = true, atmosphere = true; public var back: SIMD3<Float>
    public init(borders: Bool = true, night: Bool = true, atmosphere: Bool = true, back: SIMD3<Float> = [0.03, 0.045, 0.075]) { self.borders = borders; self.night = night; self.atmosphere = atmosphere; self.back = back } }

public final class GlobeRenderer: NSObject, MTKViewDelegate {
    struct Uniforms { var size: SIMD2<Float>, center: SIMD2<Float>, radius: Float, night: Float, atmosphere: Float, scale: Float, sun: SIMD4<Float>, back: SIMD4<Float>, line: SIMD4<Float> }
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float2 size; float2 center; float radius; float night; float atmosphere; float scale; float4 sun; float4 back; float4 line; };
    struct V { float4 pos [[position]]; };
    vertex V full(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1) }; }
    static float3 earth(float2 ll) { return float3(cos(ll.x) * cos(ll.y), cos(ll.x) * sin(ll.y), sin(ll.x)); }
    fragment float4 globe(V in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> day [[texture(0)]], texture2d<float> dark [[texture(1)]]) {
        constexpr sampler s(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float2 q = (in.pos.xy - u.size * 0.5) / u.radius; q.y = -q.y;
        float d = length(q); float3 back = u.back.rgb; float3 sun = u.sun.xyz;
        float px = 1.5 / u.radius;
        float halo = u.atmosphere * exp(-max(d - 1.0, 0.0) * 14.0) * 0.55;
        float3 outside = back + float3(0.20, 0.48, 0.95) * halo;
        float star = fract(sin(dot(floor(in.pos.xy / (2.0 * u.scale)), float2(12.9898, 78.233))) * 43758.5453);
        if (star > 0.9993) outside += 0.35 * (star - 0.9993) / 0.0007;
        if (d > 1.0 + px) return float4(outside, 1);
        float z = sqrt(max(0.0, 1.0 - d * d)); float c = u.center.x;
        float sinA = clamp(q.y * cos(c) + z * sin(c), -1.0, 1.0); float k = z * cos(c) - q.y * sin(c);
        float lat = asin(sinA); float lon = u.center.y + atan2(q.x, k);
        float2 uv = float2(lon / (2 * M_PI_F) + 0.5, 0.5 - lat / M_PI_F);
        float lod = max(0.0, log2(float(day.get_width()) / (2 * M_PI_F * u.radius)));
        float3 a = day.sample(s, uv, level(lod)).rgb; float3 b = dark.sample(s, uv, level(lod)).rgb;
        float light = dot(earth(float2(lat, lon)), sun); float t = u.night > 0.5 ? smoothstep(-0.12, 0.22, light) : 1.0;
        float3 col = mix(b * 1.35 + a * 0.05, a * (0.62 + 0.5 * max(light, u.night > 0.5 ? 0.0 : 0.55)), t);
        float rim = pow(1.0 - z, 3.0); col += u.atmosphere * float3(0.18, 0.42, 0.9) * rim * (0.35 + 0.65 * t);
        return float4(mix(col, outside, smoothstep(1.0 - px, 1.0 + px, d)), 1);
    }
    struct L { float4 pos [[position]]; float z; };
    vertex L edge(uint i [[vertex_id]], const device float2* p [[buffer(1)]], constant U& u [[buffer(0)]]) {
        float2 ll = p[i]; float d = ll.y - u.center.y, c = u.center.x;
        float3 v = float3(cos(ll.x) * sin(d), cos(c) * sin(ll.x) - sin(c) * cos(ll.x) * cos(d), sin(c) * sin(ll.x) + cos(c) * cos(ll.x) * cos(d));
        L o; o.pos = float4(v.x * u.radius / (u.size.x * 0.5), v.y * u.radius / (u.size.y * 0.5), 0, 1); o.z = v.z; return o;
    }
    fragment float4 edgeColor(L in [[stage_in]], constant U& u [[buffer(0)]]) { if (in.z < 0.0) discard_fragment(); return float4(u.line.rgb, u.line.a * smoothstep(0.0, 0.25, in.z)); }
    """
    public let device: MTLDevice
    let queue: MTLCommandQueue, globe: MTLRenderPipelineState, edge: MTLRenderPipelineState, lines: MTLBuffer, lineCount: Int
    var day: MTLTexture?, night: MTLTexture?
    public var camera = GlobeCamera(), look = GlobeLook(), sun = Sun.overhead()
    public init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let q = device.makeCommandQueue(), let lib = try? device.makeLibrary(source: Self.source, options: nil) else { return nil }
        func pipe(_ v: String, _ f: String, blend: Bool) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor(); d.vertexFunction = lib.makeFunction(name: v); d.fragmentFunction = lib.makeFunction(name: f); let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            if blend { c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .sourceAlpha; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha }
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let g = pipe("full", "globe", blend: false), let e = pipe("edge", "edgeColor", blend: true) else { return nil }
        var v: [SIMD2<Float>] = []; let k = Float.pi / 180
        for r in WorldShapes.shared.countries.flatMap(\.polygons).flatMap({ $0 }) { for (a, b) in zip(r, r.dropFirst()) where abs(a.lon - b.lon) < 180 { v.append([Float(a.lat) * k, Float(a.lon) * k]); v.append([Float(b.lat) * k, Float(b.lon) * k]) } }
        if v.isEmpty { v = [.zero, .zero] }
        guard let buf = device.makeBuffer(bytes: v, length: v.count * 8) else { return nil }
        self.device = device; queue = q; globe = g; edge = e; lines = buf; lineCount = v.count
        super.init()
        let load = MTKTextureLoader(device: device), o: [MTKTextureLoader.Option: Any] = [.generateMipmaps: true, .SRGB: false, .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)]
        day = Assets.url("World/earth-day.jpg").flatMap { try? load.newTexture(URL: $0, options: o) }; night = Assets.url("World/earth-night.jpg").flatMap { try? load.newTexture(URL: $0, options: o) }
    }
    func uniforms(_ size: CGSize, scale: CGFloat) -> Uniforms {
        let r = Double.pi / 180, a = sun.lat * r, o = sun.lon * r
        return Uniforms(size: [Float(size.width), Float(size.height)], center: [Float(camera.lat * r), Float(camera.lon * r)], radius: Float(camera.radius(size)), night: look.night ? 1 : 0, atmosphere: look.atmosphere ? 1 : 0, scale: Float(scale), sun: [Float(cos(a) * cos(o)), Float(cos(a) * sin(o)), Float(sin(a)), 0], back: SIMD4(look.back, 1), line: [0.62, 0.82, 1, 0.42])
    }
    func encode(_ cb: MTLCommandBuffer, _ pass: MTLRenderPassDescriptor, size: CGSize, scale: CGFloat) {
        guard let day, let night, let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = uniforms(size, scale: scale); let n = MemoryLayout<Uniforms>.stride
        e.setRenderPipelineState(globe); e.setFragmentBytes(&u, length: n, index: 0); e.setFragmentTexture(day, index: 0); e.setFragmentTexture(night, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if look.borders { e.setRenderPipelineState(edge); e.setVertexBytes(&u, length: n, index: 0); e.setFragmentBytes(&u, length: n, index: 0); e.setVertexBuffer(lines, offset: 0, index: 1); e.drawPrimitives(type: .line, vertexStart: 0, vertexCount: lineCount) }
        e.endEncoding()
    }
    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    public func draw(in v: MTKView) {
        guard let p = v.currentRenderPassDescriptor, let d = v.currentDrawable, let cb = queue.makeCommandBuffer() else { return }
        encode(cb, p, size: v.drawableSize, scale: v.window?.backingScaleFactor ?? 2); cb.present(d); cb.commit()
    }
    /// Renders one frame without a window. Used by tests.
    public func image(width: Int, height: Int) -> [UInt8]? {
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false); t.usage = [.renderTarget, .shaderRead]; t.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: t), let cb = queue.makeCommandBuffer() else { return nil }
        let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store
        encode(cb, p, size: CGSize(width: width, height: height), scale: 1); cb.commit(); cb.waitUntilCompleted()
        var out = [UInt8](repeating: 0, count: width * height * 4); tex.getBytes(&out, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return out
    }
}

/// Draws only when something changes, so an idle globe uses no GPU time.
public struct GlobeMetal: NSViewRepresentable {
    let camera: GlobeCamera, look: GlobeLook
    @MainActor static var shared: GlobeRenderer?
    public init(camera: GlobeCamera, look: GlobeLook) { self.camera = camera; self.look = look }
    public func makeCoordinator() -> Holder { Holder() }
    public final class Holder { let renderer = GlobeRenderer() }
    public func makeNSView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: context.coordinator.renderer?.device); v.delegate = context.coordinator.renderer
        v.colorPixelFormat = .bgra8Unorm; v.isPaused = true; v.enableSetNeedsDisplay = true; v.layer?.isOpaque = true
        return v
    }
    public func updateNSView(_ v: MTKView, context: Context) { guard let r = context.coordinator.renderer else { return }; r.camera = camera; r.look = look; r.sun = Sun.overhead(); v.needsDisplay = true }
}
