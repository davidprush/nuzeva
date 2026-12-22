import Foundation
import NuzevaCore
import NuzevaBrain
import NuzevaStore

public struct TranscriptLine: Sendable, Identifiable, Equatable, Hashable { public var id: Int; public var seconds: Int, text: String
    public var stamp: String { String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) } }
public struct Transcript: Sendable, Identifiable, Equatable {
    public var id: String { path }
    public var path: String, title: String, channel: String, duration: String, published: String, watchURL: String?, lines: [TranscriptLine]
    public init(note: Note, text: String) {
        let f = FrontMatter(text); path = note.path; title = note.title; channel = f.string("channel") ?? note.path.split(separator: "/").dropLast().last.map(String.init) ?? "Other"
        duration = f.string("duration") ?? ""; published = f.string("published") ?? ""; watchURL = f.string("watch_url") ?? f.string("url")
        lines = f.body.matches(#"(?m)^- \[(\d+):(\d\d):(\d\d)\](?:\([^)]*\))?\s+(.*?)(?:\s+\^s\d+)?\s*$"#, options: [.anchorsMatchLines]).enumerated().map { i, m in TranscriptLine(id: i, seconds: (Int(m[1]) ?? 0) * 3600 + (Int(m[2]) ?? 0) * 60 + (Int(m[3]) ?? 0), text: m[4]) }
    }
}
public struct TranscriptHit: Sendable, Identifiable, Equatable { public var id: String { "\(path)#\(line.id)" }; public let path: String, title: String, channel: String, line: TranscriptLine }

public enum Captions {
    /// Reads WebVTT or SRT. Rolling auto-captions repeat each line, so repeats are dropped and short cues are joined.
    public static func parse(_ s: String) -> [TranscriptLine] {
        func sec(_ t: String) -> Int { t.replacingOccurrences(of: ",", with: ".").split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }.rounded(.down).asInt }
        var cues: [(Int, String)] = [], at: Int?, last = ""
        for raw in s.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            if let m = raw.matches(#"^\s*((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})\s*-->"#).first { at = sec(m[1]); continue }
            let t = raw.replacing(pattern: "<[^>]+>", with: "").replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&").trimmed
            if t.isEmpty || at == nil || Int(t) != nil { continue }
            if t == last { continue }; last = t; cues.append((at!, t))
        }
        var out: [TranscriptLine] = []
        for (t, x) in cues { if var l = out.last, l.text.count < 90, t - l.seconds < 12, !l.text.hasSuffix("."), !l.text.hasSuffix("?") { l.text += " " + x; out[out.count - 1] = l } else { out.append(TranscriptLine(id: out.count, seconds: t, text: x)) } }
        return out
    }
}
extension Double { var asInt: Int { Int(self) } }

public enum TranscriptNotes {
    public static let folder = "30 Resources/YouTube"
    public static func note(id: String, title: String, channel: String, published: String, duration: Int, origin: String, lines: [TranscriptLine]) -> String {
        let url = "https://www.youtube.com/watch?v=\(id)", d = duration >= 3600 ? String(format: "%d:%02d:%02d", duration / 3600, duration / 60 % 60, duration % 60) : String(format: "%02d:%02d", duration / 60, duration % 60)
        var body = "# \(title)\n\n**[\u{25B6} Watch on YouTube](\(url))** \u{00B7} \(channel) \u{00B7} \(d)\n\n## Transcript\n\n"
        for l in lines { body += "- [\(l.stamp)](\(url)&t=\(l.seconds)s) \(l.text) ^s\(String(format: "%04d", l.id))\n" }
        return NoteEdit.compose(title: title, body: body, para: "resource", tags: ["youtube", "transcript"], source: "youtube-transcripts", url: url, extra: [("channel", channel), ("duration", d), ("published", published), ("transcript_source", origin), ("video_id", id), ("watch_url", url)])
    }
    /// Saves a transcript once per video. Existing notes are left alone.
    public static func save(_ text: String, id: String, title: String, channel: String, vault: Vault, have: Set<String>) throws -> String? {
        guard !have.contains(id) else { return nil }
        let p = vault.newPath(folder: "\(folder)/\(VaultRules.fileName(channel))", title: title); _ = try vault.save(Data(text.utf8), to: p, expected: nil); return p
    }
}

