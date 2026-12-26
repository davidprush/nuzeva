import Foundation
import Metal
import simd
import NuzevaCore

public struct GraphNode: Sendable, Identifiable, Equatable { public let id: String, label: String, group: String, kind: Kind, updated: Date?; public enum Kind: String, Sendable { case note, transcript, tag, missing, attachment }
    public init(id: String, label: String, group: String, kind: Kind = .note, updated: Date? = nil) { self.id = id; self.label = label; self.group = group; self.kind = kind; self.updated = updated } }
public struct GraphEdge: Sendable, Equatable { public let a: Int, b: Int, suggested: Bool, tie: Tie?
    /// A connection found by a rule. It is drawn as a dashed line, never as a link you made.
    public struct Tie: Sendable, Equatable { public let id: String, color: UInt32; public init(id: String, color: UInt32) { self.id = id; self.color = color } }
    public init(_ a: Int, _ b: Int, suggested: Bool = false, tie: Tie? = nil) { self.a = a; self.b = b; self.suggested = suggested || tie != nil; self.tie = tie } }
public struct GraphData: Sendable, Equatable {
    public var nodes: [GraphNode], edges: [GraphEdge], degree: [Int]
    public init(nodes: [GraphNode], edges: [GraphEdge]) { self.nodes = nodes; self.edges = edges; var d = [Int](repeating: 0, count: nodes.count); for e in edges { d[e.a] += 1; d[e.b] += 1 }; degree = d }
    public func neighbours(_ i: Int) -> [Int] { edges.compactMap { $0.a == i ? $0.b : $0.b == i ? $0.a : nil } }
    /// Groups of notes that link to each other more than to the rest (label propagation). Largest first.
    public func clusters() -> [[Int]] {
        var label = Array(nodes.indices), next: [[Int]] = Array(repeating: [], count: nodes.count)
        for e in edges where !e.suggested { next[e.a].append(e.b); next[e.b].append(e.a) }
        for _ in 0..<12 {
            var moved = false
            for i in nodes.indices where !next[i].isEmpty {
                var c: [Int: Int] = [:]; for n in next[i] { c[label[n], default: 0] += 1 }
                let best = c.max { ($0.value, -$0.key) < ($1.value, -$1.key) }!.key
                if best != label[i], c[best]! > (c[label[i]] ?? 0) { label[i] = best; moved = true }
            }
            if !moved { break }
        }
        return Dictionary(grouping: nodes.indices, by: { label[$0] }).values.filter { $0.count > 2 }.sorted { ($0.count, -$0[0]) > ($1.count, -$1[0]) }
    }
}
public struct Forces: Sendable, Equatable { public var repel: Float = 1, link: Float = 1, center: Float = 1; public init() {} }

