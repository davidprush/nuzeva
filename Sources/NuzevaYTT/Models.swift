import Foundation
import NuzevaCore

/// A followed channel or playlist. Kept as desk data, so it syncs to every linked Mac.
public struct YTTSource: DeskItem {
    public static let kind = "ytt-source"
    public var id: String
    /// "channel" or "playlist".
    public var scope: String
    public var key: String
    public var title: String
    public var url: String
    public var paused: Bool
    public var addedAt: Date
    /// Where it came from: added, takeout, grab or library.
    public var origin: String
    public var scheduleOn: Bool
    /// "interval", "clock" or "window".
    public var mode: String
    public var everyMinutes: Int
    /// Clock times or window times, "HH:MM".
    public var times: [String]
    public var windowStart: String
    public var windowEnd: String
    /// Window runs "every" N minutes or "at" the times.
    public var windowBy: String
    /// Days for clock and window modes: mon ... sun. Empty means every day.
    public var days: [String]
    public var timezone: String
    public var lastRun: Date?
    public var lastNote: String
    public var lastCount: Int

    public init(scope: String, key: String, title: String, url: String, origin: String = "added", now: Date = Date()) {
        id = "\(scope):\(key)"; self.scope = scope; self.key = key; self.title = title; self.url = url; paused = false; addedAt = now; self.origin = origin
        scheduleOn = false; mode = "interval"; everyMinutes = 360; times = ["07:30"]; windowStart = "08:00"; windowEnd = "22:00"; windowBy = "every"; days = []; timezone = TimeZone.current.identifier
        lastRun = nil; lastNote = ""; lastCount = 0
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), z = YTTSource(scope: "channel", key: "", title: "", url: "")
        scope = (try? c.decode(String.self, forKey: .scope)) ?? z.scope; key = (try? c.decode(String.self, forKey: .key)) ?? z.key
        id = (try? c.decode(String.self, forKey: .id)) ?? "\(scope):\(key)"
        title = (try? c.decode(String.self, forKey: .title)) ?? key; url = (try? c.decode(String.self, forKey: .url)) ?? z.url
        paused = (try? c.decode(Bool.self, forKey: .paused)) ?? false; addedAt = (try? c.decode(Date.self, forKey: .addedAt)) ?? z.addedAt; origin = (try? c.decode(String.self, forKey: .origin)) ?? z.origin
        scheduleOn = (try? c.decode(Bool.self, forKey: .scheduleOn)) ?? false; mode = (try? c.decode(String.self, forKey: .mode)) ?? z.mode; everyMinutes = (try? c.decode(Int.self, forKey: .everyMinutes)) ?? z.everyMinutes
        times = (try? c.decode([String].self, forKey: .times)) ?? z.times; windowStart = (try? c.decode(String.self, forKey: .windowStart)) ?? z.windowStart; windowEnd = (try? c.decode(String.self, forKey: .windowEnd)) ?? z.windowEnd
        windowBy = (try? c.decode(String.self, forKey: .windowBy)) ?? z.windowBy; days = (try? c.decode([String].self, forKey: .days)) ?? []; timezone = (try? c.decode(String.self, forKey: .timezone)) ?? z.timezone
        lastRun = try? c.decode(Date.self, forKey: .lastRun); lastNote = (try? c.decode(String.self, forKey: .lastNote)) ?? ""; lastCount = (try? c.decode(Int.self, forKey: .lastCount)) ?? 0
    }
    public var isPlaylist: Bool { scope == "playlist" }
}

/// Page-wide YTT settings. One record, synced.
public struct YTTSettings: DeskItem {
    public static let kind = "ytt-settings"
    public var id = "main"
    public var pausedAll = false
    /// Newest videos checked per channel or playlist on each scheduled run.
    public var newest = 50
    /// Caption languages, in order of preference.
    public var languages = ["en"]
    public var lastRun: Date?
    public var lastNote = ""
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        pausedAll = (try? c.decode(Bool.self, forKey: .pausedAll)) ?? false; newest = (try? c.decode(Int.self, forKey: .newest)) ?? 50
        languages = (try? c.decode([String].self, forKey: .languages)) ?? ["en"]; lastRun = try? c.decode(Date.self, forKey: .lastRun); lastNote = (try? c.decode(String.self, forKey: .lastNote)) ?? ""
    }
}

