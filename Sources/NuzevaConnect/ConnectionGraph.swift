import Foundation
import NuzevaCore

/// One rule that found one pair, with the words that show it.
public struct RuleHit: Sendable, Equatable { public var rule: String, name: String, type: RuleType, strength: Double, shared: [String] }
public struct CandidateEdge: Sendable, Equatable, Identifiable {
    public var id: String { a + "\u{1}" + b }
    public var a: String, b: String, score: Double, relation: Relation, hits: [RuleHit], evidence: [EvidenceSpan]
}
public enum Relation: String, Codable, Sendable, CaseIterable {
    case supports, contradicts, causes, follows, sameEntity = "same-entity", pattern
    public var label: String { switch self { case .supports: return "Supports"; case .contradicts: return "Contradicts"; case .causes: return "Causes"; case .follows: return "Follows"; case .sameEntity: return "Same subject"; case .pattern: return "Pattern" } }
}

/// Finds pairs with the enabled rules. The same items and rules always give the same answer, and no model is involved.
public struct ConnectionGraph: Sendable {
    public private(set) var edges: [CandidateEdge] = []
    public let items: [String: BrainItem]
    static let maxEdges = 1500

    struct Pair: Hashable { let a: Int, b: Int; init(_ x: Int, _ y: Int) { a = min(x, y); b = max(x, y) } }

