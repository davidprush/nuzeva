import Foundation
import NuzevaCore

public struct RankedStory: Sendable, Identifiable, Equatable { public var id: String { story.url }; public var story: Story, score: Double, hits: [String], taste: Double, alsoFrom: [String]
    /// A friendlier 0 to 100 figure for lists. The order is always by the raw score.
    public var percent: Int { Int((100 * (1 - exp(-max(0, score) / 9))).rounded()) } }

/// NuzeHub's ranking: topic weights, boosted and blocked words, freshness and what you liked. No model is involved.
public enum Ranker {
    static let stop: Set<String> = Set("about after again also amid and are been before being but can could did does for from had has have her his how into its just more most new not now off one our out over said say says she than that the their them then there they this was were what when where which while who will with would you your".split(separator: " ").map(String.init))
    static func host(_ u: String) -> String { (URL(string: u)?.host ?? "").lowercased().replacing(pattern: "^www\\.", with: "") }
    static func tokens(_ s: String) -> Set<String> { Set(s.lowercased().matches("[a-z][a-z0-9'+-]{3,}").map { $0[0] }).subtracting(stop) }
    static func stem(_ w: String) -> String { w.count > 4 && w.hasSuffix("ies") ? String(w.dropLast(3)) + "y" : w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w }
    static func titleKey(_ t: String) -> Set<String> {
        Set(t.lowercased().replacing(pattern: "['’]s\\b", with: "").matches("[a-z0-9][a-z0-9+]*").map { $0[0] }.filter { ($0.count >= 3 || ["ai", "uk", "us", "eu", "un"].contains($0)) && !stop.contains($0) }.map(stem))
    }
    static func names(_ t: String) -> Set<String> { Set(t.replacing(pattern: "['’]s\\b", with: "").split { !$0.isLetter && !$0.isNumber }.dropFirst().filter { $0.first!.isUppercase && $0.count > 1 && $0.dropFirst().first!.isLowercase }.map { stem($0.lowercased()) }) }
    static func canonical(_ u: String) -> String {
        guard var c = URLComponents(string: u) else { return u.lowercased() }
        let q = (c.queryItems ?? []).filter { $0.name.range(of: "^(utm_|fbclid|gclid|mc_|cmpid|cmp$|ito$|smid|ref$|ref_src|guccounter|taid|partner|ns_|at_)", options: [.regularExpression, .caseInsensitive]) == nil }.sorted { $0.name < $1.name }
        c.queryItems = q.isEmpty ? nil : q; c.fragment = nil
        return (c.host ?? "").lowercased().replacing(pattern: "^(www|m|amp|mobile)\\.", with: "") + c.path.replacing(pattern: "(/amp)?/*$", with: "") + (c.query.map { "?" + $0 } ?? "")
    }

    public static func rank(_ stories: [Story], topics: [Topic], prefs: DeskPrefs, votes: [StoryVote], hours: Double?, now: Date = Date()) -> [RankedStory] {
        let blocks = (prefs.blockWords + prefs.concerns).map { $0.lowercased() }.filter { !$0.isEmpty }
        let hosts = prefs.blockedHosts.map { $0.lowercased().replacing(pattern: "^www\\.", with: "") }.filter { !$0.isEmpty }
        var liked: [String: Int] = [:], disliked: [String: Int] = [:]
        for v in votes { for t in tokens("\(v.title) \(v.summary)") { if v.vote > 0 { liked[t, default: 0] += 1 } else { disliked[t, default: 0] += 1 } } }
        let mine = Dictionary(votes.map { ($0.id, $0) }) { a, _ in a }
        let topicWords = topics.map { t in (t, t.name.lowercased().split(separator: " ").map(String.init).filter { $0.count > 2 }) }.filter { !$0.1.isEmpty }
        var out: [RankedStory] = []
        for s in stories {
            let h = host(s.url), blob = "\(s.title) \(s.summary)".lowercased()
            if hosts.contains(where: { h == $0 || h.hasSuffix("." + $0) }) || blocks.contains(where: blob.contains) { continue }
            if let hours { guard let p = s.published, now.timeIntervalSince(p) <= hours * 3600 else { continue } }
            var score = 1.0, hits: [String] = []
            for (t, words) in topicWords { let m = words.filter(blob.contains).count; if m > 0 { score += min(10, max(0, t.weight)) * Double(m) / Double(words.count); hits.append(t.name) } }
            for k in prefs.boostWords where !k.isEmpty && blob.contains(k.lowercased()) { score += 2; hits.append(k) }
            if let p = s.published { let age = now.timeIntervalSince(p) / 3600; if age < 12 { score += 0.6 }; score += max(0, 1.5 - age / 16) }
            var taste = 0.0
            if !votes.isEmpty {
                let own = mine[s.url].map { tokens("\($0.title) \($0.summary)") } ?? []; var up = 0, down = 0, hit = 0
                for t in tokens(blob) {
                    var l = liked[t] ?? 0, d = disliked[t] ?? 0
                    if own.contains(t) { if mine[s.url]!.vote > 0 { l = max(0, l - 1) } else { d = max(0, d - 1) } }
                    if l + d > 0 { hit += 1; up += l; down += d }
                }
                if hit > 0 { taste = max(-6, min(6, Double(up - down) / Double(hit) * 2.5)) }
                if let v = mine[s.url] { taste += v.vote > 0 ? 1 : -8 }
            }
            out.append(RankedStory(story: s, score: score + taste, hits: Array(NSOrderedSet(array: hits)) as! [String], taste: taste, alsoFrom: []))
        }
        out.sort { $0.score != $1.score ? $0.score > $1.score : ($0.story.published ?? .distantPast) > ($1.story.published ?? .distantPast) }
        return dedupe(out)
    }

