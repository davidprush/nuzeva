import Foundation
import NuzevaCore
import NuzevaLibrary

/// What happened to one video. A refusal is always named as a refusal and never reported as "no captions".
public enum TranscriptOutcome: String, Codable, Sendable, CaseIterable {
    case saved
    /// Two clients agreed that the video plays and has no caption track.
    case noCaptions = "no_captions"
    case botCheck = "bot_check"
    case rateLimited = "rate_limited"
    case needsPOToken = "needs_po_token"
    case restricted
    case live
    case networkError = "network_error"

    public var label: String {
        switch self {
        case .saved: return "Saved"
        case .noCaptions: return "No captions"
        case .botCheck: return "Bot check"
        case .rateLimited: return "Rate limited"
        case .needsPOToken: return "Needs PO token"
        case .restricted: return "Restricted"
        case .live: return "Live or upcoming"
        case .networkError: return "Network error"
        }
    }
    /// YouTube refused the request, whatever the video is.
    public var refused: Bool { self == .botCheck || self == .rateLimited }
}

/// The four ways to get a transcript, in the order they are tried.
public enum YTTTier: String, Codable, Sendable, CaseIterable {
    case innertube, ytDlp = "yt-dlp", watchPage = "watch-page", signIn = "yt-dlp-sign-in"
    public var label: String { switch self { case .innertube: return "InnerTube"; case .ytDlp: return "yt-dlp"; case .watchPage: return "Watch page"; case .signIn: return "yt-dlp with sign-in" } }
    /// The note's transcript_source.
    func source(auto: Bool) -> String { (self == .signIn ? "yt-dlp" : rawValue) + (auto ? "-auto" : "") }
}

/// One step of the waterfall, kept for diagnostics.
public struct YTTAttempt: Codable, Sendable, Equatable {
    public var tier: YTTTier, client: String, track: String, outcome: TranscriptOutcome, detail: String
    public init(_ tier: YTTTier, _ client: String, track: String = "", _ outcome: TranscriptOutcome, _ detail: String) { self.tier = tier; self.client = client; self.track = track; self.outcome = outcome; self.detail = detail }
    public var line: String { [tier.label, client == "yt-dlp" ? "" : client, track, outcome.label, detail].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ") }
}

public struct YTTVideo: Sendable, Equatable {
    public var id: String, title: String, channel: String, channelID: String, published: String, duration: Int, language: String, auto: Bool, source: String, lines: [TranscriptLine]
    public init(id: String, title: String, channel: String, channelID: String = "", published: String = "", duration: Int = 0, language: String = "", auto: Bool = false, source: String = "innertube", lines: [TranscriptLine]) {
        self.id = id; self.title = title; self.channel = channel; self.channelID = channelID; self.published = published; self.duration = duration; self.language = language; self.auto = auto; self.source = source; self.lines = lines
    }
}

/// The result for one video, with every step that led to it.
public struct YTTVideoResult: Sendable {
    public var outcome: TranscriptOutcome, detail: String, video: YTTVideo?
    public var tier: YTTTier?, client = "", track = "", title = ""
    public var attempts: [YTTAttempt] = []
    /// Clients that said the video plays and has no caption track.
    public var confirmedBy: [String] = []
    /// The video was a live stream. Captions often arrive hours after one ends.
    public var wasLive = false
    /// Set when the video was put aside untouched, because of the hourly limit or because every method is resting.
    public var waitUntil: Date?
    public init(_ o: TranscriptOutcome, _ detail: String = "") { outcome = o; self.detail = detail }
}
