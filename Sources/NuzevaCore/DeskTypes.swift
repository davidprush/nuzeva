import Foundation

/// Desk data: everything that is not a note. Each item is one record, so two Macs can change different items at once.
public struct DeskRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var kind: String
    public var body: JSON
    public var updated: Date
    public var device: String
    public var deleted: Bool
    public var rev: Int
    public init(id: String, kind: String, body: JSON, updated: Date = Date(), device: String = "", deleted: Bool = false, rev: Int = 0) {
        self.id = id; self.kind = kind; self.body = body; self.updated = updated; self.device = device; self.deleted = deleted; self.rev = rev
    }
    /// The later edit wins. A tie is settled by device name so every Mac picks the same one.
    public func beats(_ other: DeskRecord) -> Bool {
        if abs(updated.timeIntervalSince(other.updated)) > 0.0005 { return updated > other.updated }
        return device > other.device
    }
}

public protocol DeskItem: Codable, Identifiable, Sendable, Equatable where ID == String {
    static var kind: String { get }
    var id: String { get }
}

public struct TaskItem: DeskItem {
    public static let kind = "task"
    public var id: String, title: String, notes: String = "", recurrence: String = "once", doneOn: String? = nil
    public var createdAt: Date = Date(), priority: String = "none", due: String? = nil
    public init(id: String = ULID.make(), title: String, notes: String = "", recurrence: String = "once", doneOn: String? = nil, createdAt: Date = Date(), priority: String = "none", due: String? = nil) {
        self.id = id; self.title = title; self.notes = notes; self.recurrence = recurrence; self.doneOn = doneOn; self.createdAt = createdAt; self.priority = priority; self.due = due
    }
    /// Daily and weekly tasks open again on their own.
    public func isDone(on day: Date = Date()) -> Bool {
        guard let doneOn else { return false }
        switch recurrence {
        case "daily": return doneOn.prefix(10) == Clock.day(day)
        case "weekly":
            guard let d = Clock.date(String(doneOn.prefix(10))) else { return false }
            return Calendar(identifier: .iso8601).isDate(d, equalTo: day, toGranularity: .weekOfYear)
        default: return true
        }
    }
}
public struct EventItem: DeskItem {
    public static let kind = "event"
    public var id: String, title: String, start: Date, end: Date?, allDay: Bool
    public init(id: String = ULID.make(), title: String, start: Date, end: Date? = nil, allDay: Bool = false) { self.id = id; self.title = title; self.start = start; self.end = end; self.allDay = allDay }
}
public struct FeedSource: DeskItem {
    public static let kind = "feed"
    public var id: String, name: String, url: String, enabled: Bool
    public init(id: String = ULID.make(), name: String, url: String, enabled: Bool = true) { self.id = id; self.name = name; self.url = url; self.enabled = enabled }
}
public struct Topic: DeskItem {
    public static let kind = "topic"
    public var id: String, name: String, weight: Double
    public init(id: String = ULID.make(), name: String, weight: Double = 6) { self.id = id; self.name = name; self.weight = weight }
}
public struct WatchSymbol: DeskItem {
    public static let kind = "watch"
    public var id: String, label: String, order: Int
    public init(symbol: String, label: String = "", order: Int = 0) { id = symbol; self.label = label; self.order = order }
}
public struct Holding: DeskItem {
    public static let kind = "holding"
    public var id: String, symbol: String, quantity: Double
    public init(id: String = ULID.make(), symbol: String, quantity: Double) { self.id = id; self.symbol = symbol; self.quantity = quantity }
}
public struct PriceAlert: DeskItem {
    public static let kind = "alert"
    public var id: String, symbol: String, above: Bool, price: Double, firedAt: Date?
    public init(id: String = ULID.make(), symbol: String, above: Bool, price: Double, firedAt: Date? = nil) { self.id = id; self.symbol = symbol; self.above = above; self.price = price; self.firedAt = firedAt }
}
public struct SavedStory: DeskItem {
    public static let kind = "saved"
    public var id: String, title: String, url: String, source: String, summary: String, savedAt: Date, notePath: String?
    public init(id: String = ULID.make(), title: String, url: String, source: String, summary: String, savedAt: Date = Date(), notePath: String? = nil) {
        self.id = id; self.title = title; self.url = url; self.source = source; self.summary = summary; self.savedAt = savedAt; self.notePath = notePath
    }
}
public struct StoryVote: DeskItem {
    public static let kind = "vote"
    public var id: String, title: String, summary: String, vote: Int, at: Date
    public init(url: String, title: String, summary: String, vote: Int, at: Date = Date()) { id = url; self.title = title; self.summary = summary; self.vote = vote; self.at = at }
}
public struct MapPin: DeskItem {
    public static let kind = "pin"
    public var id: String, title: String, note: String, lat: Double, lon: Double, at: Date
    public init(id: String = ULID.make(), title: String, note: String = "", lat: Double, lon: Double, at: Date = Date()) { self.id = id; self.title = title; self.note = note; self.lat = lat; self.lon = lon; self.at = at }
}
public struct ChatTurn: Codable, Sendable, Equatable, Identifiable {
    public var id: String = ULID.make(), role: String, text: String
    public var sources: [SourceRef] = []
    /// "mlx" only when a model wrote the text. "search" when the app listed matches without a model.
    public var origin: String = ""
    public init(role: String, text: String, sources: [SourceRef] = [], origin: String = "") { self.role = role; self.text = text; self.sources = sources; self.origin = origin }
}
public struct SourceRef: Codable, Sendable, Equatable, Identifiable {
    public var id: String { kind + ref }
    public var n: Int, kind: String, title: String, ref: String, detail: String, text: String
    public init(n: Int, kind: String, title: String, ref: String, detail: String, text: String) { self.n = n; self.kind = kind; self.title = title; self.ref = ref; self.detail = detail; self.text = text }
}
public struct ChatLog: DeskItem {
    public static let kind = "chat"
    public var id: String, title: String, at: Date, turns: [ChatTurn]
    public init(id: String = ULID.make(), title: String, at: Date = Date(), turns: [ChatTurn] = []) { self.id = id; self.title = title; self.at = at; self.turns = turns }
}
public struct Idea: DeskItem {
    public static let kind = "idea"
    public var id: String, form: String, title: String, body: String, rating: Int, saved: Bool, createdAt: Date, sourceURL: String?, origin: String
    public init(id: String = ULID.make(), form: String = "blog", title: String, body: String, rating: Int = 0, saved: Bool = false, createdAt: Date = Date(), sourceURL: String? = nil, origin: String = "") {
        self.id = id; self.form = form; self.title = title; self.body = body; self.rating = rating; self.saved = saved; self.createdAt = createdAt; self.sourceURL = sourceURL; self.origin = origin
    }
}
public struct HistoryEntry: DeskItem {
    public static let kind = "history"
    public var id: String, at: Date, brief: String, headlines: [SavedHeadline], note: String
    public init(id: String = ULID.make(), at: Date = Date(), brief: String = "", headlines: [SavedHeadline] = [], note: String = "") { self.id = id; self.at = at; self.brief = brief; self.headlines = headlines; self.note = note }
}
public struct SavedHeadline: Codable, Sendable, Equatable { public var title: String, url: String, source: String
    public init(title: String, url: String, source: String) { self.title = title; self.url = url; self.source = source } }
