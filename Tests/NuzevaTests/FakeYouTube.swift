import Foundation
import NuzevaCore
import NuzevaLibrary
import NuzevaYTT

/// YouTube without the network: channel pages, feeds, player answers and caption files. Each test changes only what it is about.
final class FakeYouTube: YTTransport, @unchecked Sendable {
    struct Video { var title: String, day: String, channel: String, tracks: [(String, Bool)], live = "", status = "OK", reason = ""
        init(_ t: String, _ day: String, channel: String = "Fixture Channel", tracks: [(String, Bool)] = [("en", false)], live: String = "", status: String = "OK", reason: String = "") { title = t; self.day = day; self.channel = channel; self.tracks = tracks; self.live = live; self.status = status; self.reason = reason } }
    private let lock = NSLock()
    private var calls: [String] = []
    var videos: [String: Video], channelID = "UCfixturefixturefixture0"
    /// Replaces an answer: client name and video id, or the caption address. nil keeps the usual answer.
    var player: ((String, String) -> YTResponse?)?, caption: ((String) -> YTResponse?)?, feedStatus = 200, offline = false
    init(_ v: [String: Video]) { videos = v }
    /// "player ANDROID id", "caption address", "feed", "page", "watch id".
    var log: [String] { lock.withLock { calls } }
    var order: [(String, String)] { videos.sorted { $0.key < $1.key }.map { ($0.key, $0.value.title) } }
    func count(_ s: String) -> Int { log.filter { $0.hasPrefix(s) }.count }

    static func json(_ o: Any) -> YTResponse { YTResponse(status: 200, body: try! JSONSerialization.data(withJSONObject: o)) }
    static func answer(status: String, reason: String) -> YTResponse { json(["playabilityStatus": ["status": status, "reason": reason]]) }
    static let bot = answer(status: "LOGIN_REQUIRED", reason: "Sign in to confirm you\u{2019}re not a bot")
    func body(_ id: String, web: Bool = false) -> [String: Any] {
        guard let v = videos[id] else { return ["playabilityStatus": ["status": "ERROR", "reason": "Video unavailable"]] }
        var d: [String: Any] = ["videoId": id, "title": v.title, "author": v.channel, "channelId": channelID, "lengthSeconds": "125"]; if v.live == "live" { d["isLive"] = true }; if v.live == "upcoming" { d["isUpcoming"] = true }; if v.live == "was" { d["isLiveContent"] = true }
        var o: [String: Any] = ["playabilityStatus": ["status": v.status, "reason": v.reason], "videoDetails": d]
        if !v.tracks.isEmpty { o["captions"] = ["playerCaptionsTracklistRenderer": ["captionTracks": v.tracks.map { l, auto -> [String: Any] in var t: [String: Any] = ["languageCode": l, "baseUrl": "https://www.youtube.com/api/timedtext?v=\(id)&lang=\(l)\(auto ? "&kind=asr" : "")&fmt=srv3"]; if auto { t["kind"] = "asr" }; return t }]] }
        if web { o["microformat"] = ["playerMicroformatRenderer": ["publishDate": v.day]] }
        return o
    }
    static func captions(_ title: String) -> YTResponse { json(["events": [["tStartMs": 1000, "dDurationMs": 2000, "segs": [["utf8": "Welcome to \(title)."]]], ["tStartMs": 4000, "dDurationMs": 2000, "segs": [["utf8": "The glacier is melting fast."]]], ["tStartMs": 65000, "dDurationMs": 3000, "segs": [["utf8": "Thanks for watching."]]]]]) }

