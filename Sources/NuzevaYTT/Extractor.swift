import Foundation
import NuzevaCore
import NuzevaLibrary

/// Gets one video's transcript. Tier 1 is YouTube's own app clients (no sign-in, no yt-dlp), tier 2 lists tracks with yt-dlp, tier 3 reads the
/// watch page, and tier 4 uses yt-dlp with the YouTube sign-in, only if it is set and only after a bot check.
public struct YTTExtractor: Sendable {
    let gate: YTTGate, tool: URL?, auth: YouTubeAuth, languages: [String]
    public init(gate: YTTGate, tool: URL?, auth: YouTubeAuth, languages: [String]) { self.gate = gate; self.tool = tool; self.auth = auth; self.languages = languages }
    /// Tracks tried per client before moving to the next one.
    static let tracksPerClient = 3
    /// yt-dlp makes several requests of its own for one video.
    static let ytDlpCost = 4

    private struct Seen { var tracks: [CaptionTrack], title: String, channel: String, channelID: String, duration: Int, published: String, wasLive: Bool }

    public func fetch(_ id: String) async -> YTTVideoResult {
        var r = YTTVideoResult(.networkError)
        do {
            for c in InnerTubeClient.captionOrder {
                if await gate.isResting(c.name) { continue }
                if let done = try await player(id, .innertube, c.name, agent: c.userAgent, c.playerRequest(id), &r, read: { (try? JSON.parse($0.body)).flatMap(PlayerAnswer.init(json:)) }) { return done }
            }
            // Two clients that agree a video is private or removed, with no refusal among them, need no further tries.
            if r.attempts.filter({ $0.outcome == .restricted }).count >= 2, !r.attempts.contains(where: \.outcome.refused) { return Self.verdict(r) }
            if let tool, !(await gate.isResting("yt-dlp")), let done = try await probe(id, tool, .ytDlp, .none, &r) { return done }
            let page = YTRequest(url: "\(InnerTubeClient.origin)/watch?v=\(id)&hl=en&bpctr=9999999999&has_verified=1", headers: ["User-Agent": InnerTubeClient.browser, "Accept-Language": "en-US,en;q=0.9"])
            if !(await gate.isResting("WEB")), let done = try await player(id, .watchPage, "WEB", agent: InnerTubeClient.browser, page, &r, read: { PlayerAnswer.fromWatchPage($0.text) }) { return done }
            if let tool, auth.usesCookies, r.attempts.contains(where: { $0.outcome == .botCheck }), let done = try await probe(id, tool, .signIn, auth, &r) { return done }
        } catch let e as YTTHourlyLimit {
            var x = YTTVideoResult(.rateLimited, "Nuzeva's own limit of requests per hour was reached."); x.attempts = r.attempts; x.waitUntil = e.until; return x
        } catch { r.attempts.append(YTTAttempt(.innertube, "", .networkError, error.localizedDescription.clipped(160))) }
        if r.attempts.isEmpty, r.confirmedBy.isEmpty {
            var x = YTTVideoResult(.rateLimited, "Every method is resting after YouTube refused requests."); x.waitUntil = await gate.limits.resting(gate.pace.now()).map(\.until).min() ?? gate.pace.now().addingTimeInterval(gate.pace.restBase); return x
        }
        return Self.verdict(r)
    }

    /// The most useful truth when nothing was saved. A refusal that may pass outranks an answer about the video.
    static func verdict(_ r: YTTVideoResult) -> YTTVideoResult {
        var x = r; let restricted = r.attempts.filter { $0.outcome == .restricted }.count
        // A client that listed tracks knows more than one that was turned away at the door.
        let order: [(YTTAttempt) -> Bool] = [{ !$0.track.isEmpty && $0.outcome == .rateLimited }, { $0.outcome == .botCheck }, { $0.outcome == .rateLimited }, { $0.outcome == .needsPOToken },
            // One client that cannot open a video is not proof while others failed for their own reasons.
            { $0.outcome == .restricted && (restricted >= 2 || restricted == r.attempts.count) }]
        let a = order.lazy.compactMap { f in r.attempts.first(where: f) }.first ?? r.attempts.last { $0.outcome == .networkError }
        if let a { x.outcome = a.outcome; x.detail = a.detail; x.tier = a.tier; x.client = a.client; x.track = a.track }
        else { x.outcome = .networkError; x.detail = "Only one client could check this video, so \u{201C}no captions\u{201D} is not confirmed."; x.client = r.confirmedBy.first ?? "" }
        return x
    }

    private func player(_ id: String, _ tier: YTTTier, _ client: String, agent: String, _ q: YTRequest, _ r: inout YTTVideoResult, read: (YTResponse) -> PlayerAnswer?) async throws -> YTTVideoResult? {
        let a: YTResponse
        do { a = try await gate.send(q) } catch let e as YTTHourlyLimit { throw e } catch { r.attempts.append(YTTAttempt(tier, client, .networkError, error.localizedDescription.clipped(160))); return nil }
        if a.status == 429 { await gate.refused(client); r.attempts.append(YTTAttempt(tier, client, .rateLimited, "YouTube answered 429, too many requests")); return nil }
        guard a.status == 200, let p = read(a) else {
            let t = a.text.lowercased(), o = PlayerAnswer.botWords.contains(where: t.contains) ? TranscriptOutcome.botCheck : .networkError
            if o.refused { await gate.refused(client) }
            r.attempts.append(YTTAttempt(tier, client, o, a.status == 200 ? "YouTube's answer could not be read" : "YouTube answered \(a.status)")); return nil
        }
        if r.title.isEmpty { r.title = p.title }
        if let o = p.refusal {
            if o.refused { await gate.refused(client) } else { await gate.accepted(client) }
            r.attempts.append(YTTAttempt(tier, client, o, p.reason.clipped(160)))
            if o == .live { var x = r; x.outcome = .live; x.detail = p.reason; x.tier = tier; x.client = client; return x }
            return nil
        }
        return try await use(id, tier, client, agent: agent, Seen(tracks: p.tracks, title: p.title, channel: p.channel, channelID: p.channelID, duration: p.duration, published: p.published, wasLive: p.wasLive), &r)
    }