public struct SavedLink: DeskItem {
    public static let kind = "link"
    public var id: String, url: String, title: String, note: String, at: Date
    public init(id: String = ULID.make(), url: String, title: String, note: String = "", at: Date = Date()) { self.id = id; self.url = url; self.title = title; self.note = note; self.at = at }
}
public struct Brief: DeskItem {
    public static let kind = "brief"
    public var id: String, at: Date, text: String, origin: String, sections: [Section]
    public struct Section: Codable, Sendable, Equatable, Identifiable { public var id: String { title }; public var title: String, items: [String]
        public init(title: String, items: [String]) { self.title = title; self.items = items } }
    public init(id: String = "latest", at: Date = Date(), text: String, origin: String, sections: [Section]) { self.id = id; self.at = at; self.text = text; self.origin = origin; self.sections = sections }
}
public struct Automation: DeskItem {
    public static let kind = "automation"
    public enum Action: String, Codable, Sendable, CaseIterable {
        case refreshNews = "refresh-news", breakingNews = "breaking-news", writeBrief = "write-brief", saveHistory = "save-history", priceMove = "price-move"
        case reminder, quake = "hazard-quake", volcano = "hazard-volcano", storm = "hazard-storm", autoArchive = "auto-archive", transcriptSync = "transcript-sync", snapshot = "vault-snapshot"
        public var label: String {
            switch self {
            case .refreshNews: return "Refresh news"; case .breakingNews: return "Breaking news words"; case .writeBrief: return "Write the brief"; case .saveHistory: return "Save the desk to History"
            case .priceMove: return "Price moves"; case .reminder: return "Reminder"; case .quake: return "Earthquake"; case .volcano: return "Volcano"; case .storm: return "Storm"
            case .autoArchive: return "Save top stories to Brain"; case .transcriptSync: return "Transcript sync"; case .snapshot: return "Vault snapshot"
            }
        }
    }
    public var id: String, name: String, enabled: Bool, action: Action, mode: String, everyMinutes: Int, time: String, days: [Int], onceAt: Date?
    public var words: String, threshold: Double, region: String, message: String, windowStart: String, windowEnd: String
    public var lastRun: Date?, lastNote: String, seen: [String]
    public init(id: String = ULID.make(), name: String, enabled: Bool = true, action: Action, mode: String = "interval", everyMinutes: Int = 30, time: String = "08:00", days: [Int] = [], onceAt: Date? = nil,
                words: String = "", threshold: Double = 0, region: String = "", message: String = "", windowStart: String = "", windowEnd: String = "") {
        self.id = id; self.name = name; self.enabled = enabled; self.action = action; self.mode = mode; self.everyMinutes = everyMinutes; self.time = time; self.days = days; self.onceAt = onceAt
        self.words = words; self.threshold = threshold; self.region = region; self.message = message; self.windowStart = windowStart; self.windowEnd = windowEnd; lastRun = nil; lastNote = ""; seen = []
    }
    /// True when the rule should run now. A missed clock time runs once when the Primary comes back the same day.
    public func isDue(now: Date) -> Bool {
        guard enabled else { return false }
        let cal = Calendar.current
        if !days.isEmpty, !days.contains(cal.component(.weekday, from: now) - 1) { return false }
        let hm = Clock.format(now, "HH:mm")
        if !windowStart.isEmpty, !windowEnd.isEmpty {
            let inside = windowStart <= windowEnd ? (hm >= windowStart && hm < windowEnd) : (hm >= windowStart || hm < windowEnd)
            if !inside { return false }
        }
        switch mode {
        case "once": return onceAt.map { $0 <= now && lastRun == nil } ?? false
        case "clock": return hm >= time && (lastRun.map { !cal.isDate($0, inSameDayAs: now) || Clock.format($0, "HH:mm") < time } ?? true)
        default: return lastRun.map { now.timeIntervalSince($0) >= Double(max(1, everyMinutes)) * 60 - 1 } ?? true
        }
    }
}
public struct Notice: DeskItem {
    public static let kind = "notice"
    public var id: String, at: Date, title: String, body: String, level: String, link: String
    public init(id: String = ULID.make(), at: Date = Date(), title: String, body: String, level: String = "info", link: String = "") { self.id = id; self.at = at; self.title = title; self.body = body; self.level = level; self.link = link }
}
/// Choices shared by every linked Mac.
public struct DeskPrefs: DeskItem {
    public static let kind = "prefs"
    public var id = "main"
    public var displayName = "", blockedHosts: [String] = [], boostWords: [String] = [], blockWords: [String] = [], concerns: [String] = []
    public var marketSources: [String] = ["yahoo", "nasdaq", "stooq", "coingecko"], hazardSources: [String] = [], cash: Double = 0
    public var cloudModels = false
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self); let z = DeskPrefs()
        id = "main"
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        blockedHosts = try c.decodeIfPresent([String].self, forKey: .blockedHosts) ?? []
        boostWords = try c.decodeIfPresent([String].self, forKey: .boostWords) ?? []
        blockWords = try c.decodeIfPresent([String].self, forKey: .blockWords) ?? []
        concerns = try c.decodeIfPresent([String].self, forKey: .concerns) ?? []
        marketSources = try c.decodeIfPresent([String].self, forKey: .marketSources) ?? z.marketSources
        hazardSources = try c.decodeIfPresent([String].self, forKey: .hazardSources) ?? []
        cash = try c.decodeIfPresent(Double.self, forKey: .cash) ?? 0
        cloudModels = try c.decodeIfPresent(Bool.self, forKey: .cloudModels) ?? false
    }
}
public struct TranscriptChannel: DeskItem {
    public static let kind = "channel"
    public var id: String, name: String, url: String, enabled: Bool, lastSync: Date?
    public init(id: String, name: String, url: String, enabled: Bool = true, lastSync: Date? = nil) { self.id = id; self.name = name; self.url = url; self.enabled = enabled; self.lastSync = lastSync }
}

