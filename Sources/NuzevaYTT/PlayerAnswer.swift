import Foundation
import NuzevaCore

/// A YouTube player answer, from InnerTube or from the watch page.
public struct PlayerAnswer: Sendable {
    /// nil when the video plays.
    public var refusal: TranscriptOutcome?
    public var reason = ""
    public var tracks: [CaptionTrack] = []
    public var title = "", channel = "", channelID = "", duration = 0, published = "", wasLive = false

    public init?(json j: JSON) {
        guard !j.object.isEmpty else { return nil }
        let d = j["videoDetails"], p = j["playabilityStatus"], m = j["microformat"]?["playerMicroformatRenderer"]
        title = d?["title"]?.string ?? ""; channel = d?["author"]?.string ?? ""; channelID = d?["channelId"]?.string ?? ""; duration = d?["lengthSeconds"]?.int ?? 0
        published = Self.day(m?["publishDate"]?.string ?? m?["uploadDate"]?.string ?? ""); wasLive = d?["isLiveContent"]?.bool ?? false
        let status = p?["status"]?.string ?? ""
        reason = [p?["reason"]?.string, p?["messages"]?.array.first?.string].compactMap { $0 }.first ?? ""
        if status == "OK" {
            if d?["isLive"]?.bool == true { refusal = .live; reason = "The stream is live now." } else if d?["isUpcoming"]?.bool == true { refusal = .live; reason = "The video has not started yet." }
        } else { refusal = Self.classify(status: status, reason: reason); if reason.isEmpty { reason = status.isEmpty ? "YouTube sent no playability status." : "YouTube answered \(status)." } }
        let list = j["captions"]?["playerCaptionsTracklistRenderer"], audio = list?["audioTracks"]?.array ?? [], at = list?["defaultAudioTrackIndex"]?.int ?? 0
        let own = Set((audio.indices.contains(at) ? audio[at]["captionTrackIndices"]?.array ?? [] : []).compactMap(\.int))
        for (i, t) in (list?["captionTracks"]?.array ?? []).enumerated() {
            guard let u = t["baseUrl"]?.string.flatMap(CaptionURL.allowed) else { continue }
            tracks.append(CaptionTrack(language: t["languageCode"]?.string ?? "", auto: t["kind"]?.string == "asr", url: u, isDefault: own.contains(i)))
        }
    }

    /// The day in this Mac's time zone for a full date, or the day as given.
    static func day(_ s: String) -> String {
        if s.count > 10, let d = ISO8601DateFormatter().date(from: s) { return Clock.day(d) }
        return String(s.prefix(10))
    }

    static let botWords = ["not a bot", "unusual traffic", "automated queries"]
    static let limitWords = ["error 429", "http 429", "status 429", "too many requests", "rate-limited", "rate limited"]
    static let restrictedWords = ["private video", "video is private", "members-only", "members only", "join this channel", "confirm your age", "age-restricted", "age restricted", "inappropriate", "premium", "requires payment", "not available in your country", "not made this video available", "blocked it", "video unavailable", "video is unavailable", "video is not available", "no longer available", "has been removed", "terminated", "does not exist", "copyright"]
    static let liveWords = ["premieres in", "premiere will begin", "live event will begin", "live stream recording is not available", "is offline", "is upcoming", "will begin in"]

    /// Reads a refusal from YouTube's or yt-dlp's words. nil when the words do not say.
    public static func classify(words raw: String) -> TranscriptOutcome? {
        let s = raw.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        if botWords.contains(where: s.contains) { return .botCheck }
        if limitWords.contains(where: s.contains) { return .rateLimited }
        if s.contains("po token") || s.contains("potoken") { return .needsPOToken }
        if liveWords.contains(where: s.contains) { return .live }
        if restrictedWords.contains(where: s.contains) { return .restricted }
        return nil
    }
    static func classify(status: String, reason: String) -> TranscriptOutcome {
        if let o = classify(words: reason) { return o }
        switch status {
        case "LIVE_STREAM_OFFLINE": return .live
        case "AGE_VERIFICATION_REQUIRED", "AGE_CHECK_REQUIRED", "CONTENT_CHECK_REQUIRED": return .restricted
        // A sign-in wall with no other reason is treated as a bot check, because that is tried again and "restricted" is not.
        case "LOGIN_REQUIRED": return .botCheck
        // "The page needs to be reloaded" and other answers that are about the client, not the video.
        default: return .networkError
        }
    }

    /// Finds ytInitialPlayerResponse in a watch page: balanced braces, with strings respected.
    public static func fromWatchPage(_ html: String) -> PlayerAnswer? {
        let b = Array(html.utf8), key = Array("ytInitialPlayerResponse".utf8); var i = 0
        func skip(_ s: inout Int) { while s < b.count, b[s] == 32 || b[s] == 10 || b[s] == 9 { s += 1 } }
        while i + key.count < b.count {
            guard b[i] == key[0], b[i..<(i + key.count)].elementsEqual(key) else { i += 1; continue }
            var s = i + key.count; i = s; skip(&s)
            guard s < b.count, b[s] == UInt8(ascii: "=") else { continue }
            s += 1; skip(&s)
            guard s < b.count, b[s] == UInt8(ascii: "{") else { continue }
            var depth = 0, quoted = false, escaped = false, k = s
            while k < b.count {
                let c = b[k]
                if quoted { if escaped { escaped = false } else if c == 92 { escaped = true } else if c == 34 { quoted = false } }
                else if c == 34 { quoted = true } else if c == 123 { depth += 1 }
                else if c == 125 { depth -= 1; if depth == 0 { if let j = try? JSON.parse(Data(b[s...k])), let a = PlayerAnswer(json: j) { return a }; break } }
                k += 1
            }
        }
        return nil
    }
}