    private func probe(_ id: String, _ tool: URL, _ tier: YTTTier, _ auth: YouTubeAuth, _ r: inout YTTVideoResult) async throws -> YTTVideoResult? {
        try await gate.wait(cost: Self.ytDlpCost)
        let run = await YouTubeFetch.runOnce(tool: tool, arguments: YtDlpProbe.trackArguments(video: id, auth: auth), timeout: 120), p = YtDlpProbe.read(run, auth: auth), name = "yt-dlp"
        if r.title.isEmpty { r.title = p.title }
        if let o = p.refusal {
            // A sign-in that is refused does not rest the cookie-free tier.
            if tier == .ytDlp { if o.refused { await gate.refused(name) } else { await gate.accepted(name) } }
            r.attempts.append(YTTAttempt(tier, name, o, p.detail.clipped(260)))
            if o == .live { var x = r; x.outcome = .live; x.detail = p.detail; x.tier = tier; x.client = name; return x }
            return nil
        }
        return try await use(id, tier, name, agent: InnerTubeClient.browser, Seen(tracks: p.tracks, title: p.title, channel: p.channel, channelID: p.channelID, duration: p.duration, published: p.published, wasLive: p.wasLive), &r)
    }

    /// Downloads the best original track itself. When one is refused, the next original track is tried before the next client.
    private func use(_ id: String, _ tier: YTTTier, _ client: String, agent: String, _ s: Seen, _ r: inout YTTVideoResult) async throws -> YTTVideoResult? {
        if s.wasLive { r.wasLive = true }
        guard !s.tracks.isEmpty else {
            await gate.accepted(client); if !r.confirmedBy.contains(client) { r.confirmedBy.append(client) }
            r.attempts.append(YTTAttempt(tier, client, .noCaptions, "The video plays and has no caption track"))
            guard r.confirmedBy.count >= 2 else { return nil }
            var x = r; x.outcome = .noCaptions; x.detail = "\(r.confirmedBy.joined(separator: " and ")) both say the video plays and has no caption track."; x.tier = tier; x.client = r.confirmedBy.joined(separator: " + "); return x
        }
        let order = TrackPicker.order(s.tracks, languages: languages)
        var limited = 0, tried = 0
        for t in order.filter({ !$0.needsPOToken }).prefix(Self.tracksPerClient) {
            tried += 1
            let a: YTResponse
            do { a = try await gate.send(YTRequest(url: CaptionURL.with(format: "json3", t.url), headers: ["User-Agent": agent, "Accept-Language": "en-US,en;q=0.9"])) } catch let e as YTTHourlyLimit { throw e } catch { r.attempts.append(YTTAttempt(tier, client, track: t.label, .networkError, error.localizedDescription.clipped(160))); continue }
            if a.status == 429 { limited += 1; r.attempts.append(YTTAttempt(tier, client, track: t.label, .rateLimited, "YouTube answered 429 for this track")); continue }
            guard a.status == 200 else { r.attempts.append(YTTAttempt(tier, client, track: t.label, .networkError, "YouTube answered \(a.status) for this track")); continue }
            // YouTube sends an empty file when it wants a PO token.
            if a.text.trimmed.isEmpty { r.attempts.append(YTTAttempt(tier, client, track: t.label, .needsPOToken, "YouTube sent an empty caption file")); continue }
            let segments: [CaptionSegment]
            do { segments = try CaptionFormats.parse(a.text) } catch { r.attempts.append(YTTAttempt(tier, client, track: t.label, .networkError, "The caption file could not be read: \(error.localizedDescription)")); continue }
            await gate.accepted(client)
            r.attempts.append(YTTAttempt(tier, client, track: t.label, .saved, "\(segments.count) lines"))
            var x = r; x.outcome = .saved; x.detail = ""; x.tier = tier; x.client = client; x.track = t.label
            x.video = YTTVideo(id: id, title: s.title.isEmpty ? id : s.title, channel: s.channel.isEmpty ? "Other" : s.channel, channelID: s.channelID, published: s.published, duration: s.duration, language: t.language, auto: t.auto, source: tier.source(auto: t.auto), lines: CaptionFormats.lines(segments))
            return x
        }
        if tried == 0 { r.attempts.append(YTTAttempt(tier, client, track: order.first?.label ?? "", .needsPOToken, order.isEmpty ? "Only translated tracks were offered" : "YouTube wants a PO token for these captions")) }
        if tried > 0, limited == tried { await gate.refused(client) } else { await gate.accepted(client) }
        return nil
    }

    /// The exact publish day. YouTube's web client gives it even when it refuses to play the video.
    public func published(_ id: String) async -> String {
        guard let a = try? await gate.send(InnerTubeClient.web.playerRequest(id)), a.status == 200, let j = try? JSON.parse(a.body), let p = PlayerAnswer(json: j) else { return "" }
        return p.published
    }
}
