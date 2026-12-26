import Foundation

/// What a line in the graph stands for.
public enum GraphEdgeKind: String, Sendable, CaseIterable {
    case direct, transcript, suggested, rule
    public var label: String { switch self { case .direct: return "Direct link"; case .transcript: return "Transcript link"; case .suggested: return "Suggested"; case .rule: return "Rule connection" } }
}
extension GraphData {
    public func kind(_ e: GraphEdge) -> GraphEdgeKind {
        if e.tie != nil { return .rule }; if e.suggested { return .suggested }
        return nodes[e.a].kind == .transcript || nodes[e.b].kind == .transcript ? .transcript : .direct
    }
}

/// How long ago a note last changed.
public enum GraphAge: Int, Sendable, CaseIterable {
    case week, month, quarter, year, older
    public var label: String { switch self { case .week: return "This week"; case .month: return "This month"; case .quarter: return "3 months"; case .year: return "This year"; case .older: return "Older" } }
    public init(_ d: Date, now: Date = Date()) {
        let days = now.timeIntervalSince(d) / 86400
        self = days <= 7 ? .week : days <= 30 ? .month : days <= 92 ? .quarter : days <= 365 ? .year : .older
    }
}

/// How many direct links a note has, in five steps.
public enum GraphReach: Int, Sendable, CaseIterable {
    case none, one, few, many, hub
    public var label: String { switch self { case .none: return "0 links"; case .one: return "1"; case .few: return "2\u{2013}3"; case .many: return "4\u{2013}7"; case .hub: return "8 or more" } }
    public init(links: Int) { self = links <= 0 ? .none : links == 1 ? .one : links <= 3 ? .few : links <= 7 ? .many : .hub }
}

/// Which notes to draw, by whether they link to another note.
public enum GraphFilter: String, Sendable, CaseIterable { case all, linked, isolated }

/// Everything the graph page needs to know about the shape of the graph. Worked out once when the graph loads, never while drawing.
public struct GraphAnalytics: Sendable {
    /// A note whose own links reach into more than one cluster or folder.
    public struct Bridge: Sendable, Equatable { public let node: Int, clusters: Int, groups: Int, score: Double }
    /// The notes to light up. Core is what was picked and what it touches; near is the context around it. The rest is dimmed.
    public struct Spotlight: Sendable, Equatable { public var core: Set<Int>, near: Set<Int> }

    /// Largest first. A cluster is known by its place in this list.
    public let clusters: [[Int]]
    public let clusterOf: [Int?]
    /// Neighbours by a link that exists, and by a suggestion or a rule.
    public let direct: [[Int]], related: [[Int]]
    /// Direct links to other notes. Tags and missing pages do not count.
    public let links: [Int]
    /// Links plus a part of every suggestion, used for the size of a dot.
    public let weight: [Float]
    public let hubs: [Int], bridges: [Bridge], isolated: [Int]
    /// The few hubs that get a halo.
    public let topHubs: Set<Int>
    /// Every node, most connected first. Decides which names are drawn.
    public let order: [Int]
    public let ages: [GraphAge?]

    public init(_ g: GraphData, now: Date = Date()) {
        let n = g.nodes.count, isNote = g.nodes.map { $0.kind == .note || $0.kind == .transcript }
        var direct = [[Int]](repeating: [], count: n), related = direct, links = [Int](repeating: 0, count: n), weight = [Float](repeating: 0, count: n)
        for e in g.edges {
            if e.suggested { related[e.a].append(e.b); related[e.b].append(e.a); weight[e.a] += 0.35; weight[e.b] += 0.35 }
            else { direct[e.a].append(e.b); direct[e.b].append(e.a); weight[e.a] += 1; weight[e.b] += 1; if isNote[e.b] { links[e.a] += 1 }; if isNote[e.a] { links[e.b] += 1 } }
        }
        let order = (0..<n).sorted { (weight[$0], links[$0], $1) > (weight[$1], links[$1], $0) }
        for i in 0..<n { direct[i].sort { (weight[$0], $1) > (weight[$1], $0) }; related[i].sort { (weight[$0], $1) > (weight[$1], $0) } }

        let clusters = g.clusters(); var of = [Int?](repeating: nil, count: n)
        for (k, c) in clusters.enumerated() { for i in c { of[i] = k } }

        let hubs = (0..<n).filter { isNote[$0] && links[$0] >= 2 }.sorted { (links[$0], weight[$0], $1) > (links[$1], weight[$1], $0) }
        /// 0 when every link goes to one place, close to 1 when they are spread evenly over many.
        func spread(_ v: [Int]) -> Double { guard !v.isEmpty else { return 0 }; let c = Dictionary(v.map { ($0, 1) }, uniquingKeysWith: +), t = Double(v.count); return 1 - c.values.reduce(0) { $0 + pow(Double($1) / t, 2) } }
        let names = Dictionary(uniqueKeysWithValues: Set(g.nodes.map(\.group)).sorted().enumerated().map { ($1, $0) }), group = g.nodes.map { names[$0.group]! }
        bridges = (0..<n).compactMap { i -> Bridge? in
            guard isNote[i], links[i] >= 2 else { return nil }
            let near = direct[i].filter { isNote[$0] }, c = near.compactMap { of[$0] } + (of[i].map { [$0] } ?? []), f = near.map { group[$0] } + [group[i]], cs = Set(c).count, fs = Set(f).count
            guard cs > 1 || fs > 1 else { return nil }
            return Bridge(node: i, clusters: cs, groups: fs, score: (spread(c) * 2 + spread(f)) * log2(1 + Double(links[i])))
        }.sorted { ($0.clusters > 1 ? 1 : 0, $0.score, $1.node) > ($1.clusters > 1 ? 1 : 0, $1.score, $0.node) }
        isolated = (0..<n).filter { isNote[$0] && links[$0] == 0 }
        topHubs = Set(hubs.prefix(min(10, max(3, n / 25))).filter { links[$0] >= 3 })
        ages = g.nodes.map { $0.updated.map { GraphAge($0, now: now) } }
        self.clusters = clusters; clusterOf = of; self.direct = direct; self.related = related; self.links = links; self.weight = weight; self.hubs = hubs; self.order = order
    }

