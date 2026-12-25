import Foundation
import NuzevaCore

/// What a rule looks for.
public enum RuleType: String, Codable, Sendable, CaseIterable {
    case sharedNames, sharedTags, sharedTopics, closeInTime, closeInMeaning, linkGap, stance, crossKind, customLens
    public var label: String {
        switch self { case .sharedNames: return "Shared people and places"; case .sharedTags: return "Shared tags"; case .sharedTopics: return "Shared topics"; case .closeInTime: return "Close in time"; case .closeInMeaning: return "Close in meaning"; case .linkGap: return "Missing link"; case .stance: return "Agrees or contradicts"; case .crossKind: return "Across kinds"; case .customLens: return "Your rule" }
    }
    public var help: String {
        switch self {
        case .sharedNames: return "Both name the same person, group or place. Names that are everywhere count for little."
        case .sharedTags: return "Both carry the same tag, unless most items carry it."
        case .sharedTopics: return "Both use the same uncommon words."
        case .closeInTime: return "Dated within a few days of each other, and they share a name or a topic."
        case .closeInMeaning: return "Close by meaning. Needs the meaning index from Settings, Models."
        case .linkGap: return "Both link to the same notes but not to each other."
        case .stance: return "Both speak of the same thing, and one denies it or gives another number."
        case .crossKind: return "They come from different kinds, such as a transcript and a note."
        case .customLens: return "Written by you in plain language."
        }
    }
}
/// Limits a rule to part of the Brain. Empty means everything.
public struct RuleScope: Codable, Sendable, Equatable {
    public var kinds: [BrainKind] = [], folders: [String] = [], tags: [String] = [], days = 0
    public init(kinds: [BrainKind] = [], folders: [String] = [], tags: [String] = [], days: Int = 0) { self.kinds = kinds; self.folders = folders; self.tags = tags; self.days = days }
    public func holds(_ i: BrainItem, now: Date = Date()) -> Bool {
        (kinds.isEmpty || kinds.contains(i.kind)) && (folders.isEmpty || folders.contains { i.id.lowercased().hasPrefix($0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/") }) && (tags.isEmpty || !Set(tags.map { $0.lowercased() }).isDisjoint(with: i.tags)) && (days <= 0 || now.timeIntervalSince(i.date) <= Double(days) * 86400)
    }
    public var isEverything: Bool { self == RuleScope() }
}

/// One rule. A desk record, so the Primary passes it to every Mac.
public struct ConnectionRule: DeskItem {
    public static let kind = "connection-rule"
    public var id: String, name: String, type: RuleType, enabled: Bool
    /// 1 to 100. Higher runs first and counts for a little more.
    public var priority: Int
    /// 0 to 2.
    public var weight: Double
    /// 0 to 1. Matches weaker than this are dropped.
    public var minStrength: Double
    public var scope: RuleScope
    /// Days for "Close in time".
    public var days: Int
    /// The plain-language text of a rule you wrote.
    public var text: String
    public init(id: String = ULID.make(), name: String = "", type: RuleType, enabled: Bool = true, priority: Int = 50, weight: Double = 1, minStrength: Double = 0.4, scope: RuleScope = RuleScope(), days: Int = 3, text: String = "") {
        self.id = id; self.name = name.isEmpty ? type.label : name; self.type = type; self.enabled = enabled; self.priority = min(100, max(1, priority)); self.weight = min(2, max(0, weight)); self.minStrength = min(1, max(0, minStrength)); self.scope = scope; self.days = max(1, days); self.text = text
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), t = try c.decode(RuleType.self, forKey: .type)
        self.init(id: try c.decode(String.self, forKey: .id), name: (try? c.decode(String.self, forKey: .name)) ?? "", type: t, enabled: (try? c.decode(Bool.self, forKey: .enabled)) ?? true, priority: (try? c.decode(Int.self, forKey: .priority)) ?? 50, weight: (try? c.decode(Double.self, forKey: .weight)) ?? 1, minStrength: (try? c.decode(Double.self, forKey: .minStrength)) ?? 0.4, scope: (try? c.decode(RuleScope.self, forKey: .scope)) ?? RuleScope(), days: (try? c.decode(Int.self, forKey: .days)) ?? 3, text: (try? c.decode(String.self, forKey: .text)) ?? "")
    }
    public var isBuiltIn: Bool { id.hasPrefix("rule-") }
}

public enum ConnectionRules {
    public static let builtIn: [ConnectionRule] = [
        ConnectionRule(id: "rule-names", type: .sharedNames, priority: 90, weight: 1.2, minStrength: 0.4),
        ConnectionRule(id: "rule-stance", type: .stance, priority: 85, weight: 1.2, minStrength: 0.5),
        ConnectionRule(id: "rule-topics", type: .sharedTopics, priority: 80, weight: 1, minStrength: 0.35),
        ConnectionRule(id: "rule-kinds", type: .crossKind, priority: 70, weight: 0.8, minStrength: 0.35),
        ConnectionRule(id: "rule-gap", type: .linkGap, priority: 60, weight: 0.9, minStrength: 0.5),
        ConnectionRule(id: "rule-meaning", type: .closeInMeaning, priority: 50, weight: 1, minStrength: 0.6),
        ConnectionRule(id: "rule-time", type: .closeInTime, priority: 40, weight: 0.5, minStrength: 0.2),
        ConnectionRule(id: "rule-tags", type: .sharedTags, priority: 30, weight: 0.6, minStrength: 0.4)
    ]
    /// The built-in rules with your changes, and the rules you wrote, highest priority first. Only changes are stored.
    public static func merged(_ stored: [ConnectionRule]) -> [ConnectionRule] {
        let s = Dictionary(stored.map { ($0.id, $0) }) { a, _ in a }, known = Set(builtIn.map(\.id))
        return (builtIn.map { s[$0.id] ?? $0 } + stored.filter { !known.contains($0.id) }).sorted { ($1.priority, $0.id) < ($0.priority, $1.id) }
    }
    /// The rules whose priority changes when one moves up or down a place.
    public static func move(_ id: String, up: Bool, in l: [ConnectionRule]) -> [ConnectionRule] {
        guard let i = l.firstIndex(where: { $0.id == id }), l.indices.contains(up ? i - 1 : i + 1) else { return [] }
        var o = l; o.swapAt(i, up ? i - 1 : i + 1); var p = l.map(\.priority)
        for k in p.indices.dropFirst() { p[k] = min(p[k], p[k - 1] - 1) }
        // No room left between them: spread them out again.
        if (p.last ?? 1) < 1 { p = p.indices.map { max(1, 100 - $0 * 99 / max(1, p.count)) } }
        return zip(o, p).compactMap { r, n in var r = r; guard r.priority != n else { return nil }; r.priority = n; return r }
    }
}