    /// The same story from several outlets becomes one row that lists the others.
    static func dedupe(_ list: [RankedStory]) -> [RankedStory] {
        struct Key { let canon: String, words: Set<String>, names: Set<String>, at: Date? }
        var kept: [RankedStory] = [], keys: [Key] = [], byCanon: [String: Int] = [:], byWord: [String: [Int]] = [:]
        for r in list {
            let k = Key(canon: canonical(r.story.url), words: titleKey(r.story.title), names: names(r.story.title), at: r.story.published)
            var twin = byCanon[k.canon]
            if twin == nil, k.words.count >= 3 {
                var shared: [Int: Int] = [:]; for w in k.words { for i in byWord[w] ?? [] { shared[i, default: 0] += 1 } }
                twin = shared.filter { i, n in
                    let o = keys[i]
                    guard o.words.count >= 3, Double(2 * n) / Double(k.words.count + o.words.count) >= 0.6 else { return false }
                    if let a = k.at, let b = o.at, abs(a.timeIntervalSince(b)) > 72 * 3600 { return false }
                    return k.names.subtracting(o.words).isEmpty || o.names.subtracting(k.words).isEmpty
                }.keys.min()
            }
            if let t = twin { let n = r.story.source; if n != kept[t].story.source, !kept[t].alsoFrom.contains(n) { kept[t].alsoFrom.append(n) }; continue }
            byCanon[k.canon] = kept.count; for w in k.words { byWord[w, default: []].append(kept.count) }
            kept.append(r); keys.append(k)
        }
        return kept
    }

    static let breaking = ["breaking", "earthquake", "tsunami", "explosion", "evacuat", "attack", "ceasefire", "emergency", "killed", "crash", "wildfire", "hurricane"]
    public static func isBreaking(_ s: Story, now: Date = Date()) -> Bool { guard let p = s.published, now.timeIntervalSince(p) < 3 * 3600 else { return false }; let t = s.title.lowercased(); return breaking.contains(where: t.contains) }
}

public enum BriefBuilder {
    /// A plain brief made from counts and titles. It is labeled as assembled by the app, not written by a model.
    public static func plain(top: [RankedStory], hazards: [String], quotes: [String], tasks: [String], notes: [String], name: String, now: Date = Date()) -> Brief {
        let hour = Calendar.current.component(.hour, from: now)
        var s = (hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening") + (name.isEmpty ? "." : ", \(name).")
        if let t = top.first { s += " The top story is \u{201C}\(t.story.title)\u{201D} from \(t.story.source)." }
        s += hazards.isEmpty ? " No major natural hazards are listed right now." : " \(hazards.count) natural hazard\(hazards.count == 1 ? " is" : "s are") worth a look, led by \(hazards[0])."
        if !tasks.isEmpty { s += " You have \(tasks.count) open task\(tasks.count == 1 ? "" : "s")." }
        return Brief(at: now, text: s, origin: "app", sections: [.init(title: "Top stories", items: top.prefix(5).map { "\($0.story.title) (\($0.story.source))" }), .init(title: "Natural hazards", items: hazards), .init(title: "Watchlist", items: quotes), .init(title: "Still open tasks", items: tasks), .init(title: "From your notes", items: notes)])
    }
}
