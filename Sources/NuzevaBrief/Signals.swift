import Foundation
import NuzevaCore

/// A story as the brief sees it. The News list keeps its own order.
public struct BriefCandidate: Sendable, Equatable {
    public var id: String, title: String, summary: String, score: Double, published: Date?, outlets: Int
    public init(id: String, title: String, summary: String = "", score: Double, published: Date? = nil, outlets: Int = 1) { self.id = id; self.title = title; self.summary = summary; self.score = score; self.published = published; self.outlets = outlets }
}

/// Turns feedback into small, fixed changes to the brief's story choice. No model is involved.
public struct BriefFeedbackSignals: Sendable, Equatable {
    /// No feedback can move a story by more than this, so topic weights stay in charge.
    public static let cap = 3.0
    public private(set) var words: [String: Double] = [:]
    /// Hours of news the brief looks at, or nil for no change.
    public private(set) var hours: Double?
    public private(set) var preferShared = false
    public private(set) var used = 0

    public init(_ feedback: [BriefFeedback]) {
        let l = BriefFeedback.newestFirst(feedback).prefix(BriefGuidanceText.used); used = l.count
        for f in l where f.aspect == .topics && f.section == nil { for (w, v) in Self.read(f.note, f.verdict) { words[w, default: 0] += v } }
        words = words.mapValues { max(-1.5, min(1.5, $0)) }.filter { $0.value != 0 }
        func net(_ a: BriefAspect) -> Int { l.filter { $0.aspect == a }.reduce(0) { $0 + ($1.verdict == .up ? 1 : -1) } }
        if net(.freshness) < 0 { hours = 24 }
        preferShared = net(.sources) < 0
    }
    static let plain: Set<String> = Set("about again also and are brief briefs but can coverage data did does enough every fewer first for from give good had has have headlines include into items just keep less like many more most much need news not nothing often only other please really reports seems should show some stories story such than that the their them then there these they thing things this those too topic topics use used very want was were well what when which with without would you your".split(separator: " ").map(String.init))
    static func stem(_ w: String) -> String { w.count > 4 && w.hasSuffix("ies") ? String(w.dropLast(3)) + "y" : w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w }
    static func tokens(_ s: String) -> [String] { s.lowercased().matches(#"[\p{L}][\p{L}\p{N}'’+-]{2,}"#).map { $0[0] } }
    /// "Too much football, more climate" lowers one and raises the other, whichever button was pressed.
    static func read(_ note: String, _ v: BriefVerdict) -> [String: Double] {
        var out: [String: Double] = [:]
        for part in note.lowercased().replacing(pattern: #"\b(but|and more|and less|and fewer)\b"#, with: ". $1").components(separatedBy: CharacterSet(charactersIn: ".,;:!?\n")) {
            func has(_ p: String) -> Bool { part.range(of: "\\b(\(p))\\b", options: .regularExpression) != nil }
            let up = has("not enough|too few|too little|missing|missed|ignored|more|want"), down = !has("not enough|too few|too little") && has("less|fewer|too much|too many|stop|no|without")
            let s = up && !down ? 1.0 : down ? -1.0 : v == .up ? 1.0 : -1.0
            for w in Set(tokens(part).filter { !plain.contains($0) }.map(stem)) { out[w, default: 0] += s }
        }
        return out
    }
    /// How far one story moves, within the cap.
    public func nudge(_ c: BriefCandidate) -> Double {
        var n = 0.0
        if !words.isEmpty { for w in Set(Self.tokens("\(c.title) \(c.summary)").map(Self.stem)) { n += words[w] ?? 0 } }
        if preferShared, c.outlets > 1 { n += 1 }
        return max(-Self.cap, min(Self.cap, n))
    }
    /// The brief's order. Without feedback it is the order that came in. A window that would leave fewer than three stories is not used.
    public func pick(_ l: [BriefCandidate], now: Date = Date()) -> [String] {
        guard used > 0 else { return l.map(\.id) }; var l = l
        if let hours { let f = l.filter { $0.published.map { now.timeIntervalSince($0) <= hours * 3600 } ?? false }; if f.count >= 3 { l = f } }
        return l.enumerated().map { (i: $0.offset, id: $0.element.id, s: $0.element.score + nudge($0.element)) }.sorted { $0.s != $1.s ? $0.s > $1.s : $0.i < $1.i }.map(\.id)
    }
}
