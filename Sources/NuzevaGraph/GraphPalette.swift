import Foundation
import simd

public enum GraphLook: String, Sendable, CaseIterable { case dark, light, huddy, slate }
/// What the color of a dot tells you.
public enum GraphColorMode: String, Sendable, CaseIterable {
    case group, cluster, hubs, recency
    public var label: String { switch self { case .group: return "Group"; case .cluster: return "Cluster"; case .hubs: return "Connections"; case .recency: return "Recency" } }
}

/// Every color in the graph, for one look. Colors are 0xRRGGBB. Tests hold them to a contrast of 3 to 1 against the canvas.
public struct GraphPalette: Sendable, Equatable {
    public let look: GraphLook, canvas: UInt32
    public var isLight: Bool { look == .light }
    public init(_ l: GraphLook) { look = l; switch l { case .dark: canvas = 0x151518; case .light: canvas = 0xfbfbfd; case .huddy: canvas = 0x070c14; case .slate: canvas = 0x090f19 } }

    static let darkGroups: [String: UInt32] = ["00 Inbox": 0xffc83d, "10 Projects": 0x409cff, "20 Areas": 0x19e3d6, "30 Resources": 0x4fe667, "40 Archives": 0xb4c0d8, "Daily": 0xb78aff, "Templates": 0x8794b0, "#tag": 0xff8b3d, "missing": 0x7f8aa6, "transcript": 0xff5f9e]
    static let lightGroups: [String: UInt32] = ["00 Inbox": 0xb37100, "10 Projects": 0x0a63e6, "20 Areas": 0x008591, "30 Resources": 0x178a32, "40 Archives": 0x58677f, "Daily": 0x7c3ee6, "Templates": 0x74809a, "#tag": 0xd65200, "missing": 0x858ea1, "transcript": 0xd92672]
    /// For folders with other names.
    static let darkExtra: [UInt32] = [0xf25cf0, 0xc3ef3c, 0xff6f61, 0x7ed6ff, 0xdba86a, 0x8fffd0, 0x8f97ff, 0xffa6c6]
    static let lightExtra: [UInt32] = [0xb021c0, 0x667a00, 0xd13328, 0x007fb8, 0x8c5a28, 0x008a63, 0x4552db, 0xb5446f]
    static let darkClusters: [UInt32] = [0x409cff, 0xff8b3d, 0x4fe667, 0xff5f9e, 0xffd23d, 0xb78aff, 0x19e3d6, 0xff6f61, 0xc3ef3c, 0xf25cf0, 0x7ed6ff, 0xdba86a]
    static let lightClusters: [UInt32] = [0x0a63e6, 0xd65200, 0x178a32, 0xd92672, 0xa87500, 0x7c3ee6, 0x008591, 0xd13328, 0x667a00, 0xb021c0, 0x007fb8, 0x8c5a28]
    static let darkReach: [UInt32] = [0x7884a3, 0x409cff, 0x24dfc0, 0xffd23d, 0xff6240], lightReach: [UInt32] = [0x808ba3, 0x2272e8, 0x00877a, 0xb37100, 0xd2281c]
    static let darkAge: [UInt32] = [0xff5f7e, 0xffb23d, 0x5fe36c, 0x409cff, 0x7884a3], lightAge: [UInt32] = [0xd81e4c, 0xb87000, 0x178a32, 0x2272e8, 0x808ba3]

    public var neutral: UInt32 { isLight ? 0x858ea1 : 0x7f8aa6 }
    public func group(_ name: String) -> UInt32 { let x = extra; return (isLight ? Self.lightGroups : Self.darkGroups)[name] ?? x[Self.slot(name, x.count)] }
    /// The same as group, but two folders in one graph do not share a color while there are free ones.
    public func groups(_ names: Set<String>) -> [String: UInt32] {
        let known = isLight ? Self.lightGroups : Self.darkGroups, x = extra; var used: Set<Int> = [], out: [String: UInt32] = [:]
        for n in names.sorted() { if let c = known[n] { out[n] = c; continue }; var k = Self.slot(n, x.count); if used.count < x.count { while used.contains(k) { k = (k + 1) % x.count } }; used.insert(k); out[n] = x[k] }
        return out
    }
    private var extra: [UInt32] { isLight ? Self.lightExtra : Self.darkExtra }
    private static func slot(_ n: String, _ count: Int) -> Int { n.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffffff } % count }
    /// nil is a note in no cluster.
    public func cluster(_ k: Int?) -> UInt32 { guard let k else { return neutral }; let l = isLight ? Self.lightClusters : Self.darkClusters; return l[k % l.count] }
    public func reach(_ r: GraphReach) -> UInt32 { (isLight ? Self.lightReach : Self.darkReach)[r.rawValue] }
    public func age(_ a: GraphAge?) -> UInt32 { a.map { (isLight ? Self.lightAge : Self.darkAge)[$0.rawValue] } ?? neutral }
    /// Rule connections carry their own color, by relation. This one is for the legend.
    public func edge(_ k: GraphEdgeKind) -> UInt32 {
        switch k { case .direct: return isLight ? 0x4a6da6 : 0x86b4ff; case .transcript: return group("transcript"); case .suggested: return isLight ? 0x008a99 : 0x3fe4ee; case .rule: return isLight ? 0x8944ab : 0xc77dff }
    }
    /// The color of every node.
    public func colors(_ g: GraphData, _ a: GraphAnalytics, _ mode: GraphColorMode) -> [UInt32] {
        let table = groups(Set(g.nodes.map(\.group)))
        return g.nodes.indices.map { i in
            let n = g.nodes[i]; if n.kind == .missing { return group("missing") }
            switch mode {
            case .group: return n.kind == .tag ? group("#tag") : n.kind == .transcript ? group("transcript") : table[n.group]!
            case .cluster: return cluster(a.clusterOf[i])
            case .hubs: return reach(GraphReach(links: n.kind == .tag ? a.direct[i].count : a.links[i]))
            case .recency: return age(a.ages[i])
            }
        }
    }

    public static func rgb(_ h: UInt32) -> SIMD3<Float> { [Float(h >> 16 & 255) / 255, Float(h >> 8 & 255) / 255, Float(h & 255) / 255] }
    private static func linear(_ h: UInt32) -> SIMD3<Double> { let v = rgb(h); func f(_ x: Float) -> Double { let c = Double(x); return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }; return [f(v.x), f(v.y), f(v.z)] }
    /// WCAG contrast, 1 to 21.
    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double { func l(_ h: UInt32) -> Double { let v = linear(h); return 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z }; let x = l(a), y = l(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    /// Distance between two colors as the eye sees it (OKLab). Below about 0.02 they look the same.
    public static func distance(_ a: UInt32, _ b: UInt32) -> Double {
        func lab(_ h: UInt32) -> SIMD3<Double> { let c = linear(h), l = cbrt(0.4122214708 * c.x + 0.5363325363 * c.y + 0.0514459929 * c.z), m = cbrt(0.2119034982 * c.x + 0.6806995451 * c.y + 0.1073969566 * c.z), s = cbrt(0.0883024619 * c.x + 0.2817188376 * c.y + 0.6299787005 * c.z)
            return [0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s] }
        return simd_distance(lab(a), lab(b))
    }
}