/// Lays the graph out on the GPU: every note pushes every other note, links pull, and the middle holds it together.
public final class GraphLayout: @unchecked Sendable {
    struct P { var n: UInt32, flat: UInt32, repel: Float, link: Float, center: Float, alpha: Float, pad: SIMD2<Float> = .zero }
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct P { uint n; uint flat; float repel; float link; float center; float alpha; float2 pad; };
    kernel void step(uint i [[thread_position_in_grid]], const device float4* pos [[buffer(0)]], device float4* out [[buffer(1)]], device float4* vel [[buffer(2)]], const device uint* start [[buffer(3)]], const device uint* next [[buffer(4)]], constant P& p [[buffer(5)]]) {
        float3 a = pos[i].xyz; float3 f = float3(0);
        for (uint j = 0; j < p.n; j++) { float3 d = a - pos[j].xyz; float r = dot(d, d) + 0.02; f += d * (pos[j].w * p.repel / (r * sqrt(r) + 0.4)); }
        float mine = float(start[i + 1] - start[i]);
        for (uint k = start[i]; k < start[i + 1]; k++) { uint j = next[k]; float3 d = pos[j].xyz - a; float len = length(d) + 0.001; float other = float(start[j + 1] - start[j]); f += d / len * (len - 1.0) * p.link * 1.6 / max(1.0, min(mine, other)); }
        f -= a * p.center * 0.12;
        float3 v = (vel[i].xyz + f * p.alpha * 0.12) * 0.72; float s = length(v); if (s > 1.5) v *= 1.5 / s;
        if (p.flat) { v.z = -a.z * 0.2; }
        vel[i] = float4(v, 0); out[i] = float4(a + v, pos[i].w);
    }
    """
    let device: MTLDevice, queue: MTLCommandQueue, pipe: MTLComputePipelineState
    var a: MTLBuffer, b: MTLBuffer, vel: MTLBuffer, start: MTLBuffer, next: MTLBuffer
    public let count: Int
    public var forces = Forces(), flat = false
    public private(set) var alpha: Float = 1
    public init?(_ g: GraphData, keep: [String: SIMD3<Float>] = [:]) {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let lib = try? d.makeLibrary(source: Self.source, options: nil), let f = lib.makeFunction(name: "step"), let p = try? d.makeComputePipelineState(function: f) else { return nil }
        count = g.nodes.count; let n = max(1, count)
        var pos = [SIMD4<Float>](repeating: .zero, count: n), begin = [UInt32](repeating: 0, count: n + 1), adj: [[UInt32]] = Array(repeating: [], count: n)
        let groups = Dictionary(uniqueKeysWithValues: Set(g.nodes.map(\.group)).sorted().enumerated().map { ($1, $0) }), size = Float(cbrt(Double(n))) * 1.6
        for i in g.nodes.indices {   // A fixed spiral start, so the same vault always looks the same.
            let t = Float(i) + 0.5, phi = acos(1 - 2 * t / Float(n)), th = Float.pi * 2.399963 * t, k = size * (0.6 + 0.4 * Float(groups[g.nodes[i].group]! % 5) / 5)
            let v = keep[g.nodes[i].id] ?? SIMD3(k * sin(phi) * cos(th), k * sin(phi) * sin(th), k * cos(phi))
            pos[i] = SIMD4(v, 0.6 + 0.25 * min(8, Float(g.degree[i])))
        }
        for e in g.edges where !e.suggested { adj[e.a].append(UInt32(e.b)); adj[e.b].append(UInt32(e.a)) }
        for i in 0..<n { begin[i + 1] = begin[i] + UInt32(adj[i].count) }
        var flatAdj = adj.flatMap { $0 }; if flatAdj.isEmpty { flatAdj = [0] }
        guard let a = d.makeBuffer(bytes: pos, length: n * 16), let b = d.makeBuffer(bytes: pos, length: n * 16), let v = d.makeBuffer(length: n * 16), let s = d.makeBuffer(bytes: begin, length: begin.count * 4), let x = d.makeBuffer(bytes: flatAdj, length: flatAdj.count * 4) else { return nil }
        device = d; queue = q; pipe = p; self.a = a; self.b = b; vel = v; start = s; next = x
        if !keep.isEmpty { alpha = 0.3 }
    }
    public var settled: Bool { alpha < 0.012 }
    public func heat(_ v: Float = 0.6) { alpha = max(alpha, v) }
    public func step(_ times: Int = 1) {
        guard count > 0, !settled, let cb = queue.makeCommandBuffer() else { return }
        for _ in 0..<times {
            var p = P(n: UInt32(count), flat: flat ? 1 : 0, repel: forces.repel, link: forces.link, center: forces.center, alpha: alpha)
            guard let e = cb.makeComputeCommandEncoder() else { break }
            e.setComputePipelineState(pipe); for (i, x) in [a, b, vel, start, next].enumerated() { e.setBuffer(x, offset: 0, index: i) }; e.setBytes(&p, length: MemoryLayout<P>.stride, index: 5)
            e.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(count, pipe.maxTotalThreadsPerThreadgroup, 256), height: 1, depth: 1)); e.endEncoding()
            swap(&a, &b); alpha *= 0.985
        }
        cb.commit(); cb.waitUntilCompleted()
    }
    public func position(_ i: Int) -> SIMD3<Float> { let p = a.contents().assumingMemoryBound(to: SIMD4<Float>.self)[i]; return SIMD3(p.x, p.y, p.z) }
    public var positionBuffer: MTLBuffer { a }
    public var extent: Float { var m: Float = 1; for i in 0..<count { m = max(m, simd_length(position(i))) }; return m }
}

public struct GraphCamera: Sendable, Equatable {
    public var yaw: Float = 0.5, pitch: Float = 0.3, zoom: Float = 1, pan = SIMD2<Float>.zero, flat = false, fit: Float = 10
    /// The point the camera looks at and turns around. The middle of the graph, or of the notes in focus.
    public var center = SIMD3<Float>.zero
    public init() {}
    public func matrix(_ size: CGSize) -> simd_float4x4 {
        let y = flat ? 0 : yaw, p = flat ? 0 : pitch, cy = cos(y), sy = sin(y), cp = cos(p), sp = sin(p)
        let rot = simd_float4x4(rows: [[cy, 0, sy, 0], [sy * sp, cp, -cy * sp, 0], [-sy * cp, sp, cy * cp, 0], [0, 0, 0, 1]])
        let k = zoom / (fit * 1.12), asp = Float(size.width / max(1, size.height)), sx = asp > 1 ? k / asp : k, syy = asp > 1 ? k : k * asp, per: Float = flat ? 0 : 0.32 / fit
        // Mild perspective: things nearer to you are a little larger.
        let proj = simd_float4x4(rows: [[sx, 0, 0, pan.x], [0, syy, 0, pan.y], [0, 0, -0.2 / fit, 0.5], [0, 0, -per, 1]])
        var move = matrix_identity_float4x4; move.columns.3 = SIMD4(-center, 1)
        return proj * rot * move
    }
    public func project(_ p: SIMD3<Float>, _ size: CGSize, matrix m: simd_float4x4? = nil) -> (point: CGPoint, depth: Float) {
        let v = (m ?? matrix(size)) * SIMD4(p, 1); return (CGPoint(x: Double((v.x / v.w + 1) / 2) * size.width, y: Double((1 - v.y / v.w) / 2) * size.height), v.w)
    }
}
