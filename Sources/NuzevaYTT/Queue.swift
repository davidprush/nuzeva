import Foundation
import NuzevaCore

/// One video in the Primary's queue.
public struct YTTJob: Codable, Sendable, Equatable, Identifiable {
    public enum State: String, Codable, Sendable { case waiting, saved, done }
    public static let oneOff = "one-off"
    public var id: String, title: String
    /// The followed source's id, or "one-off".
    public var source: String
    public var added: Date
    public var publishedAt: Date?
    /// The exact publish day, when it is known.
    public var day = ""
    public var playlist: String?
    public var languages: [String]
    public var state = State.waiting
    public var outcome: TranscriptOutcome?
    public var detail = "", tier: YTTTier?, client = "", track = ""
    /// Tries that failed for a reason that can pass.
    public var tries = 0
    public var last: Date?
    public var next: Date?
    public var liveSince: Date?
    public var attempts: [YTTAttempt] = []
    public var path: String?
    public init(id: String, title: String, source: String, added: Date, publishedAt: Date? = nil, day: String = "", playlist: String? = nil, languages: [String]) {
        self.id = id; self.title = title; self.source = source; self.added = added; self.publishedAt = publishedAt; self.day = day; self.playlist = playlist; self.languages = languages
    }
    public var isOneOff: Bool { source == Self.oneOff }
    /// Stopped after the last retry. Retry now starts it again.
    public var gaveUp: Bool { state == .done && outcome != .noCaptions && outcome != .restricted }
    /// "InnerTube · ANDROID · en-GB manual".
    public var method: String { [tier?.label ?? "", client == "yt-dlp" ? "" : client, track].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ") }
    /// Puts the video back at the start.
    public mutating func wake() { state = .waiting; tries = 0; next = nil; liveSince = nil }
}

/// When a video is tried again.
public enum YTTRetry {
    /// Five retries: 15 minutes, 1 hour, 4 hours, 16 hours, 24 hours.
    public static let retries = 5
    static let base = 900.0, factor = 4.0, longest = 86400.0
    /// A new upload often gets its automatic captions an hour or more later, so "no captions" is checked again during the first two days:
    /// every hour in the first twelve, then every six.
    static let captionWaitNew = 3600.0, captionWait = 6 * 3600.0, newFor = 12 * 3600.0, freshFor = 2 * 86400.0
    static let liveWait = 3600.0, liveFor = 7 * 86400.0
    public static func delay(_ tries: Int) -> Double { min(longest, base * pow(factor, Double(max(1, tries) - 1))) }

    /// Writes RESULT into JOB and sets the next try, if there is one.
    public static func settle(_ job: inout YTTJob, _ r: YTTVideoResult, now: Date) {
        job.outcome = r.outcome; job.detail = r.detail; job.tier = r.tier; job.client = r.client; job.track = r.track; job.last = now; job.attempts = Array(r.attempts.suffix(12)); job.next = nil; job.state = .waiting
        if job.title.isEmpty || job.title == job.id, !r.title.isEmpty { job.title = r.title }
        if r.outcome != .live { job.liveSince = nil }
        switch r.outcome {
        case .saved: job.state = .saved; job.tries = 0
        case .restricted: job.state = .done
        case .noCaptions:
            let age = min(now.timeIntervalSince(job.publishedAt ?? .distantPast), r.wasLive ? now.timeIntervalSince(job.added) : .infinity)
            if age < freshFor { job.next = now.addingTimeInterval(age < newFor ? captionWaitNew : captionWait) } else { job.state = .done }
        case .live:
            let since = job.liveSince ?? now; job.liveSince = since
            if now.timeIntervalSince(since) < liveFor { job.next = now.addingTimeInterval(liveWait) } else { job.state = .done }
        case .botCheck, .rateLimited, .needsPOToken, .networkError:
            job.tries += 1
            if job.tries <= retries { job.next = now.addingTimeInterval(delay(job.tries)) } else { job.state = .done }
        }
    }
}

/// The queue and the request limits, kept in one file beside the Primary's data. It does not sync, because only the Primary runs it.
public struct YTTQueueFile: Codable, Sendable, Equatable {
    public struct Source: Codable, Sendable, Equatable { public var listed: Date?, channelID = ""; public init() {} }
    public static let name = "ytt-queue.json"
    static let keepSettled = 2000
    public var version = 1
    public var jobs: [String: YTTJob] = [:]
    public var sources: [String: Source] = [:]
    public var limits = YTTLimits()
    public init() {}
    /// Old finished videos leave the file. Waiting ones never do.
    mutating func prune() {
        let settled = jobs.values.filter { $0.state != .waiting }; guard settled.count > Self.keepSettled else { return }
        for j in settled.sorted(by: { ($0.last ?? $0.added) > ($1.last ?? $1.added) }).dropFirst(Self.keepSettled) { jobs[j.id] = nil }
    }
}

/// What the YTT page shows about the Primary's queue.
public struct YTTStatus: Codable, Sendable, Equatable {
    public struct Rest: Codable, Sendable, Equatable { public var name: String, until: Date; public init(name: String, until: Date) { self.name = name; self.until = until } }
    public var jobs: [YTTJob] = []
    public var waiting = 0, running: [String] = []
    public var blockedUntil: Date?
    public var resting: [Rest] = []
    public var lastHour = 0, perHour = 0
    public var signIn = false, ytDlp = false
    public init() {}
    /// A source has a video that is waiting after a bot check.
    public func botChecked(_ source: String) -> Bool { jobs.contains { $0.source == source && $0.outcome == .botCheck && $0.state != .saved } }
    public func next(_ source: String) -> Date? { jobs.filter { $0.source == source && $0.state == .waiting }.compactMap(\.next).min() }
}
