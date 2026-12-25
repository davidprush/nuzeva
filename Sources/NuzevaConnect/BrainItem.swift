import Foundation
import NuzevaCore
import NuzevaBrain

public enum BrainKind: String, Codable, Sendable, CaseIterable {
    case note, transcript, brief, wikipedia, capture, news
    public var label: String { switch self { case .note: return "Notes"; case .transcript: return "Transcripts"; case .brief: return "Briefs"; case .wikipedia: return "Wikipedia"; case .capture: return "Captures"; case .news: return "News" } }
}

/// One thing the connection finder may read, whatever it was before.
public struct BrainItem: Sendable, Identifiable, Equatable {
    /// The note's path in the vault, or the story's web address.
    public var id: String, kind: BrainKind, title: String, date: Date, tags: [String], text: String, sha: String, folder: String
    /// Items this one is linked with already, in either direction.
    public var links: [String] = []
    public init(id: String, kind: BrainKind, title: String, date: Date, tags: [String] = [], text: String, sha: String = "", folder: String = "", links: [String] = []) {
        self.id = id; self.kind = kind; self.title = title; self.date = date; self.tags = tags; self.text = text; self.sha = sha.isEmpty ? Hash.sha256(Data((title + "\n" + text).utf8)) : sha; self.folder = folder; self.links = links
    }
}

/// The one list of everything that can be connected. Secret notes never enter it, whether they are unlocked or not.
public enum BrainItems {
    public static let insights = "30 Resources/Brain Insights"
    static let limit = 200_000
    /// extra: news from the desk, already as items.
    public static func make(_ index: BrainIndex, extra: [BrainItem] = []) -> [BrainItem] {
        // Templates are not knowledge, and saved insights are left out so a conclusion cannot prove itself.
        let notes = index.notes.values.filter { $0.privacy != .secret && !$0.path.hasPrefix("Templates/") && !$0.path.hasPrefix(insights + "/") }.sorted { $0.path < $1.path }, ids = Set(notes.map(\.path))
        var out = notes.map { n in BrainItem(id: n.path, kind: kind(n), title: n.title, date: n.created, tags: n.tags, text: text(n), sha: n.sha, folder: n.folder, links: index.neighbours(n.path).filter { $0 != n.path && ids.contains($0) }) }
        var seen = Set(notes.compactMap(\.url)); for x in extra where seen.insert(x.id).inserted { out.append(x) }
        return out
    }
    public static func kind(_ n: Note) -> BrainKind {
        if n.isTranscript { return .transcript }
        if n.path.hasPrefix("30 Resources/Briefs/") || n.tags.contains("brief") { return .brief }
        if n.path.hasPrefix("30 Resources/Wikipedia Notes/") || n.tags.contains("wikipedia") { return .wikipedia }
        if n.tags.contains("capture") { return .capture }
        return n.tags.contains("news") ? .news : .note
    }
    /// The words as they are read: one line for each line of the note, without marks, time stamps or link addresses.
    static func text(_ n: Note) -> String {
        n.body.components(separatedBy: "\n").map { Markdown.plain($0).replacing(pattern: #"^\d\d:\d\d:\d\d\s+"#, with: "") }.filter { !$0.isEmpty && $0 != "---" }.joined(separator: "\n").clip(limit)
    }
}
extension String { func clip(_ n: Int) -> String { utf8.count <= n ? self : String(prefix(n)) } }

/// Exact words from one item.
public struct EvidenceSpan: Codable, Sendable, Equatable, Hashable { public var item: String, quote: String; public init(item: String, quote: String) { self.item = item; self.quote = quote } }

public enum Quotes {
    /// Line breaks and runs of spaces count as one space. Everything else must match.
    public static func normal(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    /// A quote counts only when it says something and is in the text word for word.
    public static func holds(_ quote: String, in text: String) -> Bool {
        let q = normal(quote); guard q.count >= 12, q.split(separator: " ").count >= 3 else { return false }
        return whole(q, normal(text))
    }
    private static func whole(_ q: String, _ t: String) -> Bool {
        var at = t.startIndex
        while let r = t.range(of: q, options: .literal, range: at..<t.endIndex) {
            // Not in the middle of a word: "in the ark" is not a quote from "in the arkose".
            let a = r.lowerBound == t.startIndex || !(t[t.index(before: r.lowerBound)].isLetter && q.first!.isLetter), b = r.upperBound == t.endIndex || !(t[r.upperBound].isLetter && q.last!.isLetter)
            if a && b { return true }; at = t.index(after: r.lowerBound)
        }
        return false
    }
    /// The sentences of a text, each short enough to show.
    static func sentences(_ t: String) -> [String] {
        t.components(separatedBy: "\n").flatMap { line -> [String] in
            var out: [String] = [], s = line.startIndex
            for r in line.ranges(of: #/[.!?]["”’)]?\s+(?=[\p{Lu}\p{N}"“‘(])/#) { out.append(String(line[s..<r.upperBound]).trimmed); s = r.upperBound }
            out.append(String(line[s...]).trimmed); return out.filter { !$0.isEmpty }
        }
    }
    /// At most n characters, ending at a whole word, still word for word.
    static func short(_ s: String, _ n: Int = 260, around word: String? = nil) -> String {
        guard s.count > n else { return s }
        let w = s.split(separator: " ", omittingEmptySubsequences: true).map(String.init); var from = 0
        if let word, let i = w.firstIndex(where: { $0.localizedCaseInsensitiveContains(word) }) { from = max(0, i - 12) }
        var out = "", i = from; while i < w.count, out.count + w[i].count + 1 <= n { out += (out.isEmpty ? "" : " ") + w[i]; i += 1 }; return out
    }
}