    func send(_ r: YTRequest) async throws -> YTResponse {
        if offline { throw URLError(.notConnectedToInternet) }
        let u = r.url, q = { (n: String) in CaptionURL.query(u, n) ?? "" }
        if u.contains("/youtubei/v1/player") {
            let j = try JSON.parse(r.body ?? Data()), c = j["context"]?["client"]?["clientName"]?.string ?? "", id = j["videoId"]?.string ?? ""; note("player \(c) \(id)")
            return player?(c, id) ?? Self.json(body(id, web: c == "WEB"))
        }
        if u.contains("/api/timedtext") { note("caption \(u)"); return caption?(u) ?? Self.captions(videos[q("v")]?.title ?? "") }
        if u.contains("/feeds/videos.xml") {
            note("feed"); guard feedStatus == 200 else { return YTResponse(status: feedStatus) }
            let e = videos.sorted { ($0.value.day, $0.key) > ($1.value.day, $1.key) }.map { "<entry><yt:videoId>\($0.key)</yt:videoId><yt:channelId>\(channelID)</yt:channelId><title>\($0.value.title)</title><author><name>Fixture Channel</name></author><published>\($0.value.day)T12:00:00+00:00</published></entry>" }.joined()
            return YTResponse(status: 200, body: Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?><feed xmlns:yt=\"http://www.youtube.com/xml/schemas/2015\" xmlns=\"http://www.w3.org/2005/Atom\"><title>Fixture Channel</title>\(e)</feed>".utf8))
        }
        if u.contains("/watch?v=") { note("watch \(q("v"))"); let a = player?("WEBPAGE", q("v")) ?? Self.json(body(q("v"), web: true)); return a.status == 200 ? YTResponse(status: 200, body: Data("<html><script>var ytInitialPlayerResponse = ".utf8) + a.body + Data(";var x = {};</script></html>".utf8)) : a }
        note("page"); return YTResponse(status: 200, body: Data("<html>{\"externalId\":\"\(channelID)\"}</html>".utf8))
    }
    private func note(_ s: String) { lock.withLock { calls.append(s) } }
}

/// A clock the test moves.
final class TestClock: @unchecked Sendable { private let l = NSLock(); private var t: Date; init(_ d: Date = Date()) { t = d }; var now: Date { l.withLock { t } }; func add(_ s: Double) { l.withLock { t += s } } }
extension YTTPace { static func test(_ c: TestClock? = nil) -> YTTPace { var p = YTTPace(); p.gap = 0; p.jitter = 0; if let c { p.now = { c.now }; p.sleep = { c.add($0) } }; return p } }

/// A stand-in for yt-dlp. It answers a list with LIST, and one video with TRACKS after printing ERR, or only prints ERR and fails. Its arguments go to args.log.
func fakeYtDlp(_ dir: URL, list: [(String, String)] = [], title: String = "Fixture Channel", tracks: String = "", err: String = "", cookiesTracks: String = "") throws -> URL {
    let tool = dir.appendingPathComponent("fake-yt-dlp-\(UUID().uuidString.prefix(6))"), log = dir.appendingPathComponent("args.log")
    var s = "#!/bin/sh\necho \"$@\" >> '\(log.path)'\nend=999; flat=0; cookies=0\nwhile [ $# -gt 0 ]; do case \"$1\" in --playlist-end) end=$2; shift;; --flat-playlist) flat=1;; --cookies|--cookies-from-browser) cookies=1;; esac; shift; done\nif [ $flat = 1 ]; then n=0; sep=''\nprintf '{\"id\":\"PLx\",\"title\":\"\(title)\",\"entries\":['\n"
    for (id, t) in list { s += "if [ $n -lt $end ]; then printf \"$sep\"; printf '{\"id\":\"\(id)\",\"title\":\"\(t)\"}'; sep=','; fi; n=$((n+1))\n" }
    s += "printf ']}'; exit 0; fi\n"
    if !cookiesTracks.isEmpty { s += "if [ $cookies = 1 ]; then cat <<'EOT'\n\(cookiesTracks)\nEOT\nexit 0; fi\n" }
    if !err.isEmpty { s += "cat >&2 <<'EOT'\n\(err)\nEOT\n" }
    s += tracks.isEmpty ? "exit 1\n" : "cat <<'EOT'\n\(tracks)\nEOT\n"
    put(s, tool); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path); return tool
}
