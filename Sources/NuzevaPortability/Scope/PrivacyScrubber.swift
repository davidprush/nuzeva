import Foundation
import NuzevaCore

/// What identifies this Mac. Used only to keep it out of a bundle, never written anywhere.
public struct MachineMarks: Sendable, Equatable {
    /// Names of this Mac and the Macs linked to it, this one first.
    public var names: [String]
    /// Folders Nuzeva uses here.
    public var roots: [String]
    /// Values that must never appear, such as the link key.
    public var forbidden: [String]
    /// The account's short name, as in the home folder's path.
    public var user: String
    public init(names: [String] = [], roots: [String] = [], forbidden: [String] = [], user: String = "") { self.names = names; self.roots = roots; self.forbidden = forbidden; self.user = user }

    /// Reads the linked Macs, the link identity and the passcode check from this Mac's own files.
    public static func read(home: URL, names: [String], roots: [URL], user: String = "") -> MachineMarks {
        func json(_ n: String) -> JSON? { (try? Data(contentsOf: home.appendingPathComponent(n))).flatMap { try? JSON.parse($0) } }
        func strings(_ j: JSON) -> [String] { switch j { case .string(let s): return [s]; case .array(let a): return a.flatMap(strings); case .object(let o): return o.keys.sorted().flatMap { strings(o[$0]!) }; default: return [] } }
        func named(_ j: JSON) -> [String] { switch j { case .array(let a): return a.flatMap(named); case .object(let o): return o.keys.sorted().flatMap { k in ["name", "host", "hostName", "hostname"].contains(k) ? strings(o[k]!) : named(o[k]!) }; default: return [] } }
        var all = names; if let f = json("fleet.json") { all += named(f) }
        let secrets = ["identity.json", "passcode.json"].compactMap(json).flatMap(strings).filter { $0.count >= 16 }
        return MachineMarks(names: all, roots: roots.flatMap { [$0.path, $0.resolvingSymlinksInPath().path] }, forbidden: secrets, user: user)
    }
}

/// What was found, in the words an error uses. It never repeats the value itself.
public enum PrivateKind: String, Sendable, CaseIterable, Comparable {
    case macName = "Mac name", account = "account name", path = "file path", key = "private key or access key", link = "link key or passcode check"
    public static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

/// Finds machine paths, Mac names, the account name and key material. An export stops when it finds any; nothing is rewritten.
public struct PrivacyScrubber: Sendable {
    private struct Rule: @unchecked Sendable { let kind: PrivateKind, re: NSRegularExpression, with: String }
    private let rules: [Rule], forbidden: [String], paths: [Data], words: [Data], secrets: [Data]
    static let key = #"\b(?:sk-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,}|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{20,}|AIza[0-9A-Za-z_-]{35})"#

