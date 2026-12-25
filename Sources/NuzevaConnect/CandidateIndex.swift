import Foundation
import NuzevaCore
import NuzevaBrain

/// The names and uncommon words of every item, kept in a small file on this Mac that can be rebuilt at any time.
/// Only changed items are read again. Items that leave the list, such as a note made secret, leave the file too.
public final class CandidateIndex: @unchecked Sendable {
    public struct Features: Sendable, Equatable { public var names: Set<String>, terms: Set<String>, shown: [String: String] }
    static let version = "1"
    private let db: SQLite
    public init(_ url: URL) throws {
        db = try SQLite(url)
        try db.run("CREATE TABLE IF NOT EXISTS about(key TEXT PRIMARY KEY, value TEXT)")
        if try db.run("SELECT value FROM about WHERE key='version'").first?.text("value") != Self.version { try db.run("DROP TABLE IF EXISTS items"); try db.run("INSERT OR REPLACE INTO about VALUES('version', ?)", [.text(Self.version)]) }
        try db.run("CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY, sha TEXT NOT NULL, names TEXT NOT NULL, terms TEXT NOT NULL)")
        // Removed text is overwritten in the file, not only marked as free.
        try db.run("PRAGMA secure_delete=ON")
    }
    /// Brings the file up to date and returns the features of these items. Returns how many were read again.
    @discardableResult public func update(_ items: [BrainItem], cancelled: () -> Bool = { false }) throws -> (features: [String: Features], read: Int) {
        var have: [String: SQLite.Row] = [:]; for r in try db.run("SELECT id, sha, names, terms FROM items") { have[r.text("id")] = r }
        let want = Set(items.map(\.id)); var out: [String: Features] = [:], read = 0
        try db.transaction {
            for id in have.keys where !want.contains(id) { try db.run("DELETE FROM items WHERE id=?", [.text(id)]) }
            for i in items {
                if cancelled() { throw CancellationError() }
                if let r = have[i.id], r.text("sha") == i.sha, let n = try? Coding.decoder.decode([String: String].self, from: Data(r.text("names").utf8)) { out[i.id] = Features(names: Set(n.keys), terms: Set(r.text("terms").split(separator: " ").map(String.init)), shown: n); continue }
                let n = Extract.names(i), t = Extract.terms(i.title + "\n" + i.text); read += 1; out[i.id] = Features(names: Set(n.keys), terms: Set(t), shown: n)
                try db.run("INSERT OR REPLACE INTO items VALUES(?,?,?,?)", [.text(i.id), .text(i.sha), .text(String(decoding: try Coding.encoder.encode(n), as: UTF8.self)), .text(t.joined(separator: " "))])
            }
        }
        return (out, read)
    }
    public func ids() -> Set<String> { Set(((try? db.run("SELECT id FROM items")) ?? []).map { $0.text("id") }) }
}

/// Names and uncommon words, found with plain rules.
public enum Extract {
    static let stop: Set<String> = Set("""
    about above after again against all almost along already also although always among and another any anyone anything are around ask asked away back because become been before being below between both bring but came can cannot come could day days did does doing done down during each either else enough even ever every example few find first following for found from full gave get gets getting give given goes going good got great had half has have having help her here high him his how however into its itself just keep kind knew know known large last later least left less let like line list little long look made main make makes making many may maybe mean means might mine more most much must near need needs never new next nothing now number off often old once one only onto open other others our out over own part people per place point put quite rather read really right said same saw say says second see seen set several shall she should show shown side since small some something sometimes soon still such sure take taken takes tell than that the their them then there these they thing things think this those though three through time times today together told too took top toward try turn two under until upon use used uses using usually very want wants was way ways week weeks well went were what when where whether which while who whole whose why will with within without word words work works would year years yes yet you your yours note notes brief story stories article source open original transcript watch youtube wikipedia
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    static let calendar: Set<String> = Set("january february march april may june july august september october november december monday tuesday wednesday thursday friday saturday sunday mr mrs ms dr i i'm i'll i've ok am pm".split(separator: " ").map(String.init))
    static func stem(_ w: String) -> String { w.count > 4 && w.hasSuffix("ies") ? String(w.dropLast(3)) + "y" : w.count > 4 && w.hasSuffix("s") && !w.hasSuffix("ss") && !w.hasSuffix("us") && !w.hasSuffix("is") ? String(w.dropLast()) : w }
    static func bare(_ w: String) -> String { w.replacing(pattern: "['\u{2019}]s$", with: "") }

    /// Lowercase name to the way it was written. A single capitalised word counts only inside a sentence, where the capital means something.
    static func names(_ i: BrainItem) -> [String: String] {
        var out: [String: String] = [:], count: [String: Int] = [:]
        func add(_ words: [String]) {
            var w = words.map(bare)
            while let f = w.first, stop.contains(f.lowercased()) || calendar.contains(f.lowercased()) { w.removeFirst() }
            while let l = w.last, stop.contains(l.lowercased()) || calendar.contains(l.lowercased()) { w.removeLast() }
            let s = w.joined(separator: " "), k = s.lowercased(); guard s.count >= 3, w.count <= 5, !stop.contains(k), !calendar.contains(k) else { return }
            if out[k] == nil { out[k] = s }; count[k, default: 0] += 1
        }
        for s in [i.title] + Quotes.sentences(i.text) {
            var run: [String] = [], first = true, lead = false
            func flush() { if !run.isEmpty, !(lead && run.count == 1) { add(run) }; run = []; lead = false }
            for raw in s.split(whereSeparator: \.isWhitespace) {
                let w = raw.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), ends = raw.last.map { ",.;:!?)\u{201D}\"".contains($0) } ?? false, opens = raw.first.map { "(\u{201C}\"".contains($0) } ?? false
                if opens { flush() }
                if let c = w.first, c.isUppercase, w.count > 1 { if run.isEmpty { lead = first }; run.append(w) } else { flush() }
                first = false; if ends { flush() }
            }
            flush()
        }
        let keep = Set(count.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(150).map(\.key)); return out.filter { keep.contains($0.key) }
    }
    static func words(_ s: String) -> [String] { s.lowercased().matches(#"\p{L}[\p{L}\p{N}'\u2019-]{3,}"#).map { stem(bare($0[0])) }.filter { !stop.contains($0) && $0.count > 3 } }
    /// The words an item uses most, without the common ones.
    static func terms(_ s: String) -> [String] { var c: [String: Int] = [:]; for w in words(s) { c[w, default: 0] += 1 }; return c.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(80).map(\.key) }
}