    /// close: pairs that are near by meaning, from the search index, when it exists.
    public init(_ list: [BrainItem], _ f: [String: CandidateIndex.Features], rules all: [ConnectionRule], close: [(String, String, Double)] = [], now: Date = Date(), cancelled: () -> Bool = { false }) throws {
        let l = list.filter { f[$0.id] != nil }.sorted { $0.id < $1.id }, n = l.count, at = Dictionary(uniqueKeysWithValues: l.enumerated().map { ($1.id, $0) }), feat = l.map { f[$0.id]! }
        items = Dictionary(uniqueKeysWithValues: l.map { ($0.id, $0) })
        let rules = all.filter { $0.enabled && $0.weight > 0 }.sorted { ($1.priority, $0.id) < ($0.priority, $1.id) }
        guard n > 1, !rules.isEmpty else { return }
        func stopIfCancelled() throws { if cancelled() { throw CancellationError() } }

        // Who has what. Something found almost everywhere connects nothing.
        let hub = max(6, n / 20)
        func post(_ g: (Int) -> any Sequence<String>) -> [String: [Int]] { var p: [String: [Int]] = [:]; for i in 0..<n { for k in g(i) { p[k, default: []].append(i) } }; return p.filter { $0.value.count > 1 } }
        let names = post { feat[$0].names }, terms = post { feat[$0].terms }
        /// 1 for something only two items share, less for each further one.
        func rare(_ df: Int) -> Double { df > hub ? 0.1 : df <= 2 ? 1 : max(0.25, 1 - log(Double(df) / 2) / log(Double(max(4, hub)))) }
        func pairs(_ p: [String: [Int]], _ cap: Int) throws -> [Pair: [String]] {
            var o: [Pair: [String]] = [:]
            for k in p.keys.sorted() { let v = p[k]!; if v.count > cap { continue }; try stopIfCancelled(); for x in v.indices { for y in v.indices where y > x { o[Pair(v[x], v[y]), default: []].append(k) } } }
            return o
        }
        var byName = try pairs(names, min(hub, 40)), byTerm = try pairs(terms, min(hub, 25))
        for k in byName.keys { byName[k] = feat[k.a].names.intersection(feat[k.b].names).sorted { (names[$0]!.count, -$0.count, $0) < (names[$1]!.count, -$1.count, $1) } }
        byTerm = byTerm.filter { $0.value.count >= 3 }
        func nameStrength(_ s: [String]) -> Double { 1 - s.prefix(8).reduce(1.0) { $0 * (1 - 0.55 * rare(names[$1]!.count)) } }
        func termStrength(_ s: [String]) -> Double { min(1, s.reduce(0.0) { $0 + rare(terms[$1]!.count) } / 8) }

        let direct: (Pair) -> Bool = { p in l[p.a].links.contains(l[p.b].id) || l[p.b].links.contains(l[p.a].id) }
        var found: [Pair: [RuleHit]] = [:], relation: [Pair: Relation] = [:], proof: [Pair: [EvidenceSpan]] = [:]
        let split = Cache(l)
        let base = Set(byName.keys).union(byTerm.keys).sorted { ($0.a, $0.b) < ($1.a, $1.b) }

        let told: (Int) -> Bool = { l[$0].kind == .news || l[$0].kind == .brief }
        for r in rules {
            try stopIfCancelled()
            let inside = l.map { r.scope.holds($0, now: now) }
            func hit(_ p: Pair, _ s: Double, _ shared: [String], _ rel: Relation? = nil, _ e: [EvidenceSpan]? = nil) {
                // Items that are linked already need no hint, unless they disagree.
                // Two stories about one event say nothing about your Brain, and a brief only repeats the news. A rule set to News alone still pairs them.
                guard inside[p.a], inside[p.b], s >= r.minStrength, rel == .contradicts || !direct(p), !(told(p.a) && told(p.b)) || r.scope.kinds == [.news] else { return }
                found[p, default: []].append(RuleHit(rule: r.id, name: r.name, type: r.type, strength: min(1, s), shared: Array(shared.prefix(6))))
                if let rel, relation[p] == nil || rel == .contradicts { relation[p] = rel; if let e { proof[p] = e } }
            }
            switch r.type {
            case .sharedNames: for p in byName.keys { hit(p, nameStrength(byName[p]!), byName[p]!.map { feat[p.a].shown[$0] ?? $0 }, .sameEntity) }
            case .sharedTopics: for p in byTerm.keys { hit(p, termStrength(byTerm[p]!), byTerm[p]!) }
            case .sharedTags:
                let structural: Set<String> = ["transcript", "youtube", "capture", "brief", "brief-section", "wikipedia", "excerpt", "news", "daily", "note"], tags = post { i in l[i].tags.filter { !structural.contains($0) } }
                let common = n > 8 ? max(3, n / 4) : n
                for (p, s) in try pairs(tags, min(common, 60)) { hit(p, 1 - pow(0.55, Double(s.count)), s.map { "#" + $0 }) }
            case .closeInTime:
                for p in base { let d = abs(l[p.a].date.timeIntervalSince(l[p.b].date)) / 86400; if d <= Double(r.days) { hit(p, 0.7 * (1 - d / Double(r.days + 1)) * max(0.6, max(byName[p].map(nameStrength) ?? 0, byTerm[p].map(termStrength) ?? 0)), [d < 1 ? "same day" : "\(Int(d.rounded())) days apart"], .follows) } }
            case .closeInMeaning: for (x, y, s) in close { if let a = at[x], let b = at[y], a != b { hit(Pair(a, b), s, [String(format: "%.2f close", s)]) } }
            case .linkGap:
                var near: [String: [Int]] = [:]; for i in 0..<n { for k in l[i].links { near[k, default: []].append(i) } }
                for (p, s) in try pairs(near, 30) { hit(p, 1 - pow(0.62, Double(s.count)), s.map { items[$0]?.title ?? $0 }) }
            case .crossKind: for p in base where l[p.a].kind != l[p.b].kind { hit(p, 0.9 * max(byName[p].map(nameStrength) ?? 0, byTerm[p].map(termStrength) ?? 0), [l[p.a].kind.label, l[p.b].kind.label]) }
            case .stance: for p in base { if let s = byName[p], let c = Stance.compare(split.sentences(p.a), split.sentences(p.b), names: s.prefix(6).map { $0 }) { hit(p, c.strength, [c.why], c.relation, [EvidenceSpan(item: l[p.a].id, quote: c.a), EvidenceSpan(item: l[p.b].id, quote: c.b)]) } }
            case .customLens:
                let lens = Lens(r.text); guard !lens.isEmpty else { continue }
                for p in base {
                    if lens.kinds.count > 1 { guard l[p.a].kind != l[p.b].kind, lens.kinds.contains(l[p.a].kind), lens.kinds.contains(l[p.b].kind) else { continue } } else if let k = lens.kinds.first { guard l[p.a].kind == k || l[p.b].kind == k else { continue } }
                    let both = lens.words.filter { split.words(p.a).contains($0) && split.words(p.b).contains($0) }; if !lens.words.isEmpty, both.isEmpty { continue }
                    hit(p, min(1, 0.5 + 0.12 * Double(both.count) + 0.2 * max(byName[p].map(nameStrength) ?? 0, byTerm[p].map(termStrength) ?? 0)), both.isEmpty ? [r.name] : both)
                }
            }
        }

        let byID = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, $0) })
        func score(_ p: Pair, _ h: [RuleHit]) -> Double {
            var sum = 0.0, w = 0.0; for x in h { let r = byID[x.rule]!, k = r.weight * (0.75 + Double(r.priority) / 400); sum += k * x.strength; w += k }
            return min(1, sum / max(w, 0.001) + 0.06 * Double(min(4, h.count - 1)) + (l[p.a].kind != l[p.b].kind ? 0.05 : 0))
        }
        let best = found.map { (p: $0.key, h: $0.value, s: score($0.key, $0.value)) }.sorted { $0.s != $1.s ? $0.s > $1.s : ($0.p.a, $0.p.b) < ($1.p.a, $1.p.b) }.prefix(Self.maxEdges)
        for x in best {
            try stopIfCancelled(); let a = l[x.p.a], b = l[x.p.b]; var e = proof[x.p] ?? []
            if e.isEmpty {
                let look = (byName[x.p] ?? []).prefix(4).map { $0 } + (byTerm[x.p] ?? []).prefix(8)
                e = [(a, x.p.a), (b, x.p.b)].compactMap { i, k in split.best(k, look).map { EvidenceSpan(item: i.id, quote: $0) } }
            }
            edges.append(CandidateEdge(a: a.id, b: b.id, score: x.s, relation: relation[x.p] ?? .pattern, hits: x.h, evidence: e))
        }
    }

    /// Sentences and words of an item, worked out once.
    private final class Cache {
        let l: [BrainItem]; private var s: [Int: [String]] = [:], w: [Int: Set<String>] = [:]
        init(_ l: [BrainItem]) { self.l = l }
        func sentences(_ i: Int) -> [String] { if let x = s[i] { return x }; let x = Quotes.sentences(l[i].text); s[i] = x; return x }
        func words(_ i: Int) -> Set<String> { if let x = w[i] { return x }; let x = Set(Extract.words(l[i].title + " " + l[i].text)); w[i] = x; return x }
        /// The sentence that has most of what is looked for, word for word.
        func best(_ i: Int, _ look: [String]) -> String? {
            var top: (Int, String)?
            for x in sentences(i) where x.count >= 12 && x.split(separator: " ").count >= 3 { let t = x.lowercased(), n = look.reduce(0) { $0 + (t.contains($1) ? 1 : 0) }; if n > top?.0 ?? -1 { top = (n, x) } }
            return top.map { t in Quotes.short(t.1, around: look.first { t.1.lowercased().contains($0) }) }
        }
    }

    // MARK: Groups
    /// Groups of items that belong together, strongest first. Each has 2 to 40 items.
    public func clusters(limit: Int = 20) -> [ConnectionCluster] {
        let ids = Set(edges.flatMap { [$0.a, $0.b] }).sorted(), at = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        var next: [[(Int, Double)]] = Array(repeating: [], count: ids.count), label = Array(ids.indices)
        for e in edges { let a = at[e.a]!, b = at[e.b]!; next[a].append((b, e.score)); next[b].append((a, e.score)) }
        for _ in 0..<20 {
            var moved = false
            for i in ids.indices {
                var c: [Int: Double] = [:]; for (j, w) in next[i] { c[label[j], default: 0] += w }
                guard let b = c.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }) else { continue }
                if b.key != label[i], b.value > (c[label[i]] ?? 0) + 1e-9 { label[i] = b.key; moved = true }
            }
            if !moved { break }
        }
        var out: [ConnectionCluster] = []
        for g in Dictionary(grouping: ids.indices, by: { label[$0] }).values {
            var rest = g.sorted { a, b in let x = next[a].reduce(0) { $0 + $1.1 }, y = next[b].reduce(0) { $0 + $1.1 }; return x != y ? x > y : a < b }
            while rest.count > 1 {
                let part = Set(rest.prefix(40).map { ids[$0] }); rest.removeFirst(min(40, rest.count))
                let e = edges.filter { part.contains($0.a) && part.contains($0.b) }; if e.isEmpty { continue }
                let used = Set(e.flatMap { [$0.a, $0.b] }), kinds = Set(used.compactMap { items[$0]?.kind }).count
                out.append(ConnectionCluster(items: used.sorted(), edges: e, score: e.prefix(6).reduce(0) { $0 + $1.score } / Double(min(6, e.count)) + 0.05 * Double(min(4, e.count)) + 0.05 * Double(kinds - 1)))
            }
        }
        return Array(out.sorted { $0.score != $1.score ? $0.score > $1.score : $0.items[0] < $1.items[0] }.prefix(limit))
    }
}
public struct ConnectionCluster: Sendable, Equatable { public var items: [String], edges: [CandidateEdge], score: Double }

