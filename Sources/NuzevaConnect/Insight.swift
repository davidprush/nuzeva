import Foundation
import NuzevaCore
import NuzevaBrain

/// A connection worth keeping in view. A desk record until you save it to the Brain.
public struct Insight: DeskItem {
    public static let kind = "brain-insight"
    public struct Item: Codable, Sendable, Equatable, Identifiable { public var id: String, kind: BrainKind, title: String; public init(id: String, kind: BrainKind, title: String) { self.id = id; self.kind = kind; self.title = title } }
    public enum Status: String, Codable, Sendable { case new, saved, dismissed }
    public var id: String, title: String, conclusion: String, why: String, relation: Relation, confidence: Double, rules: [String], items: [Item], evidence: [EvidenceSpan], status: Status, created: Date
    /// "rules" when no model was used, otherwise "mlx:" and the model.
    public var origin: String, notePath: String
    public init(title: String, conclusion: String, why: String = "", relation: Relation, confidence: Double, rules: [String] = [], items: [Item], evidence: [EvidenceSpan], status: Status = .new, created: Date = Date(), origin: String, notePath: String = "") {
        self.title = title; self.conclusion = conclusion; self.why = why; self.relation = relation; self.confidence = min(1, max(0, confidence)); self.rules = rules; self.items = items; self.evidence = evidence; self.status = status; self.created = created; self.origin = origin; self.notePath = notePath
        id = Self.key(items.map(\.id), relation, conclusion, byModel: origin != "rules")
    }
    public var byModel: Bool { origin != "rules" }
    /// The same finding gets the same id on every Mac and every run, so one you dismissed does not come back.
    static func key(_ ids: [String], _ r: Relation, _ c: String, byModel: Bool) -> String { String(Hash.sha256(Data((ids.sorted().joined(separator: "\n") + "\n" + (byModel ? r.rawValue + "\n" + Insights.words(c).sorted().joined(separator: " ") : "rules")).utf8)).prefix(24)) }
}