public struct YTTFilters: Codable, Sendable, Equatable, Hashable {
    public var query = ""
    public var channel = ""
    public var dateFrom = ""
    public var dateTo = ""
    public var durationMinS: Int?
    public var durationMaxS: Int?
    public var source = ""
    public var language = ""
    public var tags: [String] = []
    /// "date" or "relevance".
    public var sort = "date"
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        query = (try? c.decode(String.self, forKey: .query)) ?? ""; channel = (try? c.decode(String.self, forKey: .channel)) ?? ""
        dateFrom = (try? c.decode(String.self, forKey: .dateFrom)) ?? ""; dateTo = (try? c.decode(String.self, forKey: .dateTo)) ?? ""
        durationMinS = try? c.decode(Int.self, forKey: .durationMinS); durationMaxS = try? c.decode(Int.self, forKey: .durationMaxS)
        source = (try? c.decode(String.self, forKey: .source)) ?? ""; language = (try? c.decode(String.self, forKey: .language)) ?? ""
        tags = (try? c.decode([String].self, forKey: .tags)) ?? []; sort = (try? c.decode(String.self, forKey: .sort)) ?? "date"
    }
    public var isEmpty: Bool { query.trimmed.isEmpty && channel.isEmpty && dateFrom.isEmpty && dateTo.isEmpty && durationMinS == nil && durationMaxS == nil && source.isEmpty && language.isEmpty && tags.isEmpty }
    public var summary: String {
        var p: [String] = []
        if !query.trimmed.isEmpty { p.append("\u{201C}\(query.trimmed)\u{201D}") }; if !channel.isEmpty { p.append("channel \(channel)") }
        if !dateFrom.isEmpty || !dateTo.isEmpty { p.append("\(dateFrom.isEmpty ? "\u{2026}" : dateFrom) to \(dateTo.isEmpty ? "\u{2026}" : dateTo)") }
        if let a = durationMinS { p.append("at least \(a) s") }; if let b = durationMaxS { p.append("at most \(b) s") }
        if !source.isEmpty { p.append("source \(source)") }; if !language.isEmpty { p.append("language \(language)") }; if !tags.isEmpty { p.append("tags \(tags.joined(separator: ", "))") }
        return p.isEmpty ? "everything" : p.joined(separator: " \u{00B7} ")
    }
}

public struct YTTSavedSearch: DeskItem {
    public static let kind = "ytt-search"
    public var id: String
    public var name: String
    public var filters: YTTFilters
    public var savedAt: Date
    public init(name: String, filters: YTTFilters, now: Date = Date()) { id = Hash.sha256(Data(name.lowercased().utf8)).prefix(16).description; self.name = name; self.filters = filters; savedAt = now }
}

/// One transcript in the vault, as the YTT page lists it.
public struct YTTItem: Sendable, Identifiable, Equatable {
    public var id: String { path }
    public var path: String, title: String, channel: String, videoID: String, published: String, durationS: Int, duration: String
    public var source: String, language: String, tags: [String], playlist: String, origin: String, added: Date, lines: Int
    public init(path: String, title: String, channel: String, videoID: String, published: String, durationS: Int, duration: String, source: String, language: String, tags: [String], playlist: String, origin: String, added: Date, lines: Int) {
        self.path = path; self.title = title; self.channel = channel; self.videoID = videoID; self.published = published; self.durationS = durationS; self.duration = duration
        self.source = source; self.language = language; self.tags = tags; self.playlist = playlist; self.origin = origin; self.added = added; self.lines = lines
    }
    public var isOneOff: Bool { origin == "one-off" || tags.contains("one-off") || path.contains("/One-Off/") }
}

public struct YTTRailEntry: Sendable, Identifiable, Equatable {
    public var id: String { key }
    public var key: String, label: String, count: Int, paused: Bool, scope: String
}

/// A queue line: a video a run could not fetch, or a source waiting for its schedule.
public struct YTTIssue: Sendable, Identifiable, Equatable { public var id: String { "\(source)#\(video)" }; public var source: String, video: String, reason: String, at: Date }
