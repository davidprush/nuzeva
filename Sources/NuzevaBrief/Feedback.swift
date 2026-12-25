import Foundation
import NuzevaCore

/// What a piece of feedback is about. The names are NuzeHub's.
public enum BriefAspect: String, Codable, Sendable, CaseIterable {
    case freshness, sources, markets, topics, other
    public var label: String { switch self { case .freshness: return "Freshness"; case .sources: return "Sources"; case .markets: return "Markets"; case .topics: return "Topic weight"; case .other: return "Other" } }
}
public enum BriefVerdict: String, Codable, Sendable { case up, down }

/// One recorded preference about a brief. A desk record, so the Primary passes it to every Mac.
public struct BriefFeedback: DeskItem {
    public static let kind = "brief-feedback"
    /// As many as NuzeHub kept.
    public static let keep = 40
    public var id: String, at: Date, briefAt: Date?, task: String, aspect: BriefAspect, verdict: BriefVerdict, note: String, prompt: String, output: String
    /// Set when the feedback was about one section.
    public var section: String?
    public init(id: String = ULID.make(), at: Date = Date(), briefAt: Date? = nil, task: String = "brief", aspect: BriefAspect, verdict: BriefVerdict, note: String = "", prompt: String = "", output: String = "", section: String? = nil) {
        self.id = id; self.at = at; self.briefAt = briefAt; self.task = task; self.aspect = aspect; self.verdict = verdict; self.note = String(note.trimmed.prefix(1000)); self.prompt = String(prompt.prefix(500)); self.output = output; self.section = section
    }
    public static func newestFirst(_ l: [BriefFeedback]) -> [BriefFeedback] { l.sorted { ($0.at, $0.id) > ($1.at, $1.id) } }
}

/// Standing guidance: one text that goes with every written brief.
public struct BriefGuidance: DeskItem {
    public static let kind = "brief-guidance"
    public var id = "main", text = ""
    public init(text: String = "") { self.text = String(text.prefix(1000)) }
}

public enum BriefGuidanceText {
    /// How many entries shape the next brief.
    public static let used = 12
    /// The lines added to the model's instructions, or an empty text when there is nothing to say.
    public static func build(_ feedback: [BriefFeedback], standing: String = "") -> String {
        let recent = BriefFeedback.newestFirst(feedback).prefix(used), s = standing.trimmed; var out: [String] = []
        if !s.isEmpty { out.append("Standing guidance from this reader: \(oneLine(s))") }
        if !recent.isEmpty {
            out.append("Preferences this reader recorded about how you use current data. Follow them on the next answer.")
            for f in recent {
                let d = f.note.trimmed.isEmpty ? (f.verdict == .up ? "The last answer used current data well." : "The last answer misused or ignored current data.") : oneLine(f.note)
                out.append("- \(f.verdict == .up ? "Do more of this" : "Do less of this") (\(f.aspect.rawValue)): \(d)")
            }
        }
        return out.joined(separator: "\n")
    }
    static func oneLine(_ s: String) -> String { s.replacing(pattern: #"\s+"#, with: " ").trimmed }
}

/// One JSON object per line, in the three shapes NuzeHub wrote: sft, preference and dpo.
public enum BriefExport {
    public static func jsonl(_ feedback: [BriefFeedback]) throws -> String {
        let l = BriefFeedback.newestFirst(feedback), ups = l.filter { $0.verdict == .up }
        func row(_ f: BriefFeedback, _ x: [String: JSON]) -> JSON {
            var o: [String: JSON] = ["task": .string(f.task), "aspect": .string(f.aspect.rawValue), "prompt": .string(f.prompt), "note": .string(f.note), "at": .string(Clock.iso(f.at))]
            for (k, v) in x { o[k] = v }; return .object(o)
        }
        var out = l.map { row($0, ["type": .string($0.verdict == .up ? "sft" : "preference"), "rating": .string($0.verdict.rawValue), "completion": .string($0.output)]) }
        for r in l where r.verdict == .down {
            guard let c = ups.first(where: { $0.task == r.task && $0.prompt == r.prompt }) ?? ups.first(where: { $0.task == r.task }) else { continue }
            out.append(row(r, ["type": .string("dpo"), "same_prompt": .bool(c.prompt == r.prompt), "chosen": .string(c.output), "rejected": .string(r.output)]))
        }
        return try out.map { String(decoding: try Coding.encoder.encode($0), as: UTF8.self) }.joined(separator: "\n") + (out.isEmpty ? "" : "\n")
    }
}
