import Foundation
import NuzevaCore

public enum MarkdownBlock: Sendable, Equatable {
    case heading(Int, String), paragraph(String), bullet(Int, String), numbered(Int, String, String), task(line: Int, done: Bool, text: String, indent: Int)
    case quote(String), code(String, String), rule, embed(String), table([[String]]), image(alt: String, target: String)
}

public enum Markdown {
    public static func withoutCode(_ s: String) -> String { s.replacing(pattern: "(?ms)^\u{60}\u{60}\u{60}.*?^\u{60}\u{60}\u{60}[ \\t]*$", with: "", options: [.anchorsMatchLines]).replacing(pattern: "\u{60}[^\u{60}\\n]*\u{60}", with: "") }
    public static func plain(_ s: String) -> String {
        s.replacing(pattern: #"!?\[\[([^\]\|]+)\|([^\]]+)\]\]"#, with: "$2").replacing(pattern: #"!?\[\[([^\]]+)\]\]"#, with: "$1")
            .replacing(pattern: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1").replacing(pattern: #"[*_~\x60]{1,3}"#, with: "").replacing(pattern: #"(?m)^\s*([-*+]|\d+\.) (\[[ xX]\] )?|^#+ |^> ?"#, with: "", options: .anchorsMatchLines)
            .replacing(pattern: #"\s\^[\w-]+(?=\s|$)"#, with: "").replacing(pattern: #"\s+"#, with: " ").trimmed
    }

    public static func parse(_ body: String) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = [], para: [String] = []
        func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] } }
        let lines = body.components(separatedBy: "\n"); var i = 0
        while i < lines.count {
            let line = lines[i], t = line.trimmingCharacters(in: .whitespaces)
            let indent = min(4, (line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }) / 2)
            if t.hasPrefix("\u{60}\u{60}\u{60}") {
                flush(); var code: [String] = []; let lang = String(t.dropFirst(3)); i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("\u{60}\u{60}\u{60}") { code.append(lines[i]); i += 1 }
                out.append(.code(lang, code.joined(separator: "\n")))
            } else if t.isEmpty { flush() }
            else if let m = t.matches(#"^(#{1,6})\s+(.+?)\s*#*$"#).first { flush(); out.append(.heading(m[1].count, m[2])) }
            else if t.range(of: #"^([-*_])(\s*\1){2,}$"#, options: .regularExpression) != nil { flush(); out.append(.rule) }
            else if let m = t.matches(#"^[-*+] \[([ xX])\]\s?(.*)$"#).first { flush(); out.append(.task(line: i, done: m[1] != " ", text: m[2], indent: indent)) }
            else if let m = t.matches(#"^[-*+]\s+(.+)$"#).first { flush(); out.append(.bullet(indent, m[1])) }
            else if let m = t.matches(#"^(\d+)[.)]\s+(.+)$"#).first { flush(); out.append(.numbered(indent, m[1], m[2])) }
            else if t.hasPrefix(">") {
                flush(); var q: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") { q.append(lines[i].trimmingCharacters(in: .whitespaces).replacing(pattern: #"^>\s?"#, with: "")); i += 1 }
                i -= 1; out.append(.quote(q.joined(separator: "\n")))
            } else if let m = t.matches(#"^!\[\[([^\]]+)\]\]$"#).first { flush(); out.append(.embed(m[1])) }
            else if let m = t.matches(#"^!\[([^\]]*)\]\(([^)]+)\)$"#).first { flush(); out.append(.image(alt: m[1], target: m[2])) }
            else if t.hasPrefix("|"), i + 1 < lines.count, lines[i + 1].range(of: #"^\s*\|?[\s:|-]+\|[\s:|-]*$"#, options: .regularExpression) != nil {
                flush(); var rows: [[String]] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    let cells = lines[i].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map(\.trimmed)
                    if !cells.allSatisfy({ $0.range(of: #"^:?-+:?$"#, options: .regularExpression) != nil }) { rows.append(cells) }
                    i += 1
                }
                i -= 1; out.append(.table(rows))
            } else { para.append(t) }
            i += 1
        }
        flush()
        return out
    }

    /// Turns note links into addresses the reader can open, and leaves the rest to the system's Markdown.
    public static func inline(_ s: String) -> String {
        var t = s.replacing(pattern: #"\s\^[\w-]+$"#, with: "")
        for m in s.matches(#"!?\[\[([^\]\|]+)(?:\|([^\]]+))?\]\]"#) {
            let target = m[1].components(separatedBy: CharacterSet(charactersIn: "#^")).first ?? m[1]
            let shown = m[2].isEmpty ? m[1] : m[2]
            t = t.replacingOccurrences(of: m[0], with: "[\(shown.replacingOccurrences(of: "]", with: ""))](nuzeva-note:\(target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))")
        }
        return t
    }
}
