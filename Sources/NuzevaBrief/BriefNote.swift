import Foundation
import NuzevaCore
import NuzevaBrain

/// A brief as a note in the Brain. The note is the record of the save: nothing else is stored.
public enum BriefNote {
    public static let folder = "30 Resources/Briefs"
    public static func stamp(_ b: Brief) -> String { Clock.format(b.at, "yyyy-MM-dd HH.mm") }
    public static func title(_ b: Brief) -> String { "Brief \u{00B7} \(stamp(b))" }
    public static func title(_ b: Brief, section s: Brief.Section) -> String { "\(stamp(b)) \u{00B7} \(s.title)" }
    public static func path(_ title: String) -> String { "\(folder)/\(title).md" }
    /// The facts a brief was made from, as the model saw them.
    public static func facts(_ b: Brief) -> String { b.sections.map { "\($0.title):\n" + $0.items.map { "- \($0)" }.joined(separator: "\n") }.joined(separator: "\n\n") }
    static func origin(_ b: Brief) -> String { b.origin.hasPrefix("mlx:") ? "Written by \(b.origin.dropFirst(4)) from the list below." : "Assembled by Nuzeva without a model." }
    /// Items under "From your notes" are note titles, so they become links.
    static func lines(_ s: Brief.Section) -> String { s.items.map { s.title == "From your notes" ? "- [[\($0)]]" : "- \($0)" }.joined(separator: "\n") }
    static func extra(_ b: Brief) -> [(String, String)] { [("brief_id", "\(b.id)-\(Int(b.at.timeIntervalSince1970))"), ("brief_at", Clock.iso(b.at)), ("brief_origin", b.origin)] }

    public static func text(_ b: Brief, now: Date = Date()) -> String {
        let s = b.sections.filter { !$0.items.isEmpty }.map { "## \($0.title)\n\n\(lines($0))\n" }.joined(separator: "\n")
        return NoteEdit.compose(title: title(b), body: "# \(title(b))\n\n\(b.text)\n\n\(s)\n*\(origin(b))*\n", para: "resources", tags: ["brief"], source: "brief", extra: extra(b), now: now)
    }
    /// linked: the whole brief is in the Brain too, so the section can point at it.
    public static func text(_ b: Brief, section s: Brief.Section, linked: Bool, now: Date = Date()) -> String {
        NoteEdit.compose(title: title(b, section: s), body: "# \(title(b, section: s))\n\n\(lines(s))\n\n" + (linked ? "From [[\(title(b))]].\n" : "From the brief of \(Clock.format(b.at, "MMMM d, yyyy 'at' HH:mm")).\n"), para: "resources", tags: ["brief", "brief-section"], source: "brief", extra: extra(b) + [("brief_section", s.title)], now: now)
    }
}