/// Channel sync uses yt-dlp if you have it. Nuzeva does not install it.
public enum YtDlp {
    /// The yt-dlp bundled inside Nuzeva.app (Contents/Helpers/yt-dlp), found from this executable wherever it runs:
    /// the windowed app, headless serve, or the Helpers/nuzeva CLI link, including over SSH with a minimal PATH.
    public static func bundled() -> URL? {
        var starts: [URL] = []
        if let x = Bundle.main.executableURL { starts.append(x.resolvingSymlinksInPath()) }
        let arg0 = CommandLine.arguments.first ?? ""
        if arg0.contains("/") { starts.append(URL(fileURLWithPath: arg0).resolvingSymlinksInPath()) }
        if let b = Bundle.main.bundleURL as URL?, b.pathExtension == "app" { starts.append(b.appendingPathComponent("Contents/MacOS/Nuzeva")) }
        for s in starts {
            var dir = s.deletingLastPathComponent()
            for _ in 0..<4 {
                for rel in ["Helpers/yt-dlp", "Contents/Helpers/yt-dlp"] {
                    let c = dir.appendingPathComponent(rel)
                    if FileManager.default.isExecutableFile(atPath: c.path) { return c }
                }
                let up = dir.deletingLastPathComponent(); if up.path == dir.path { break }; dir = up
            }
        }
        return nil
    }
    /// NUZEVA_YTDLP if it points at a working tool, then the copy bundled in the app, then the usual install locations.
    public static func find() -> URL? {
        let h = FileManager.default.homeDirectoryForCurrentUser.path
        if let e = ProcessInfo.processInfo.environment["NUZEVA_YTDLP"], !e.isEmpty, FileManager.default.isExecutableFile(atPath: e) { return URL(fileURLWithPath: e) }
        if let b = bundled() { return b }
        return ["/opt/homebrew/bin/yt-dlp", "\(h)/.local/bin/yt-dlp", "/usr/local/bin/yt-dlp", "\(h)/bin/yt-dlp"].filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
    public struct Video: Sendable { public let id: String, title: String, channel: String, published: String, duration: Int, lines: [TranscriptLine], auto: Bool }
    public static func fetch(_ url: String, newest: Int = 5, tool: URL, skip: Set<String>) async throws -> [Video] {
        guard let u = URL(string: url), u.scheme?.hasPrefix("http") == true else { throw NuzevaError("That is not a channel or video address.") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nuzeva-yt-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: tmp) }
        let done = tmp.appendingPathComponent("archive.txt"); try skip.map { "youtube \($0)" }.joined(separator: "\n").write(to: done, atomically: true, encoding: .utf8)
        let p = Process(), err = Pipe(); p.executableURL = tool; p.currentDirectoryURL = tmp; p.standardOutput = FileHandle.nullDevice; p.standardError = err
        p.arguments = ["--skip-download", "--write-subs", "--write-auto-subs", "--sub-langs", "en.*,en", "--sub-format", "vtt", "--write-info-json", "--no-warnings", "--ignore-errors", "--download-archive", done.path, "--playlist-end", String(newest), "-o", "%(id)s.%(ext)s", "--", url]
        try p.run()
        let e = await Task.detached { let d = err.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self) }.value
        let files = (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? []
        let v = files.filter { $0.hasSuffix(".info.json") }.compactMap { f -> Video? in
            guard let j = try? JSON.parse(Data(contentsOf: tmp.appendingPathComponent(f))), let id = j["id"]?.string, let vtt = files.filter({ $0.hasPrefix(id + ".") && $0.hasSuffix(".vtt") }).sorted().first, let t = try? String(contentsOf: tmp.appendingPathComponent(vtt), encoding: .utf8) else { return nil }
            let l = Captions.parse(t), d = j["upload_date"]?.string ?? ""; guard !l.isEmpty else { return nil }
            return Video(id: id, title: j["title"]?.string ?? id, channel: j["channel"]?.string ?? j["uploader"]?.string ?? "Other", published: d.count == 8 ? "\(d.prefix(4))-\(d.dropFirst(4).prefix(2))-\(d.suffix(2))" : "", duration: j["duration"]?.int ?? 0, lines: l, auto: j["subtitles"]?.object.isEmpty ?? true)
        }
        if v.isEmpty, p.terminationStatus != 0 { throw NuzevaError(e.split(separator: "\n").last.map(String.init)?.clipped(200) ?? "yt-dlp failed") }
        return v
    }
}

