import Foundation
import NuzevaCore
import NuzevaBrain
import NuzevaLibrary

/// Phrase, AND / OR / NOT and field queries, as on NuzeHub's Advanced search.
public indirect enum YTTQuery: Sendable, Equatable {
    case term(String, field: String?)
    case phrase(String, field: String?)
    case and(YTTQuery, YTTQuery), or(YTTQuery, YTTQuery), not(YTTQuery)

    enum Tok: Equatable { case word(String), phrase(String), and, or, not, lparen, rparen }

    static func tokenize(_ s: String) -> [Tok] {
        var out: [Tok] = [], cur = "", quoted = false, inQuote = false
        func flush() { if !cur.isEmpty || quoted { if quoted { out.append(.phrase(cur.lowercased())) } else { switch cur.uppercased() { case "AND", "&&": out.append(.and); case "OR", "||": out.append(.or); case "NOT", "-": out.append(.not); default: out.append(.word(cur.lowercased())) } } }; cur = ""; quoted = false }
        for ch in s {
            if ch == "\"" { if inQuote { inQuote = false; quoted = true; flush() } else { flush(); inQuote = true; quoted = true }; continue }
            if inQuote { cur.append(ch); continue }
            if ch == "(" { flush(); out.append(.lparen); continue }
            if ch == ")" { flush(); out.append(.rparen); continue }
            if ch.isWhitespace { flush(); continue }
            if ch == "-", cur.isEmpty { out.append(.not); continue }
            cur.append(ch)
        }
        if inQuote { quoted = true }; flush()
        return out
    }

    static let fields: Set<String> = ["title", "channel", "text", "transcript", "tag", "tags"]

    public static func parse(_ s: String) -> YTTQuery? {
        var t = tokenize(s), i = 0
        func primary() -> YTTQuery? {
            guard i < t.count else { return nil }
            switch t[i] {
            case .lparen: i += 1; let e = orExpr(); if i < t.count, t[i] == .rparen { i += 1 }; return e
            case .phrase(let p): i += 1; return .phrase(p, field: nil)
            case .word(let w):
                i += 1
                if w.hasSuffix(":"), fields.contains(String(w.dropLast())), i < t.count {
                    let f = String(w.dropLast())
                    if case .phrase(let p) = t[i] { i += 1; return .phrase(p, field: f) }
                    if case .word(let v) = t[i] { i += 1; return .term(v, field: f) }
                    return .term("", field: f)
                }
                if let c = w.firstIndex(of: ":"), fields.contains(String(w[..<c])) { return .term(String(w[w.index(after: c)...]), field: String(w[..<c])) }
                return .term(w, field: nil)
            default: i += 1; return nil
            }
        }
        func notExpr() -> YTTQuery? { guard i < t.count else { return nil }; if t[i] == .not { i += 1; return notExpr().map { .not($0) } }; return primary() }
        func andExpr() -> YTTQuery? {
            var l = notExpr()
            while i < t.count, t[i] != .or, t[i] != .rparen {
                if t[i] == .and { i += 1 }
                guard let r = notExpr() else { break }
                l = l.map { .and($0, r) } ?? r
            }
            return l
        }
        func orExpr() -> YTTQuery? {
            var l = andExpr()
            while i < t.count, t[i] == .or { i += 1; guard let r = andExpr() else { break }; l = l.map { .or($0, r) } ?? r }
            return l
        }
        let q = orExpr()
        _ = t.count
        return q
    }

    public struct Haystack: Sendable { public var title: String, transcript: String, channel: String, tags: [String] }

    public func matches(_ h: Haystack) -> Bool {
        func has(_ needle: String, _ field: String?) -> Bool {
            guard !needle.isEmpty else { return true }
            let f = field ?? ""
            let places: [String] = f == "title" ? [h.title] : f == "channel" ? [h.channel] : ["text", "transcript"].contains(f) ? [h.transcript] : ["tag", "tags"].contains(f) ? h.tags : [h.title, h.transcript, h.channel] + h.tags
            return places.contains { $0.lowercased().contains(needle) }
        }
        switch self {
        case .term(let w, let f): return has(w, f)
        case .phrase(let p, let f): return has(p, f)
        case .and(let a, let b): return a.matches(h) && b.matches(h)
        case .or(let a, let b): return a.matches(h) || b.matches(h)
        case .not(let a): return !a.matches(h)
        }
    }
    /// Words to look for in the transcript lines, for jumping to the first hit.
    public var positives: [String] {
        switch self {
        case .term(let w, let f): return ["channel", "tag", "tags"].contains(f ?? "") ? [] : [w]
        case .phrase(let p, let f): return ["channel", "tag", "tags"].contains(f ?? "") ? [] : [p]
        case .and(let a, let b), .or(let a, let b): return a.positives + b.positives
        case .not: return []
        }
    }
}

public struct YTTHit: Sendable, Identifiable, Equatable {
    public var id: String { item.path }
    public var item: YTTItem
    /// Index of the first line that matches, if a line does.
    public var line: Int?
    public var snippet: String
    public var score: Int
}