    public init(_ marks: MachineMarks = MachineMarks()) {
        var r: [Rule] = []
        func add(_ k: PrivateKind, _ p: String, _ w: String, _ o: NSRegularExpression.Options = []) { if let re = try? NSRegularExpression(pattern: p, options: o) { r.append(Rule(kind: k, re: re, with: NSRegularExpression.escapedTemplate(for: w))) } }
        add(.key, #"-----BEGIN [A-Z ]*PRIVATE KEY-----(?:[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----|[A-Za-z0-9+/=\s\\]*)"#, "(private key)")
        add(.key, Self.key, "(key)")
        // A path starts a word. Part of a web address, such as example.com/Users/x, is not a path on this Mac.
        let begin = #"(?:file://(?:localhost)?)?(?<![\p{L}\p{N}_.%~-])"#
        let given = marks.roots.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }.map { $0.hasPrefix("/private/") ? String($0.dropFirst(8)) : $0 }
        let drives = given.compactMap { $0.matches(#"^/Volumes/[^/]+"#).first?[0] }
        let roots = Set((given + drives).filter { $0.count > 4 }).sorted { ($0.count, $0) > ($1.count, $1) }
        for x in roots { add(.path, begin + "(?:/private)?" + NSRegularExpression.escapedPattern(for: x) + #"(?![\p{L}\p{N}_])"#, drives.contains(x) ? "(drive)" : "(Nuzeva folder)") }
        add(.path, begin + #"/Volumes/(?:(?:\\ |[^/\s"'<>()\[\]|`,;:*?\\])*)"#, "(drive)")
        add(.path, begin + #"(?:/private)?/Users/[^/\s"'<>()\[\]|`,;:*?\\]+"#, "~")
        add(.path, begin + #"(?:/private)?/var/folders(?:/[^\s"'<>()\[\]|`,;]*)?"#, "(temporary folder)")
        var used: Set<String> = [], names: [(text: String, loose: Bool)] = []
        for raw in marks.names { for f in Self.forms(raw) where used.insert(f.lowercased()).inserted { names.append((f, Self.distinct(f))) } }
        func word(_ s: String) -> String { #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: s).replacing(pattern: "['\u{2019}]", with: "['\u{2019}]") + #"(?![\p{L}\p{N}])"# }
        for n in names.sorted(by: { ($0.text.count, $0.text) > ($1.text.count, $1.text) }) { add(.macName, word(n.text), "(Mac name)", n.loose ? .caseInsensitive : []) }
        // As written in the home folder's path, so "sam" is found and a person called Sam is not. A name every Mac could have says nothing.
        let user = marks.user.trimmed, plain: Set<String> = ["user", "admin", "administrator", "guest", "main", "owner", "root", "system"], named = !user.isEmpty && !plain.contains(user.lowercased())
        if named { add(.account, word(user), "(account name)") }
        rules = r; forbidden = marks.forbidden
        func bytes(_ l: [String]) -> [Data] { l.map { Data($0.utf8) } }
        paths = bytes(roots + ["/Users/", "/Volumes/"]); secrets = bytes(marks.forbidden + ["PRIVATE KEY-----"])
        words = bytes(names.map(\.text)); account = named && user.count >= 5 ? Data(user.utf8) : nil
    }
    private let account: Data?
    /// A Mac's name and the way it appears on the network. Names every Mac could have say nothing about this one.
    static func forms(_ name: String) -> [String] {
        let t = name.trimmed, host = t.replacing(pattern: #"\.local\.?$"#, with: ""), dash = host.replacing(pattern: "['\u{2019}]", with: "").replacing(pattern: #"[^\p{L}\p{N}]+"#, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let plain: Set<String> = ["mac", "macs", "this mac", "macbook", "macbook air", "macbook pro", "macbook-air", "macbook-pro", "imac", "mac mini", "mac-mini", "mac studio", "mac-studio", "mac pro", "mac-pro", "localhost", "this-mac"]
        return [host, dash].filter { $0.count >= 4 && !plain.contains($0.lowercased()) }
    }
    /// "Office" is also a word, so it is matched only as written. "StudioMini" or "Desk 2" is matched in any case.
    static func distinct(_ s: String) -> Bool { s.dropFirst().contains { $0.isUppercase || $0.isNumber || !$0.isLetter } }

    /// The kinds of private detail in a text, each with the line where it is first found.
    public func find(_ s: String) -> [PrivateKind: Int] {
        var first: [PrivateKind: String.Index] = [:]
        func hit(_ k: PrivateKind, _ i: String.Index) { if first[k].map({ i < $0 }) ?? true { first[k] = i } }
        for f in forbidden { if let x = s.range(of: f) { hit(.link, x.lowerBound) } }
        let all = NSRange(s.startIndex..., in: s)
        for r in rules { if let m = r.re.firstMatch(in: s, range: all), let x = Range(m.range, in: s) { hit(r.kind, x.lowerBound) } }
        return first.mapValues { i in 1 + s[..<i].reduce(0) { $0 + ($1.isNewline ? 1 : 0) } }
    }
    /// The same for a record, by the name of the field it is in.
    public func find(_ j: JSON) -> [String: Set<PrivateKind>] {
        func deep(_ j: JSON) -> Set<PrivateKind> { switch j { case .string(let s): return Set(find(s).keys); case .array(let a): return a.reduce(into: []) { $0.formUnion(deep($1)) }; case .object(let o): return o.reduce(into: []) { $0.formUnion(find($1.key).keys); $0.formUnion(deep($1.value)) }; default: return [] } }
        guard case .object(let o) = j else { let d = deep(j); return d.isEmpty ? [:] : ["": d] }
        return o.mapValues(deep).filter { !$0.value.isEmpty }
    }
    /// The same for a picture or any other file. One that is text is read as text.
    public func find(_ d: Data) -> Set<PrivateKind> {
        if d.count <= 20_000_000, !d.contains(0), let s = String(data: d, encoding: .utf8) { return Set(find(s).keys) }
        var o: Set<PrivateKind> = []
        func whole(_ w: Data) -> Bool {
            func letter(_ i: Data.Index) -> Bool { d.indices.contains(i) && (48...57 ~= d[i] || 65...90 ~= d[i] || 97...122 ~= d[i]) }
            var at = d.startIndex; while let x = d.range(of: w, in: at..<d.endIndex) { if !letter(x.lowerBound - 1), !letter(x.upperBound) { return true }; at = x.upperBound }; return false
        }
        if words.contains(where: whole) { o.insert(.macName) }; if let account, whole(account) { o.insert(.account) }
        if paths.contains(where: { d.range(of: $0) != nil }) { o.insert(.path) }
        if secrets.contains(where: { d.range(of: $0) != nil }) { o.insert(d.range(of: Data("PRIVATE KEY-----".utf8)) != nil ? .key : .link) }
        return o
    }

    /// Neutral words in place of what was found. Used to name an item in an error, and to ignore paths in a bundle someone made by hand. Never for a note.
    public func clean(_ s: String) -> String {
        var s = s
        for r in rules { let all = NSRange(s.startIndex..., in: s); if r.re.firstMatch(in: s, range: all) != nil { s = r.re.stringByReplacingMatches(in: s, range: all, withTemplate: r.with) } }
        return s
    }
    public func clean(_ j: JSON) -> JSON {
        switch j { case .string(let s): return .string(clean(s)); case .array(let a): return .array(a.map(clean)); case .object(let o): return .object(Dictionary(o.map { (clean($0.key), clean($0.value)) }) { a, _ in a }); default: return j }
    }
}

/// An export that stopped because something in it would tell which Mac it came from, or hold a key. Nothing was written.
public struct ExportBlocked: LocalizedError, Sendable, Equatable {
    public struct Item: Sendable, Equatable { public var name: String, found: [String]; public var text: String { name + ": " + found.joined(separator: ", ") } }
    public var items: [Item]
    public static let help = "Edit, rename or remove them, or untick their category, then export again."
    public var title: String { "Export stopped. No bundle was written. \(Count.of(items.count, "item")) \(items.count == 1 ? "contains" : "contain") a Mac name, an account name, a private file path or a key." }
    public var errorDescription: String? { let few = items.prefix(12).map { "\u{2022} " + $0.text }, more = items.count - few.count; return ([title] + few + (more > 0 ? ["\u{2026}and \(more) more."] : []) + [Self.help]).joined(separator: "\n") }
}

/// Collects everything that stops an export, so the person sees all of it at once.
struct PrivacyCheck {
    let scrub: PrivacyScrubber
    private(set) var items: [ExportBlocked.Item] = []
    init(_ s: PrivacyScrubber) { scrub = s }
    /// Notes the kinds found in one item. True when it may be exported.
    @discardableResult mutating func add(_ name: String, _ found: [String]) -> Bool { if !found.isEmpty { items.append(.init(name: name, found: found)) }; return found.isEmpty }
    private func inName(_ path: String) -> [String] { scrub.find(path).keys.sorted().map { "\($0.rawValue) (in the file name)" } }
    mutating func note(_ path: String, _ text: String) -> Bool { add(path, inName(path) + scrub.find(text).sorted { $0.key < $1.key }.map { "\($0.key.rawValue) (line \($0.value))" }) }
    mutating func file(_ path: String, _ d: Data) -> Bool { add(path, inName(path) + scrub.find(d).sorted().map { "\($0.rawValue) (inside the file)" }) }
    mutating func record(_ name: String, _ body: JSON, allowing: (String, PrivateKind)? = nil) -> Bool {
        let f = scrub.find(body).sorted { $0.key < $1.key }.flatMap { k, v in v.sorted().filter { x in !(allowing.map { $0.0 == k && $0.1 == x } ?? false) }.map { k.isEmpty ? $0.rawValue : "\($0.rawValue) (\(k))" } }
        return add(name, f)
    }
    func finish() throws { if !items.isEmpty { throw ExportBlocked(items: items) } }
}
