import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaFeeds
import NuzevaBrief

/// Keeping a brief, and learning from what you say about it.
extension Engine {
    /// How many entries shape the next brief.
    public var briefShapedBy: Int { min(BriefGuidanceText.used, briefFeedback.count) }
    /// The brief's stories: the News ranking with small, capped changes from feedback. The News list itself is not changed.
    func briefStories() -> [RankedStory] {
        let s = BriefFeedbackSignals(briefFeedback); guard s.used > 0 else { return ranked }
        let by = Dictionary(ranked.map { ($0.id, $0) }) { a, _ in a }
        return s.pick(ranked.map { BriefCandidate(id: $0.id, title: $0.story.title, summary: $0.story.summary, score: $0.score, published: $0.story.published, outlets: 1 + $0.alsoFrom.count) }).compactMap { by[$0] }
    }
    static let briefSystem = "You write a short morning brief in plain English. Use only the facts given. Do not add anything else. Four or five sentences. No lists, no headings."
    var briefInstructions: String { let g = BriefGuidanceText.build(briefFeedback, standing: briefGuidance.text); return g.isEmpty ? Self.briefSystem : Self.briefSystem + "\n\n" + g }

    // MARK: Brain
    public func briefNote(_ b: Brief) -> String? { noteCalled(BriefNote.title(b)) }
    public func briefNote(_ b: Brief, section s: Brief.Section) -> String? { noteCalled(BriefNote.title(b, section: s)) }
    private func noteCalled(_ t: String) -> String? { let p = BriefNote.path(VaultRules.fileName(t)); return index.notes[p] != nil ? p : index.notes.values.filter { $0.title == t && $0.tags.contains("brief") }.map(\.path).min() }
    @discardableResult public func saveBrief(_ b: Brief) throws -> String { try keepBrief(BriefNote.title(b), BriefNote.text(b)) }
    @discardableResult public func saveBrief(_ b: Brief, section s: Brief.Section) throws -> String { try keepBrief(BriefNote.title(b, section: s), BriefNote.text(b, section: s, linked: briefNote(b) != nil)) }
    private func keepBrief(_ title: String, _ text: String) throws -> String { if let p = noteCalled(title) { return p }; let s = try need(), p = BriefNote.path(VaultRules.fileName(title)); return s.vault.exists(p) ? p : try save(text, to: p, expected: nil) }

    // MARK: Feedback
    @discardableResult public func recordBriefFeedback(_ aspect: BriefAspect, _ verdict: BriefVerdict, note: String = "", section: String? = nil) throws -> BriefFeedback {
        let s = try need(); guard let b = brief else { throw NuzevaError("There is no brief to give feedback on yet.") }
        let f = BriefFeedback(briefAt: b.at, aspect: aspect, verdict: verdict, note: note, prompt: BriefNote.facts(b), output: b.text, section: section); try s.desk.put(f)
        for old in BriefFeedback.newestFirst(s.desk.all(BriefFeedback.self)).dropFirst(BriefFeedback.keep) { try s.desk.delete(BriefFeedback.self, old.id) }
        loadDesk(BriefFeedback.kind); return f
    }
    public func removeBriefFeedback(_ f: BriefFeedback) { delete(f) }
    public func setBriefGuidance(_ t: String) { put(BriefGuidance(text: t.trimmed)) }
}