    /// The most linked note of a cluster names it.
    public func head(_ cluster: Int) -> Int? { guard clusters.indices.contains(cluster) else { return nil }; return clusters[cluster].min { (-weight[$0], $0) < (-weight[$1], $1) } }

    public func passes(_ i: Int, _ f: GraphFilter, _ g: GraphData) -> Bool {
        let note = g.nodes[i].kind == .note || g.nodes[i].kind == .transcript
        switch f { case .all: return true; case .linked: return !note || links[i] > 0; case .isolated: return note && links[i] == 0 }
    }

    /// A picked note lights itself and everything one step away. A cluster lights its notes, with their neighbours outside it as context.
    public func spotlight(selected: Int?, cluster: Int?) -> Spotlight? {
        let members = cluster.flatMap { clusters.indices.contains($0) ? Set(clusters[$0]) : nil }
        if let s = selected, direct.indices.contains(s) { let core = Set([s] + direct[s] + related[s]); return Spotlight(core: core, near: (members ?? []).subtracting(core)) }
        guard let members else { return nil }
        return Spotlight(core: members, near: Set(members.flatMap { direct[$0] + related[$0] }).subtracting(members))
    }
}

/// What the Connected panel says about the picked note.
public struct ConnectedState: Sendable, Equatable {
    /// Why a note is offered although no link exists.
    public enum Reason: Sendable, Equatable { case rule(String), suggested, meaning, words
        public var label: String { switch self { case .rule: return "Rule connection"; case .suggested: return "Suggested"; case .meaning: return "Close in meaning"; case .words: return "Similar words" } } }
    public struct Hint: Sendable, Equatable, Identifiable { public var id: Int { node }; public let node: Int, reason: Reason; public init(node: Int, reason: Reason) { self.node = node; self.reason = reason } }
    public let selected: Int?, direct: [Int], hints: [Hint]
    /// Said when there is no direct link to list.
    public var message: String? { selected == nil ? "Nothing selected" : direct.isEmpty ? "No direct links" : nil }

    /// similar: notes that a search found for this one. They come after rule connections and suggestions.
    public init(_ g: GraphData, _ a: GraphAnalytics, selected: Int?, similar: [Hint] = [], limit: Int = 8) {
        guard let s = selected, g.nodes.indices.contains(s) else { self.selected = nil; direct = []; hints = []; return }
        self.selected = s; direct = a.direct[s]
        var seen = Set(a.direct[s] + [s]), l: [Hint] = []
        let mine = g.edges.filter { $0.suggested && ($0.a == s || $0.b == s) }
        for e in mine { if let t = e.tie { let o = e.a == s ? e.b : e.a; if seen.insert(o).inserted { l.append(Hint(node: o, reason: .rule(t.id))) } } }
        for e in mine where e.tie == nil { let o = e.a == s ? e.b : e.a; if seen.insert(o).inserted { l.append(Hint(node: o, reason: .suggested)) } }
        for h in similar where g.nodes.indices.contains(h.node) && seen.insert(h.node).inserted { l.append(h) }
        hints = Array(l.prefix(limit))
    }
}
