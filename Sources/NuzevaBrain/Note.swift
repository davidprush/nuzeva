import Foundation
import NuzevaCore
import NuzevaStore

public enum Privacy: String, Codable, Sendable, CaseIterable { case local, cloudOK = "cloud-ok", secret }

/// SecondBrain's front matter: simple YAML with JSON-style lists. Lines this app does not understand are left exactly as they were.
public struct FrontMatter: Sendable, Equatable {
    public var lines: [String]
    public var body: String
    public var hadFront: Bool
    /// The block was opened but never closed. The file is kept as is.
    public var unreadable: Bool

    public init(_ source: String) {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n")
        unreadable = false
        guard text.hasPrefix("---\n") else { lines = []; body = text; hadFront = false; return }
        let all = text.components(separatedBy: "\n")
        guard let end = all.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { lines = []; body = text; hadFront = false; unreadable = true; return }
        lines = Array(all[1..<end])
        var rest = Array(all[(end + 1)...])
        if rest.first == "" { rest.removeFirst() }
        body = rest.joined(separator: "\n"); hadFront = true
    }

    static func unquote(_ raw: String) -> String {
        let v = raw.trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("\""), v.hasSuffix("\""), v.count > 1 { return (try? JSONDecoder().decode(String.self, from: Data(v.utf8))) ?? String(v.dropFirst().dropLast()) }
        if v.hasPrefix("'"), v.hasSuffix("'"), v.count > 1 { return String(v.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") }
        return v
    }
    private func index(_ key: String) -> Int? { lines.firstIndex { $0.hasPrefix(key + ":") } }
    public func string(_ key: String) -> String? { index(key).map { Self.unquote(String(lines[$0].dropFirst(key.count + 1))) }.flatMap { $0.isEmpty ? nil : $0 } }
    public func list(_ key: String) -> [String] {
        guard let i = index(key) else { return [] }
        let v = String(lines[i].dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("[") {
            if let a = try? JSONDecoder().decode([String].self, from: Data(v.utf8)) { return a }
            return v.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",").map { Self.unquote(String($0)) }.filter { !$0.isEmpty }
        }
        if !v.isEmpty { return v.split(whereSeparator: { $0 == "," || $0 == " " }).map { Self.unquote(String($0)) } }
        return lines[(i + 1)...].prefix { $0.range(of: #"^\s*-\s+"#, options: .regularExpression) != nil }.map { Self.unquote($0.replacing(pattern: #"^\s*-\s+"#, with: "")) }
    }
    static func quote(_ s: String) -> String {
        if s.isEmpty || (s.range(of: #"^[\p{L}\p{N}_ ./@+()&,'-]+$"#, options: .regularExpression) != nil && s.range(of: #"^[-\s]|\s$|^(true|false|null|yes|no)$|^[\d.]+$"#, options: [.regularExpression, .caseInsensitive]) == nil) { return s }
        return String(decoding: (try? Coding.encoder.encode(s)) ?? Data(), as: UTF8.self)
    }
    private mutating func put(_ key: String, _ value: String) {
        if let i = index(key) {
            var j = i + 1
            while j < lines.count, lines[j].range(of: #"^\s+\S|^-\s"#, options: .regularExpression) != nil { j += 1 }
            lines.replaceSubrange(i..<j, with: ["\(key): \(value)"])
        } else { lines.append("\(key): \(value)") }
        hadFront = true
    }
    public mutating func set(_ key: String, _ value: String) { put(key, Self.quote(value)) }
    public mutating func set(_ key: String, _ value: [String]) { put(key, String(decoding: (try? Coding.encoder.encode(value)) ?? Data("[]".utf8), as: UTF8.self)) }
    public var text: String { hadFront ? "---\n" + lines.joined(separator: "\n") + "\n---\n\n" + body : body }
}

public struct NoteTask: Sendable, Equatable, Identifiable { public var id: String { "\(note)#\(line)" }; public let note: String, line: Int, text: String, done: Bool
    public init(note: String, line: Int, text: String, done: Bool) { self.note = note; self.line = line; self.text = text; self.done = done } }

public struct Note: Sendable, Identifiable, Equatable {
    public var id: String { path }
    public var path: String, sha: String, title: String, aliases: [String], tags: [String], links: [String], embeds: [String]
    public var tasks: [NoteTask], privacy: Privacy, created: Date, updated: Date, excerpt: String, body: String
    public var place: (lat: Double, lon: Double)?, noteID: String?, isTranscript: Bool, needsLook: Bool, url: String?
    public var folder: String { path.contains("/") ? String(path.split(separator: "/").first!) : "" }
    public static func == (a: Note, b: Note) -> Bool { a.path == b.path && a.sha == b.sha }

    static let forcedLocal = ["20 Areas/Finance/", "20 Areas/Health/", "20 Areas/Family/"]

    public init(path: String, text: String, sha: String, modified: Date) {
        let f = FrontMatter(text)
        self.path = path; self.sha = sha
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let named = f.string("title"), broken = named.map { $0.hasPrefix("[") && !$0.contains("]") } ?? false; title = broken ? stem : named ?? stem
        aliases = f.list("aliases") + (title == stem ? [] : [stem])
        body = f.body
        let plain = Markdown.withoutCode(f.body)
        let inline = plain.matches(#"(?<![\p{L}\p{N}/&#])#([\p{L}][\p{L}\p{N}_/-]*)"#).map { $0[1] }
        var seenTags: Set<String> = []
        tags = (f.list("tags").map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 } + inline).map { $0.lowercased() }.filter { !$0.isEmpty && seenTags.insert($0).inserted }
        var l: [String] = [], e: [String] = []
        for m in plain.matches(#"(!?)\[\[([^\]\|#\^]+)(?:[#\^][^\]\|]*)?(?:\|[^\]]*)?\]\]"#) { let t = m[2].trimmed; guard !t.isEmpty else { continue }; if m[1] == "!" { e.append(t) } else { l.append(t) } }
        for m in plain.matches(#"\]\(([^)\s]+\.md)(?:#[^)]*)?\)"#) where !m[1].contains("://") { l.append(m[1].removingPercentEncoding ?? m[1]) }
        links = l; embeds = e
        tasks = f.body.components(separatedBy: "\n").enumerated().compactMap { i, line in
            guard let m = line.matches(#"^\s*[-*+] \[([ xX])\] (.+)$"#).first, !m[2].trimmed.isEmpty else { return nil }
            return NoteTask(note: path, line: i, text: m[2].trimmed, done: m[1] != " ")
        }
        var p = Privacy(rawValue: f.string("privacy") ?? "local") ?? .local
        if p == .cloudOK, Self.forcedLocal.contains(where: { path.hasPrefix($0) }) { p = .local }
        privacy = p
        created = Clock.date(f.string("created")) ?? modified
        updated = max(Clock.date(f.string("updated")) ?? .distantPast, modified)
        excerpt = Markdown.plain(f.body.components(separatedBy: "\n").filter { !$0.hasPrefix("#") && !$0.trimmed.isEmpty }.prefix(6).joined(separator: " ")).clipped(180)
        noteID = f.string("id"); url = f.string("url")
        isTranscript = f.string("video_id") != nil || tags.contains("transcript")
        needsLook = f.unreadable || broken
        if let la = f.string("lat").flatMap(Double.init), let lo = f.string("lon").flatMap(Double.init) ?? f.string("lng").flatMap(Double.init), abs(la) <= 90, abs(lo) <= 180 { place = (la, lo) }
        else {
            let loc = f.list("location").compactMap(Double.init)
            if loc.count == 2, abs(loc[0]) <= 90, abs(loc[1]) <= 180 { place = (loc[0], loc[1]) }
        }
    }
}

public enum NoteEdit {
    /// Ticks or clears one checkbox. The text must still be the one the user saw, so a moved line is never changed by mistake.
    public static func toggle(_ task: NoteTask, in source: String) -> String? {
        let f = FrontMatter(source)
        var lines = f.body.components(separatedBy: "\n")
        func fits(_ i: Int) -> Bool { lines.indices.contains(i) && lines[i].matches(#"^\s*[-*+] \[[ xX]\] (.+)$"#).first?[1].trimmed == task.text }
        guard let i = fits(task.line) ? task.line : lines.indices.first(where: fits) else { return nil }
        lines[i] = lines[i].replacing(pattern: #"^(\s*[-*+] \[)[ xX](\])"#, with: "$1\(task.done ? " " : "x")$2")
        let newBody = lines.joined(separator: "\n")
        return source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: f.body, with: newBody, options: .backwards)
    }
    /// Rewrites [[Old]] to [[New]] and keeps headings and display text.
    public static func relink(_ source: String, from old: [String], to new: String) -> String {
        var s = source
        for o in old where !o.isEmpty { s = s.replacing(pattern: #"\[\[\s*"# + NSRegularExpression.escapedPattern(for: o) + #"\s*(?=[\]\|#\^])"#, with: "[[" + NSRegularExpression.escapedTemplate(for: new), options: .caseInsensitive) }
        return s
    }
    public static func template(_ t: String, title: String, id: String = ULID.make(), now: Date = Date()) -> String {
        var s = t.replacingOccurrences(of: "{{title}}", with: title.replacingOccurrences(of: "\"", with: "'")).replacingOccurrences(of: "{{id}}", with: id)
        for m in t.matches(#"\{\{date:([^}]+)\}\}"#) {
            let p = m[1].replacingOccurrences(of: "YYYY", with: "yyyy").replacingOccurrences(of: "DD", with: "dd").replacingOccurrences(of: "Z", with: "XXX").replacingOccurrences(of: "T", with: "'T'")
            s = s.replacingOccurrences(of: m[0], with: Clock.format(now, p))
        }
        return s.replacingOccurrences(of: "{{date}}", with: Clock.day(now)).replacingOccurrences(of: "{{time}}", with: Clock.format(now, "HH:mm"))
    }
    public static func compose(title: String, body: String, para: String, tags: [String] = [], source: String = "nuzeva", url: String? = nil, extra: [(String, String)] = [], now: Date = Date()) -> String {
        var f = FrontMatter(""); f.body = body.hasSuffix("\n") ? body : body + "\n"
        f.set("id", ULID.make(at: now)); f.set("title", title); f.set("created", Clock.iso(now)); f.set("updated", Clock.iso(now)); f.set("para", para); f.set("tags", tags); f.set("privacy", "local"); f.set("source", source)
        if let url { f.set("url", url) }
        for (k, v) in extra { f.set(k, v) }
        return f.text
    }
}