public enum Insights {
    public static let keep = 60
    static func words(_ s: String) -> Set<String> { Set(Extract.words(s)) }
    static func alike(_ a: Insight, _ b: Insight) -> Bool {
        let x = Set(a.items.map(\.id)), y = Set(b.items.map(\.id)); guard !x.isDisjoint(with: y) else { return false }
        let p = words(a.conclusion), q = words(b.conclusion), u = p.union(q).count; return u > 0 && Double(p.intersection(q).count) / Double(u) >= 0.6
    }
    /// Joins findings that say the same thing, then puts the best first.
    public static func merge(_ l: [Insight]) -> [Insight] {
        var out: [Insight] = []
        for i in l.sorted(by: { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.id < $1.id }) {
            if let k = out.firstIndex(where: { $0.id == i.id || $0.byModel == i.byModel && alike($0, i) }) {
                var o = out[k]; for x in i.items where !o.items.contains(where: { $0.id == x.id }) { o.items.append(x) }; for e in i.evidence where !o.evidence.contains(e) { o.evidence.append(e) }; for r in i.rules where !o.rules.contains(r) { o.rules.append(r) }; o.confidence = min(1, o.confidence + 0.03); out[k] = o
            } else { out.append(i) }
        }
        return out.sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.id < $1.id }
    }
    /// What to store after a run: new findings, without those you dismissed or saved already. Also the old, untouched ones to remove.
    public static func settle(_ found: [Insight], stored: [Insight]) -> (put: [Insight], drop: [Insight]) {
        let known = Dictionary(stored.map { ($0.id, $0) }) { a, _ in a }, kept = stored.filter { $0.status != .new }
        let put = found.filter { f in known[f.id].map { $0.status == .new } ?? !kept.contains { $0.byModel == f.byModel && Set($0.items.map(\.id)) == Set(f.items.map(\.id)) && alike($0, f) } }.prefix(keep), ids = Set(put.map(\.id))
        return (Array(put), stored.filter { $0.status == .new && !ids.contains($0.id) })
    }
    /// Findings that quote something that may no longer be read, such as a note made secret since.
    public static func unreadable(_ stored: [Insight], secret: Set<String>) -> [Insight] { stored.filter { i in i.items.contains { secret.contains($0.id) } || i.evidence.contains { secret.contains($0.item) } } }

    /// One finding for each strong pair, in plain words, with the rule that found it.
    public static func fromRules(_ c: ConnectionCluster, _ items: [String: BrainItem], perCluster: Int = 3, now: Date = Date()) -> [Insight] {
        c.edges.prefix(perCluster).compactMap { e in
            guard let a = items[e.a], let b = items[e.b] else { return nil }
            func shared(_ t: RuleType) -> [String] { e.hits.first { $0.type == t }?.shared ?? [] }
            let n = shared(.sharedNames), t = shared(.sharedTopics), g = shared(.sharedTags), k = shared(.linkGap)
            let what: String
            if let s = e.hits.first(where: { $0.type == .stance }) { what = e.relation == .contradicts ? "They may disagree about \(n.first ?? "the same thing"): \(s.shared.first ?? "")." : "One may confirm the other about \(n.first ?? "the same thing")." }
            else if !n.isEmpty { what = "Both mention \(list(n.prefix(3)))." }
            else if !t.isEmpty { what = "Both are about \(list(t.prefix(4)))." }
            else if !k.isEmpty { what = "Both link to \(list(k.prefix(3))), but not to each other." }
            else if !g.isEmpty { what = "Both are tagged \(list(g.prefix(3)))." }
            else { what = "\(e.hits.first?.name ?? "A rule") matched them." }
            return Insight(title: "\(a.title.clipped(60)) and \(b.title.clipped(60))", conclusion: what, why: "Found by " + e.hits.map { "\($0.name) (\(Int(($0.strength * 100).rounded()))%)" }.joined(separator: ", ") + ".", relation: e.relation, confidence: e.score, rules: e.hits.map(\.rule), items: [a, b].map { .init(id: $0.id, kind: $0.kind, title: $0.title) }, evidence: e.evidence, created: now, origin: "rules")
        }
    }
    static func list(_ l: some Collection<String>) -> String { let a = Array(l); return a.count < 2 ? a.first ?? "" : a.dropLast().joined(separator: ", ") + " and " + a.last! }

    // MARK: Notes
    public static let folder = BrainItems.insights
    static func link(_ i: Insight.Item) -> String {
        if i.id.hasPrefix("http") { return "[\(i.title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")"))](\(i.id))" }
        return "[[\((i.id as NSString).deletingPathExtension)|\(i.title.replacing(pattern: #"[\[\]|]"#, with: " "))]]"
    }
    /// A saved finding as a note that links to what it cites.
    public static func note(_ i: Insight, now: Date = Date()) -> String {
        let by = i.byModel ? "Written by \(i.origin.hasPrefix("mlx:") ? String(i.origin.dropFirst(4)) : i.origin). Every quote was checked word for word against its source." : "Found without a model."
        let quotes = i.evidence.compactMap { e in i.items.first { $0.id == e.item }.map { "> \(Quotes.normal(e.quote))\n\nFrom \(link($0))\n" } }.joined(separator: "\n")
        let body = "# \(i.title)\n\n\(i.conclusion)\n" + (i.why.isEmpty ? "" : "\n**Why:** \(i.why)\n") + "\n**Relation:** \(i.relation.label). **Confidence:** \(Int((i.confidence * 100).rounded()))%.\n\n## Evidence\n\n\(quotes)\n## Sources\n\n" + i.items.map { "- \(link($0))" }.joined(separator: "\n") + "\n\n*\(by)*\n"
        return NoteEdit.compose(title: i.title, body: body, para: "resources", tags: ["insight"], source: "brain-insight", extra: [("insight_id", i.id), ("relation", i.relation.rawValue), ("confidence", String(format: "%.2f", i.confidence))], now: now)
    }
}
