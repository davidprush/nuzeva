import Foundation
import NuzevaCore
import NuzevaBrain

/// Prepares an article's stored text for the note reader: headings, links to other articles, and notes made from it.
public enum WikiText {
    public static let scheme = "nuzeva-wiki"
    public static let license = "CC BY-SA 4.0"
    public static let folder = "30 Resources/Wikipedia Notes"
    static let base = "https://en.wikipedia.org/wiki/"
    /// [label](address "title"), where the address may hold one level of brackets, as in Mercury_(planet).
    static let link = #"(!?)\[((?:[^\[\]]|\[[^\[\]]*\])*)\]\(<?((?:[^()\s<>]|\([^()\s]*\))+)>?(?:\s+"[^"]*")?\)"#
    static let namespaces: Set<String> = ["file", "image", "category", "special", "help", "template", "portal", "talk", "user", "wikipedia", "module", "media", "draft"]

    /// The article an address points at, or nil when it is not a Wikipedia article.
    public static func title(from address: String) -> String? {
        var s = address
        if let m = s.matches(#"^(?:https?:)?//([a-z-]+)\.(?:m\.)?wikipedia\.org/wiki/(.+)$"#, options: .caseInsensitive).first { guard ["en", "www"].contains(m[1].lowercased()) else { return nil }; s = m[2] }
        else if s.hasPrefix("/wiki/") { s = String(s.dropFirst(6)) } else if s.hasPrefix("./") { s = String(s.dropFirst(2)) }
        // A bare name, as in "Sea_ice", is a page beside this one.
        else if s.hasPrefix("#") || s.hasPrefix("/") || s.contains("://") || s.range(of: "^(mailto|tel|data|file|javascript|nuzeva[a-z-]*):", options: [.regularExpression, .caseInsensitive]) != nil { return nil }
        return clean(s)
    }
    static func clean(_ raw: String) -> String? {
        var s = raw.components(separatedBy: "#").first ?? ""; s = s.components(separatedBy: "?").first ?? s
        s = (s.removingPercentEncoding ?? s).replacingOccurrences(of: "_", with: " ").trimmed
        guard !s.isEmpty else { return nil }
        if let c = s.firstIndex(of: ":"), namespaces.contains(s[..<c].lowercased()) { return nil }
        return s
    }
    static func address(_ title: String) -> String { base + (title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))) ?? title) }
    static func inner(_ title: String) -> String { "\(scheme):\(title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }

    /// Rewrites every link. The closure gets the title of the article it points at.
    private static func relink(_ s: String, _ to: (String) -> String) -> String {
        guard s.contains("[") else { return s }
        var out = "", at = 0; let ns = s as NSString
        guard let re = try? NSRegularExpression(pattern: #"!?\[\[([^\]\|]+)(?:\|([^\]]+))?\]\]|"# + link) else { return s }
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            func g(_ i: Int) -> String { let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r) }
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at)); at = m.range.location + m.range.length
            if !g(1).isEmpty { let shown = g(2).isEmpty ? g(1) : g(2); out += clean(g(1)).map { "[\(shown)](\(to($0)))" } ?? shown }
            else if g(3).isEmpty, let t = title(from: g(5)) { out += "[\(g(4))](\(to(t)))" }
            else { out += ns.substring(with: m.range) }
        }
        return out + ns.substring(from: at)
    }
    /// Markdown for the reader. "== Heading ==" lines become headings and links to other articles open inside Nuzeva.
    public static func normalise(_ text: String) -> String { relink(headings(text), inner) }
    /// Markdown for a note. Links to other articles become full web addresses, so a note never points at pages that do not exist.
    public static func forNote(_ text: String) -> String { relink(headings(text), address) }
    static func headings(_ text: String) -> String {
        let s = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard s.range(of: #"(?m)^==+[^=\n].*?==+[ \t]*$"#, options: .regularExpression) != nil else { return s }
        // A plain extract: one line is one paragraph.
        return s.components(separatedBy: "\n").map { l in
            if let h = l.matches(#"^\s*(=+)\s*(.+?)\s*=+\s*$"#).first { return "\n" + String(repeating: "#", count: min(6, h[1].count)) + " " + h[2] + "\n" }
            return l.trimmed.isEmpty || l.hasPrefix("|") || l.hasPrefix("- ") || l.hasPrefix("* ") || l.hasPrefix(">") ? l : l + "\n"
        }.joined(separator: "\n")
    }
    /// The articles a text links to, in order, once each.
    public static func links(in text: String) -> [String] {
        var seen: Set<String> = [], out: [String] = []; _ = relink(text) { t in if seen.insert(t.lowercased()).inserted { out.append(t) }; return "" }; return out
    }
    /// The article behind a link the reader was asked to open.
    public static func title(from url: URL) -> String? { url.scheme == scheme ? String(url.absoluteString.dropFirst(scheme.count + 1)).removingPercentEncoding : title(from: url.absoluteString) }

    /// The words of one block, as they are read, for finding and quoting.
    public static func plain(_ b: MarkdownBlock) -> String {
        switch b {
        case .heading(_, let s), .paragraph(let s), .bullet(_, let s), .numbered(_, _, let s), .quote(let s): return Markdown.plain(s)
        case .task(_, _, let s, _): return Markdown.plain(s)
        case .code(_, let s): return s
        case .table(let r): return r.map { $0.map(Markdown.plain).joined(separator: " ") }.joined(separator: " ")
        case .rule, .embed, .image: return ""
        }
    }
    /// One entry per hit: the block it is in.
    public static func hits(_ q: String, in blocks: [MarkdownBlock]) -> [Int] {
        let q = q.trimmed; guard !q.isEmpty else { return [] }
        return blocks.enumerated().flatMap { i, b -> [Int] in
            let s = plain(b); var n = 0, at = s.startIndex
            while at < s.endIndex, let r = s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: at..<s.endIndex) { n += 1; at = r.upperBound }
            return Array(repeating: i, count: n)
        }
    }

    // MARK: Notes
    public static func attribution(_ a: WikiArticle) -> String { "Text from Wikipedia, \u{201C}\(a.title)\u{201D}, [\(a.url.isEmpty ? address(a.title) : a.url)](\(a.url.isEmpty ? address(a.title) : a.url)), under [\(license)](https://creativecommons.org/licenses/by-sa/4.0/)." }
    static func extra(_ a: WikiArticle, _ part: String) -> [(String, String)] { [("license", license), ("wikipedia_title", a.title), ("wikipedia_part", part)] }
    /// The whole article as a note, with its license.
    public static func note(_ a: WikiArticle, now: Date = Date()) -> String {
        let t = forNote(a.text).trimmed, body = (t.hasPrefix("# ") ? t : "# \(a.title)\n\n\(t.isEmpty ? a.abstract : t)") + "\n\n---\n\n\(attribution(a))\n"
        return NoteEdit.compose(title: a.title, body: body, para: "resources", tags: ["wikipedia"], source: "wikipedia", url: a.url.isEmpty ? address(a.title) : a.url, extra: extra(a, "article"), now: now)
    }
    /// Chosen paragraphs as a quote. With none chosen it is the abstract.
    public static func excerpt(_ a: WikiArticle, _ parts: [String], now: Date = Date()) -> String {
        let p = parts.map(\.trimmed).filter { !$0.isEmpty }, q = (p.isEmpty ? [a.abstract] : p).map { $0.components(separatedBy: "\n").map { "> \($0)" }.joined(separator: "\n") }.joined(separator: "\n>\n")
        return NoteEdit.compose(title: "\(a.title) (excerpt)", body: "# \(a.title) (excerpt)\n\n\(q)\n\n---\n\n\(attribution(a))\n", para: "resources", tags: ["wikipedia", "excerpt"], source: "wikipedia", url: a.url.isEmpty ? address(a.title) : a.url, extra: extra(a, "excerpt"), now: now)
    }
}
