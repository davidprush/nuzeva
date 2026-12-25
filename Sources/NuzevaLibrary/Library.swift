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
    /// Reads any caption file Nuzeva knows into readable lines, or none when it has no text.
    public static func parse(_ s: String) -> [TranscriptLine] { ((try? CaptionFormats.parse(s)).map(CaptionFormats.lines)) ?? [] }
}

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

/// Finds the yt-dlp tool. Every download goes through NuzevaYTT.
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
}