/// Reads a rule written in plain language: the kinds it names and the words that matter.
struct Lens {
    var kinds: Set<BrainKind> = [], words: [String] = []
    static let generic: Set<String> = Set("find where when claim claims contradict contradicts contradicted contradiction confirm confirms confirmed later earlier show connect connects connected connection connections between look compare mention mentions mentioned same different item items anything something topic topics idea ideas link links linked relate related".split(separator: " ").map { Extract.stem(String($0)) })
    static let kindWords: [(String, BrainKind)] = [("transcript", .transcript), ("video", .transcript), ("brief", .brief), ("wikipedia", .wikipedia), ("encyclopedia", .wikipedia), ("capture", .capture), ("news", .news), ("headline", .news), ("note", .note)]
    init(_ s: String) {
        let t = s.lowercased(); for (w, k) in Self.kindWords where t.range(of: "\\b\(w)s?\\b", options: .regularExpression) != nil { kinds.insert(k) }
        var seen: Set<String> = []; words = Extract.words(s).filter { w in !Self.generic.contains(w) && !Self.kindWords.contains { Extract.stem($0.0) == w } && seen.insert(w).inserted }
    }
    var isEmpty: Bool { kinds.isEmpty && words.isEmpty }
}

/// Looks for two sentences about the same thing that disagree. It only suggests: a reader or a model decides.
enum Stance {
    static let denies = #"\b(den(?:y|ies|ied)|false|untrue|incorrect|wrong|disput(?:e|es|ed)|refut(?:e|es|ed)|debunk(?:s|ed)?|contrary|no evidence|not true|never|isn['’]t|wasn['’]t|did not|didn['’]t|is not|was not|no longer|will not|won['’]t)\b"#
    static let confirms = #"\b(confirm(?:s|ed)?|verif(?:y|ies|ied)|proves?|proven|agrees?|agreed|corroborat(?:e|es|ed))\b"#
    static func has(_ s: String, _ p: String) -> Bool { s.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
    /// "3 metres" gives ("metre", "3"). Years and dates are left out.
    static func numbers(_ s: String) -> [String: String] {
        var o: [String: String] = [:]
        for m in s.lowercased().matches(#"(?<![\p{L}\d.,-])(\d[\d,]*(?:\.\d+)?)\s?(%|percent|\p{L}{3,})"#) { let u = m[2] == "%" ? "percent" : Extract.stem(m[2]); if Extract.calendar.contains(u) || Extract.stop.contains(u) { continue }; o[u] = m[1].replacingOccurrences(of: ",", with: "") }
        return o
    }
    static func compare(_ a: [String], _ b: [String], names: [String]) -> (relation: Relation, strength: Double, a: String, b: String, why: String)? {
        var best: (relation: Relation, strength: Double, a: String, b: String, why: String)?
        func offer(_ r: Relation, _ s: Double, _ x: String, _ y: String, _ w: String) { if s > best?.strength ?? 0 { best = (r, s, Quotes.short(x), Quotes.short(y), w) } }
        func usable(_ s: String) -> Bool { s.count >= 12 && s.count <= 260 && s.split(separator: " ").count >= 3 }
        for n in names {
            let xs = a.filter { usable($0) && $0.lowercased().contains(n) }.prefix(12), ys = b.filter { usable($0) && $0.lowercased().contains(n) }.prefix(12)
            for x in xs { for y in ys {
                // The two sentences must share more than the name, or they are about different things.
                let common = Set(Extract.words(x)).intersection(Extract.words(y)).subtracting(Extract.words(n)).count; guard common > 0 else { continue }
                let more = min(0.2, 0.07 * Double(common - 1)), nx = numbers(x), ny = numbers(y)
                if let u = nx.keys.filter({ ny[$0] != nil && ny[$0] != nx[$0] }).min() { offer(.contradicts, 0.62 + more, x, y, "\(nx[u]!) against \(ny[u]!) \(u)") }
                if has(x, denies) != has(y, denies), common > 1 { offer(.contradicts, 0.55 + more, x, y, "one denies it") }
                if has(x, confirms) || has(y, confirms), !has(x, denies), !has(y, denies), common > 1 { offer(.supports, 0.52 + more, x, y, "one confirms it") }
            } }
        }
        return best
    }
}
