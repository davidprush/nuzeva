import Foundation
import NuzevaCore
import NuzevaLibrary

/// Finds the videos of a channel or playlist: YouTube's feed first, which costs one request, and yt-dlp's list for the first run, for gaps and for backfills.
struct YTTDiscovery: Sendable {
    let gate: YTTGate, tool: URL?, auth: YouTubeAuth, extractor: YTTExtractor
    struct Feed: Sendable, Equatable { var title = "", channelID = "", videos: [YtDlpProbe.Listed] = [] }
    struct Found: Sendable { var title = "", channelID = "", videos: [YtDlpProbe.Listed] = [], listed = false, refusal: TranscriptOutcome?, detail = "" }
    /// How far back a backfill lists each tab.
    static let backfillLimit = 300

    /// Reads a feeds/videos.xml body.
    static func readFeed(_ data: Data) -> Feed? {
        final class R: NSObject, XMLParserDelegate {
            var f = Feed(), entry = false, author = false, text = "", id = "", title = "", at = ""
            func parser(_ p: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) { text = ""; if n == "entry" { entry = true; id = ""; title = ""; at = "" }; if n == "author" { author = true } }
            func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
            func parser(_ p: XMLParser, didEndElement n: String, namespaceURI: String?, qualifiedName: String?) {
                let t = text.trimmed; text = ""
                switch n {
                case "entry": entry = false; if YTRefs.isID(id, 11) { f.videos.append(.init(id: id, title: title, at: Clock.date(at), exact: true)) }
                case "author": author = false
                case "title" where !author: if entry { if title.isEmpty { title = t } } else { f.title = t }
                case "yt:videoId": id = t
                case "yt:channelId": if t.hasPrefix("UC") { f.channelID = t }
                case "published": if entry { at = t }
                default: break
                }
            }
        }
        let r = R(), p = XMLParser(data: data); p.delegate = r; p.shouldResolveExternalEntities = false
        return p.parse() ? r.f : nil
    }

    /// The channel id behind an @handle, from the channel's own page.
    static func channelID(inPage html: String) -> String? { html.matches(#""externalId":"(UC[A-Za-z0-9_-]{22})""#).first?[1] ?? html.matches(#"channel_id=(UC[A-Za-z0-9_-]{22})"#).first?[1] }
    func channelID(_ ref: YTRef) async -> String? {
        if ref.id.hasPrefix("UC"), ref.id.count == 24 { return ref.id }
        let page = ref.url.hasSuffix("/videos") ? String(ref.url.dropLast(7)) : ref.url
        guard let a = try? await gate.send(YTRequest(url: page, headers: ["User-Agent": InnerTubeClient.browser, "Accept-Language": "en-US,en;q=0.9"])), a.status == 200 else { return nil }
        return Self.channelID(inPage: a.text)
    }
    func feed(_ ref: YTRef, channelID: String?) async -> Feed? {
        guard let q = ref.kind == .playlist ? "playlist_id=\(ref.id)" : channelID.map({ "channel_id=\($0)" }), let a = try? await gate.send(YTRequest(url: "\(InnerTubeClient.origin)/feeds/videos.xml?\(q)", headers: ["User-Agent": InnerTubeClient.browser])), a.status == 200 else { return nil }
        return Self.readFeed(a.body)
    }
    /// yt-dlp's list. The sign-in is used only if YouTube answers the plain call with a bot check.
    func list(_ url: String, limit: Int) async -> YtDlpProbe.List {
        var r = YtDlpProbe.List(); guard let tool else { r.refusal = .networkError; r.detail = "yt-dlp is not on this Mac"; return r }
        for a in auth.usesCookies ? [YouTubeAuth.none, auth] : [.none] {
            do { try await gate.wait(cost: 1 + limit / 30) } catch { r.refusal = .rateLimited; r.detail = "Nuzeva's own limit of requests per hour was reached."; return r }
            r = YtDlpProbe.readList(await YouTubeFetch.runOnce(tool: tool, arguments: YtDlpProbe.listArguments(url: url, limit: limit, auth: a), timeout: 180), auth: a)
            if r.refusal != .botCheck { break }
        }
        return r
    }

    /// Everything new in REF. KNOWN tells which videos are already in the vault or the queue. SINCE asks for every video from that day on.
    func find(_ ref: YTRef, state: YTTQueueFile.Source, newest: Int, since: String?, known: (String) -> Bool) async -> Found {
        var out = Found(); let id = state.channelID.isEmpty ? (ref.kind == .channel ? await channelID(ref) : nil) : state.channelID
        out.channelID = id ?? ""
        let f = await feed(ref, channelID: id)
        if let f { out.title = f.title; out.videos = f.videos; if out.channelID.isEmpty, ref.kind == .channel { out.channelID = f.channelID } }
        // The feed holds the newest 15. The list is needed the first time, for a backfill, and when none of the 15 is known, because some may have been missed.
        let gap = f.map { !$0.videos.isEmpty && !$0.videos.contains { known($0.id) } } ?? true
        if state.listed == nil || since != nil || gap {
            let base = ref.url.hasSuffix("/videos") ? String(ref.url.dropLast(7)) : nil
            var have = Set(out.videos.map(\.id)), tabs: [[YtDlpProbe.Listed]] = []
            for (i, url) in ([ref.url] + (since != nil && base != nil ? [base! + "/shorts", base! + "/streams"] : [])).enumerated() {
                let l = await list(url, limit: since == nil ? newest : Self.backfillLimit)
                // A channel without Shorts or streams has no such tab, which is not a failure.
                if let r = l.refusal { if i == 0 || r.refused { out.refusal = r; out.detail = l.detail }; continue }
                if i == 0 { out.listed = true; if out.title.isEmpty { out.title = l.title } }
                tabs.append(l.videos.filter { have.insert($0.id).inserted })
            }
            // The feed alone is still a good answer when yt-dlp is missing.
            if tool == nil, f != nil, since == nil { out.refusal = nil; out.listed = true }
            if let since { out.videos = await from(since, out.videos, now: gate.pace.now()); for t in tabs { out.videos += await from(since, t, now: gate.pace.now()) } } else { out.videos += tabs.flatMap { $0 } }
        }
        return out
    }

    /// Keeps the videos published on DAY or later. "2 weeks ago" can mean 20 days, so a doubtful date is looked up. A tab is newest first,
    /// so after three videos in a row that are too old, the undated ones that follow are left out.
    func from(_ day: String, _ videos: [YtDlpProbe.Listed], now: Date) async -> [YtDlpProbe.Listed] {
        var out: [YtDlpProbe.Listed] = [], old = 0
        for v in videos {
            if v.exact, let t = v.at { if Clock.day(t) >= day { out.append(v) }; continue }
            if let t = v.at {
                if Clock.day(t) < day { continue }
                let age = now.timeIntervalSince(t) / 86400, step = age < 7 ? 1.0 : age < 30 ? 7 : age < 365 ? 31 : 366
                if Clock.day(t.addingTimeInterval(-step * 86400)) >= day { out.append(v); continue }
            } else if old >= 3 { continue }
            let d = await extractor.published(v.id)
            if d.isEmpty { out.append(v) } else if d >= day { old = 0; var x = v; x.at = Clock.date(d); x.exact = x.at != nil; out.append(x) } else { old += 1 }
        }
        return out
    }
}
