import Foundation
import NuzevaCore
import NuzevaBrain
import NuzevaStore
import NuzevaLibrary

/// What yt-dlp brought back for one video.
public struct YTTVideo: Sendable, Equatable {
    public var id: String, title: String, channel: String, channelID: String, published: String, duration: Int, language: String, auto: Bool, lines: [TranscriptLine]
}

public struct YTTFetch: Sendable {
    public var videos: [YTTVideo] = []
    /// Videos that were listed but had no captions Nuzeva could read.
    public var missing: [(id: String, title: String)] = []
    public var playlistTitle: String?
    public var channelTitle: String?
    public var error: String?
}

/// Fetches captions with yt-dlp if it is installed. Nuzeva does not install it. Caption files are parsed by the Library's parser.
public enum YTTDownloader {
    public static func find() -> URL? { YtDlp.find() }

    static func langPattern(_ langs: [String]) -> String {
        let l = langs.map { $0.trimmed }.filter { !$0.isEmpty && $0.range(of: #"^[A-Za-z-]{2,12}$"#, options: .regularExpression) != nil }
        return (l.isEmpty ? ["en"] : l).flatMap { [$0, "\($0).*", "\($0)-orig"] }.joined(separator: ",")
    }

    /// Lists and fetches up to LIMIT videos of a video, playlist or channel address, skipping ids in SKIP.
    public static func fetch(_ ref: YTRef, limit: Int, languages: [String], tool: URL, skip: Set<String>) async -> YTTFetch {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nuzeva-ytt-\(UUID().uuidString)")
        var result = YTTFetch()
        do { try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true) } catch { result.error = error.localizedDescription; return result }
        defer { try? FileManager.default.removeItem(at: tmp) }
        let done = tmp.appendingPathComponent("archive.txt")
        try? skip.map { "youtube \($0)" }.joined(separator: "\n").write(to: done, atomically: true, encoding: .utf8)
        let p = Process(), err = Pipe(); p.executableURL = tool; p.currentDirectoryURL = tmp; p.standardOutput = FileHandle.nullDevice; p.standardError = err
        var args = ["--skip-download", "--write-subs", "--write-auto-subs", "--sub-langs", langPattern(languages), "--sub-format", "vtt", "--write-info-json", "--no-warnings", "--ignore-errors", "--download-archive", done.path]
        if ref.kind != .video { args += ["--playlist-end", String(max(1, limit))] }
        p.arguments = args + ["-o", "%(id)s.%(ext)s", "--", ref.url]
        do { try p.run() } catch { result.error = "yt-dlp could not start: \(error.localizedDescription)"; return result }
        // Drain stderr while the tool runs, then poll for its exit. waitUntilExit can hang when called from a Swift concurrency thread.
        let reader = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }
        let deadline = Date().addingTimeInterval(900)
        while p.isRunning, Date() < deadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        if p.isRunning { p.terminate() }
        let e = String(decoding: await reader.value, as: UTF8.self)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? []).sorted()
        let order = languages.map { $0.lowercased() }
        for f in files where f.hasSuffix(".info.json") {
            guard let j = try? JSON.parse(Data(contentsOf: tmp.appendingPathComponent(f))) else { continue }
            if j["_type"]?.string == "playlist" { continue }
            guard let id = j["id"]?.string else { continue }
            if result.playlistTitle == nil { result.playlistTitle = j["playlist_title"]?.string ?? j["playlist"]?.string }
            if result.channelTitle == nil { result.channelTitle = j["channel"]?.string ?? j["uploader"]?.string }
            let vtts = files.filter { $0.hasPrefix(id + ".") && $0.hasSuffix(".vtt") }
            // Prefer a language in the requested order.
            let pick = vtts.min { a, b in rank(a, id, order) < rank(b, id, order) }
            guard let pick, let t = try? String(contentsOf: tmp.appendingPathComponent(pick), encoding: .utf8) else { result.missing.append((id, j["title"]?.string ?? id)); continue }
            let lines = Captions.parse(t)
            guard !lines.isEmpty else { result.missing.append((id, j["title"]?.string ?? id)); continue }
            let d = j["upload_date"]?.string ?? ""
            let lang = String(pick.dropFirst(id.count + 1).dropLast(4))
            let manual = !(j["subtitles"]?.object.isEmpty ?? true) && (j["subtitles"]?.object.keys.contains(lang) ?? false)
            result.videos.append(YTTVideo(id: id, title: j["title"]?.string ?? id, channel: j["channel"]?.string ?? j["uploader"]?.string ?? "Other", channelID: j["channel_id"]?.string ?? "", published: d.count == 8 ? "\(d.prefix(4))-\(d.dropFirst(4).prefix(2))-\(d.suffix(2))" : "", duration: j["duration"]?.int ?? 0, language: lang, auto: !manual, lines: lines))
        }
        if result.videos.isEmpty, result.missing.isEmpty, p.terminationStatus != 0 { result.error = e.split(separator: "\n").last.map(String.init)?.clipped(200) ?? "yt-dlp failed" }
        return result
    }
    static func rank(_ f: String, _ id: String, _ order: [String]) -> Int {
        let lang = String(f.dropFirst(id.count + 1).dropLast(4)).lowercased()
        return (order.firstIndex { lang == $0 || lang.hasPrefix($0) } ?? order.count) * 2
    }
}

public struct YTTSaveResult: Sendable { public var saved: [String] = [], already: [String] = [] }

/// Writes transcript notes in the Library's existing format, so adopted transcripts and new ones read the same.
public enum YTTNotes {
    public static let oneOffFolder = "30 Resources/YouTube/One-Off"

    /// Video ids already in the vault.
    public static func have(_ vault: Vault) -> Set<String> {
        var s: Set<String> = []
        for p in ((try? vault.scan()) ?? [:]).keys where p.hasPrefix(TranscriptNotes.folder + "/") && p.hasSuffix(".md") { if let id = (try? vault.text(p)).flatMap({ FrontMatter($0).string("video_id") }) { s.insert(id) } }
        return s
    }

    /// Saves one video once. An existing note for that video is left exactly as it is.
    public static func save(_ v: YTTVideo, vault: Vault, have: inout Set<String>, oneOff: Bool, playlist: String?) throws -> String? {
        guard !have.contains(v.id) else { return nil }
        var text = TranscriptNotes.note(id: v.id, title: v.title, channel: v.channel, published: v.published, duration: v.duration, origin: v.auto ? "yt-dlp-auto" : "yt-dlp", lines: v.lines)
        var f = FrontMatter(text)
        if !v.language.isEmpty { f.set("language", v.language) }
        if let playlist { f.set("playlist_id", playlist) }
        if oneOff { f.set("ytt_origin", "one-off"); f.set("tags", Array(Set(f.list("tags") + ["one-off"])).sorted()) }
        text = f.text
        let folder = oneOff ? oneOffFolder : "\(TranscriptNotes.folder)/\(VaultRules.fileName(v.channel))"
        let p = vault.newPath(folder: folder, title: v.title)
        _ = try vault.save(Data(text.utf8), to: p, expected: nil)
        have.insert(v.id); return p
    }
}
