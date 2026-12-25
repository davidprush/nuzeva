import Foundation
import NuzevaCore
import NuzevaLibrary

/// The bundled yt-dlp, used only to list: the tracks of one video, or the videos of a channel or playlist. It never downloads captions here.
public enum YtDlpProbe {
    /// Warnings stay on, because YouTube's refusals arrive as warnings.
    static let trackOptions = ["--skip-download", "--ignore-no-formats-error", "--write-subs", "--write-auto-subs", "--dump-single-json", "--no-playlist"]
    static func listOptions(_ limit: Int) -> [String] { ["--flat-playlist", "--dump-single-json", "--playlist-end", String(limit), "--extractor-args", "youtubetab:approximate_date"] }
    public static func trackArguments(video: String, auth: YouTubeAuth) -> [String] { trackOptions + auth.cookieArguments + ["--", "\(InnerTubeClient.origin)/watch?v=\(video)"] }
    public static func listArguments(url: String, limit: Int, auth: YouTubeAuth) -> [String] { listOptions(limit) + auth.cookieArguments + ["--", url] }

    public struct Tracks: Sendable { public var refusal: TranscriptOutcome?, detail = "", tracks: [CaptionTrack] = [], title = "", channel = "", channelID = "", duration = 0, published = "", wasLive = false }

    /// Reads one video's --dump-single-json output together with its warnings.
    public static func read(_ run: YouTubeFetch.Run, auth: YouTubeAuth) -> Tracks {
        var r = Tracks()
        let said = PlayerAnswer.classify(words: run.stderr), words = YouTubeFetch.friendlyError(run.stderr, auth: auth)
        guard let j = try? JSON.parse(Data(run.stdout.utf8)), j["id"]?.string != nil else {
            r.refusal = run.timedOut ? .networkError : said ?? .networkError; r.detail = run.timedOut ? "yt-dlp took too long" : words; return r
        }
        r.title = j["title"]?.string ?? ""; r.channel = j["channel"]?.string ?? j["uploader"]?.string ?? ""; r.channelID = j["channel_id"]?.string ?? ""; r.duration = j["duration"]?.int ?? 0
        let live = j["live_status"]?.string ?? ""; r.wasLive = live == "was_live" || live == "post_live"
        if let t = j["timestamp"]?.double { r.published = Clock.day(Date(timeIntervalSince1970: t)) } else if let d = j["upload_date"]?.string, d.count == 8 { r.published = "\(d.prefix(4))-\(d.dropFirst(4).prefix(2))-\(d.suffix(2))" }
        var seen = Set<String>()
        for (key, auto) in [("subtitles", false), ("automatic_captions", true)] {
            for (lang, forms) in (j[key]?.object ?? [:]).sorted(by: { $0.key < $1.key }) where lang != "live_chat" {
                guard let u = forms.array.compactMap({ $0["url"]?.string }).compactMap(CaptionURL.allowed).first(where: { $0.contains("/timedtext") }) else { continue }
                let t = CaptionTrack(language: CaptionURL.query(u, "lang") ?? lang, auto: auto || CaptionURL.query(u, "kind") == "asr", url: u, isDefault: lang.hasSuffix("-orig"))
                if !t.isTranslated, seen.insert(t.label).inserted { r.tracks.append(t) }
            }
        }
        if !r.tracks.isEmpty { return r }
        if live == "is_live" || live == "is_upcoming" { r.refusal = .live; r.detail = live == "is_live" ? "The stream is live now." : "The video has not started yet."; return r }
        // No track, but yt-dlp warned about something, or the video had no playable formats: that is not proof of "no captions".
        if let said { r.refusal = said; r.detail = words } else if run.status != 0 || (j["formats"]?.array.isEmpty ?? true) { r.refusal = .networkError; r.detail = run.stderr.trimmed.isEmpty ? "yt-dlp could not play the video" : words }
        return r
    }

    public struct Listed: Sendable, Equatable {
        public var id: String, title: String
        /// From the feed this is exact. From a list it is YouTube's "5 days ago", which is never earlier than the real time.
        public var at: Date?, exact: Bool
        public init(id: String, title: String, at: Date? = nil, exact: Bool = false) { self.id = id; self.title = title; self.at = at; self.exact = exact }
    }
    public struct List: Sendable { public var refusal: TranscriptOutcome?, detail = "", title = "", channelID = "", videos: [Listed] = [] }

    public static func readList(_ run: YouTubeFetch.Run, auth: YouTubeAuth) -> List {
        var r = List()
        guard let j = try? JSON.parse(Data(run.stdout.utf8)), j["entries"] != nil else {
            r.refusal = run.timedOut ? .networkError : PlayerAnswer.classify(words: run.stderr) ?? .networkError; r.detail = run.timedOut ? "yt-dlp took too long" : YouTubeFetch.friendlyError(run.stderr, auth: auth); return r
        }
        r.channelID = j["channel_id"]?.string ?? ""; r.title = j["title"]?.string ?? ""
        if let id = j["id"]?.string, id.hasPrefix("UC") || id.hasPrefix("@") { r.title = j["channel"]?.string ?? r.title }
        r.videos = (j["entries"]?.array ?? []).compactMap { e in e["id"]?.string.map { Listed(id: $0, title: e["title"]?.string ?? $0, at: e["timestamp"]?.double.map { Date(timeIntervalSince1970: $0) }) } }.filter { YTRefs.isID($0.id, 11) }
        if r.videos.isEmpty, let said = PlayerAnswer.classify(words: run.stderr) { r.refusal = said; r.detail = YouTubeFetch.friendlyError(run.stderr, auth: auth) }
        return r
    }
}