public struct WikiArticle: Sendable, Identifiable, Equatable, Hashable { public var id: String { url }; public var title: String, url: String, abstract: String, text: String
    public init(title: String, url: String, abstract: String, text: String) { self.title = title; self.url = url; self.abstract = abstract; self.text = text }
}

/// The offline Wikipedia library: an adopted NuzeHub file (always read-only) and Nuzeva's own small file for articles you add.
public final class WikiLibrary: @unchecked Sendable {
    private let adopted: SQLite?, own: SQLite?
    public let adoptedPath: String?
    public init(adopted url: URL?, own file: URL?) {
        adopted = url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? try? SQLite($0, readOnly: true) : nil }; adoptedPath = adopted == nil ? nil : url?.path
        own = file.flatMap { try? SQLite($0) }
        _ = try? own?.run("CREATE TABLE IF NOT EXISTS articles(rowid INTEGER PRIMARY KEY, wid INTEGER, title TEXT UNIQUE, url TEXT, abstract TEXT, text TEXT)"); _ = try? own?.run("CREATE VIRTUAL TABLE IF NOT EXISTS wiki_fts USING fts5(title, abstract, text)")
    }
    public func count() -> Int { [adopted, own].compactMap { try? $0?.run("SELECT count(*) n FROM articles").first?.int("n") }.reduce(0, +) }
    public func search(_ q: String, limit: Int = 12) -> [WikiArticle] {
        let t = SearchIndex.terms(q); guard !t.isEmpty else { return [] }; var out: [WikiArticle] = []
        for db in [own, adopted].compactMap({ $0 }) {
            for m in [t.map { "\"\($0)\"" }.joined(separator: " "), t.map { "\"\($0)\"" }.joined(separator: " OR ")] where out.count < limit {
                for r in (try? db.run("SELECT a.title, a.url, a.abstract FROM wiki_fts JOIN articles a ON a.rowid = wiki_fts.rowid WHERE wiki_fts MATCH ? ORDER BY bm25(wiki_fts, 10.0, 4.0, 1.0) LIMIT ?", [.text(m), .int(Int64(limit))])) ?? [] {
                    let a = WikiArticle(title: r.text("title"), url: r.text("url"), abstract: r.text("abstract"), text: ""); if !out.contains(where: { $0.title == a.title }) { out.append(a) }
                }
            }
        }
        return Array(out.prefix(limit))
    }
    public func article(_ title: String) -> WikiArticle? {
        for db in [own, adopted].compactMap({ $0 }) { if let r = try? db.run("SELECT title, url, abstract, text FROM articles WHERE title = ? LIMIT 1", [.text(title)]).first { return WikiArticle(title: r.text("title"), url: r.text("url"), abstract: r.text("abstract"), text: r.text("text")) } }
        return nil
    }
    /// Fetches one article from Wikipedia and keeps it for offline use.
    public func add(_ title: String, http: HTTPFetching = HTTPClient.shared) async throws -> WikiArticle {
        guard let own else { throw NuzevaError("The library file cannot be written.") }
        let t = title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? title
        let j = try JSON.parse(try await http.get("https://en.wikipedia.org/w/api.php?action=query&format=json&formatversion=2&redirects=1&prop=extracts%7Cinfo&explaintext=1&inprop=url&titles=\(t)", headers: [:]))["query"]?["pages"]?[0]
        guard let j, let text = j["extract"]?.string, !text.isEmpty else { throw NuzevaError("Wikipedia has no article called \(title).") }
        let a = WikiArticle(title: j["title"]?.string ?? title, url: j["fullurl"]?.string ?? "https://en.wikipedia.org/wiki/\(t)", abstract: text.components(separatedBy: "\n").first?.clipped(600) ?? "", text: text)
        guard article(a.title) == nil else { return a }
        try own.transaction {
            _ = try own.run("INSERT INTO articles(wid, title, url, abstract, text) VALUES(?,?,?,?,?)", [.int(Int64(j["pageid"]?.int ?? 0)), .text(a.title), .text(a.url), .text(a.abstract), .text(a.text)])
            _ = try own.run("INSERT INTO wiki_fts(rowid, title, abstract, text) SELECT rowid, title, abstract, text FROM articles WHERE title = ?", [.text(a.title)])
        }
        return a
    }
}