public enum StarterDesk {
    public static let topics: [Topic] = ["Politics", "Geopolitics", "Elections", "Economy", "Artificial Intelligence", "Security", "Privacy", "Weather", "Legal", "Religion"]
        .map { Topic(id: $0.lowercased().replacingOccurrences(of: " ", with: "-"), name: $0) }
    public static let feeds: [FeedSource] = [
        ("guardian-world", "Guardian World", "https://www.theguardian.com/world/rss"), ("bbc-world", "BBC World", "https://feeds.bbci.co.uk/news/world/rss.xml"),
        ("bbc-tech", "BBC Technology", "https://feeds.bbci.co.uk/news/technology/rss.xml"), ("npr", "NPR News", "https://feeds.npr.org/1001/rss.xml"),
        ("ars", "Ars Technica", "https://feeds.arstechnica.com/arstechnica/index"), ("hn", "Hacker News", "https://hnrss.org/frontpage"),
        ("cnn", "CNN", "https://news.google.com/rss/search?q=site:cnn.com&hl=en-US&gl=US&ceid=US:en"), ("fox-news", "Fox News", "https://moxie.foxnews.com/google-publisher/latest.xml"),
        ("msnbc", "MSNBC", "https://www.ms.now/feed"), ("washington-post", "The Washington Post", "https://feeds.washingtonpost.com/rss/world"),
        ("techcrunch", "TechCrunch", "https://techcrunch.com/feed/"), ("the-verge", "The Verge", "https://www.theverge.com/rss/index.xml"),
        ("wired", "Wired", "https://www.wired.com/feed/rss"), ("mit-tech-review", "MIT Technology Review", "https://www.technologyreview.com/feed/"),
        ("bloomberg", "Bloomberg", "https://www.bloomberg.com/feeds/markets/news.rss"), ("cnbc", "CNBC", "https://www.cnbc.com/id/100003114/device/rss/rss.html"),
        ("wsj", "The Wall Street Journal", "https://feeds.content.dowjones.io/public/rss/RSSWorldNews"), ("reuters", "Reuters", "https://news.google.com/rss/search?q=site:reuters.com&hl=en-US&gl=US&ceid=US:en"),
        ("al-jazeera", "Al Jazeera", "https://www.aljazeera.com/xml/rss/all.xml")
    ].map { FeedSource(id: $0.0, name: $0.1, url: $0.2) }
    public static let watch: [WatchSymbol] = [("^GSPC", "S&P 500"), ("^DJI", "Dow 30"), ("^IXIC", "Nasdaq"), ("^TNX", "10-Year"), ("^VIX", "VIX"), ("GC=F", "Gold"), ("CL=F", "Crude oil"), ("BTC-USD", "Bitcoin"), ("AAPL", "Apple"), ("NVDA", "Nvidia")]
        .enumerated().map { WatchSymbol(symbol: $1.0, label: $1.1, order: $0) }
    public static let automations: [Automation] = [
        Automation(id: "auto-brief", name: "Morning brief", action: .writeBrief, mode: "clock", time: "08:00"),
        Automation(id: "auto-quake", name: "Quake M 6+ anywhere", action: .quake, mode: "interval", everyMinutes: 10, threshold: 6),
        Automation(id: "auto-storm", name: "Storm 64 kt or more", action: .storm, mode: "interval", everyMinutes: 30, threshold: 64),
        Automation(id: "auto-transcripts", name: "Transcript sync", enabled: false, action: .transcriptSync, mode: "interval", everyMinutes: 360),
        Automation(id: "auto-snapshot", name: "Vault snapshot", action: .snapshot, mode: "clock", time: "02:00")
    ]
}