public enum YTTSearch {
    public static func seconds(_ duration: String) -> Int { duration.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 } }

    /// Reads every transcript note into a list item. The note text is read once by the caller.
    public static func item(note n: Note, text: String, lines: Int) -> YTTItem {
        let f = FrontMatter(text), parts = n.path.split(separator: "/")
        let folder = parts.count > 1 ? String(parts[parts.count - 2]) : "Other"
        let d = f.string("duration") ?? ""
        let lang = f.string("language") ?? f.string("transcript_language") ?? ""
        return YTTItem(path: n.path, title: n.title, channel: f.string("channel") ?? folder, videoID: f.string("video_id") ?? "", published: f.string("published") ?? "", durationS: seconds(d), duration: d,
                       source: f.string("transcript_source") ?? "", language: lang, tags: n.tags, playlist: f.string("playlist_id") ?? "", origin: f.string("ytt_origin") ?? "", added: n.created, lines: lines)
    }

    public static func run(_ items: [(YTTItem, Transcript)], filters: YTTFilters) -> [YTTHit] {
        let q = filters.query.trimmed.isEmpty ? nil : YTTQuery.parse(filters.query)
        let words = q?.positives ?? []
        var hits: [YTTHit] = []
        for (it, t) in items {
            if !filters.channel.isEmpty, it.channel != filters.channel { continue }
            let day = it.published.isEmpty ? Clock.day(it.added) : it.published
            if !filters.dateFrom.isEmpty, day < filters.dateFrom { continue }
            if !filters.dateTo.isEmpty, day > filters.dateTo { continue }
            if let a = filters.durationMinS, it.durationS < a { continue }
            if let b = filters.durationMaxS, it.durationS > b { continue }
            if !filters.source.isEmpty, !it.source.lowercased().contains(filters.source.trimmed.lowercased()) { continue }
            if !filters.language.isEmpty, !it.language.isEmpty, !it.language.lowercased().hasPrefix(filters.language.trimmed.lowercased()) { continue }
            if !filters.language.isEmpty, it.language.isEmpty { continue }
            if !filters.tags.isEmpty, !filters.tags.allSatisfy({ tag in it.tags.contains(tag.lowercased().replacingOccurrences(of: "#", with: "")) }) { continue }
            let text = t.lines.map(\.text).joined(separator: "\n")
            let h = YTTQuery.Haystack(title: it.title, transcript: text, channel: it.channel, tags: it.tags)
            if let q, !q.matches(h) { continue }
            let line = words.isEmpty ? nil : t.lines.first { l in words.contains { l.text.lowercased().contains($0) } }?.id
            let score = words.reduce(0) { s, w in s + (it.title.lowercased().contains(w) ? 5 : 0) + t.lines.filter { $0.text.lowercased().contains(w) }.count }
            let snippet = line.flatMap { i in t.lines.first { $0.id == i }?.text } ?? t.lines.first?.text ?? ""
            hits.append(YTTHit(item: it, line: line, snippet: snippet, score: score))
        }
        if filters.sort == "relevance", !words.isEmpty { return hits.sorted { ($0.score, $0.item.published) > ($1.score, $1.item.published) } }
        return hits.sorted { ($0.item.published.isEmpty ? Clock.day($0.item.added) : $0.item.published, $0.item.title) > ($1.item.published.isEmpty ? Clock.day($1.item.added) : $1.item.published, $1.item.title) }
    }
}

public enum YTTInbox {
    public static let all = "all", oneOff = "one-off"

    /// Sources rail: All, One-off, then followed channels and playlists, then channels seen only in notes.
    public static func rail(_ items: [YTTItem], sources: [YTTSource]) -> (all: YTTRailEntry, oneOff: YTTRailEntry?, channels: [YTTRailEntry], playlists: [YTTRailEntry]) {
        var channels: [YTTRailEntry] = [], playlists: [YTTRailEntry] = []
        for s in sources.sorted(by: { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) {
            if s.isPlaylist { playlists.append(YTTRailEntry(key: "playlist:\(s.key)", label: s.title, count: items.filter { $0.playlist == s.key }.count, paused: s.paused, scope: "playlist")) }
            else { channels.append(YTTRailEntry(key: "channel:\(s.title)", label: s.title, count: items.filter { $0.channel == s.title }.count, paused: s.paused, scope: "channel")) }
        }
        let known = Set(channels.map(\.label))
        for c in Set(items.map(\.channel)).subtracting(known).sorted() { channels.append(YTTRailEntry(key: "channel:\(c)", label: c, count: items.filter { $0.channel == c }.count, paused: false, scope: "channel")) }
        let one = items.filter(\.isOneOff)
        return (YTTRailEntry(key: all, label: "All", count: items.count, paused: false, scope: "all"), one.isEmpty ? nil : YTTRailEntry(key: oneOff, label: "One-off", count: one.count, paused: false, scope: "one-off"), channels, playlists)
    }

    public static func scope(_ items: [YTTItem], _ key: String) -> [YTTItem] {
        let l: [YTTItem]
        if key == all || key.isEmpty { l = items }
        else if key == oneOff { l = items.filter(\.isOneOff) }
        else if key.hasPrefix("channel:") { let c = String(key.dropFirst(8)); l = items.filter { $0.channel == c } }
        else if key.hasPrefix("playlist:") { let p = String(key.dropFirst(9)); l = items.filter { $0.playlist == p } }
        else { l = items }
        return l.sorted { ($0.published.isEmpty ? Clock.day($0.added) : $0.published, $0.title) > ($1.published.isEmpty ? Clock.day($1.added) : $1.published, $1.title) }
    }
}
