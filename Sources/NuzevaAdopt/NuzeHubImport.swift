import Foundation
import Security
import NuzevaCore
import NuzevaStore
import NuzevaBrain

/// Reads NuzeHub's instance.json, or one of its exports, into Nuzeva's desk records.
public struct NuzeHubImport: Sendable {
    public let raw: JSON
    public var feeds: [FeedSource] = [], topics: [Topic] = [], tasks: [TaskItem] = [], events: [EventItem] = [], ideas: [Idea] = [], alerts: [PriceAlert] = [], watch: [WatchSymbol] = []
    public var votes: [StoryVote] = [], saved: [SavedStory] = [], links: [SavedLink] = [], history: [HistoryEntry] = [], pins: [MapPin] = [], chats: [ChatLog] = [], automations: [Automation] = [], notices: [Notice] = []
    public var prefs = DeskPrefs(), holdingsNote = "", notes: [(title: String, para: String, text: String, id: String)] = []
    /// Names and values of saved service keys. They move to the Keychain only when the user asks.
    public let keys: [String: String]

    public init(data: Data) throws {
        guard let j = try? JSON.parse(data), case .object = j else { throw NuzevaError("The file is not readable NuzeHub data.") }
        raw = j
        let d = j["desk"]?.object.isEmpty == false ? j["desk"]! : j["state"] ?? j
        keys = (j["marketKeys"]?.object ?? [:]).merging(j["aiKeys"]?.object ?? [:]) { a, _ in a }.compactMapValues(\.string).filter { !$0.value.isEmpty }
        func day(_ v: JSON?) -> Date { Clock.date(v?.string) ?? Date() }
        let p = d["prefs"] ?? .null
        feeds = (p["sources"]?.array ?? []).compactMap { s in s["url"]?.string.map { FeedSource(id: s["id"]?.text ?? ULID.make(), name: s["name"]?.text ?? $0, url: $0, enabled: s["enabled"]?.bool ?? true) } }
        topics = (p["topics"]?.array ?? []).compactMap { t in t["name"]?.string.map { Topic(id: t["id"]?.text ?? ULID.make(), name: $0, weight: t["weight"]?.double ?? 6) } }
        func words(_ k: String) -> [String] { (p[k]?.array ?? []).compactMap(\.string) }
        prefs.displayName = p["displayName"]?.string ?? ""; prefs.blockedHosts = words("blockedHosts"); prefs.boostWords = words("boostKeywords"); prefs.blockWords = words("blockKeywords"); prefs.concerns = words("concerns")
        let ms = (p["marketSources"]?.array ?? []).filter { $0["enabled"]?.bool != false }.compactMap { $0["id"]?.string }; if !ms.isEmpty { prefs.marketSources = ms }
        let hs = (p["hazardSources"]?.array ?? d["hazardSources"]?.array ?? []).filter { $0["enabled"]?.bool != false }.compactMap { $0["id"]?.string }; if !hs.isEmpty { prefs.hazardSources = hs }
        holdingsNote = p["holdingsNote"]?.string ?? ""
        tasks = (d["tasks"]?.array ?? []).compactMap { t in t["title"]?.string.map { TaskItem(id: t["id"]?.text ?? ULID.make(), title: $0, notes: t["notes"]?.text ?? "", recurrence: t["recurrence"]?.string ?? "once", doneOn: t["doneOn"]?.string, createdAt: day(t["createdAt"]), priority: t["priority"]?.string ?? "none", due: t["due"]?.string) } }
        events = (d["events"]?.array ?? []).compactMap { e in guard let s = Clock.date(e["start"]?.string), let t = e["title"]?.string else { return nil }; return EventItem(id: e["id"]?.text ?? ULID.make(), title: t, start: s, end: Clock.date(e["end"]?.string), allDay: e["allDay"]?.bool ?? false) }
        ideas = (d["ideas"]?.array ?? []).compactMap { i in i["title"]?.string.map { Idea(id: i["id"]?.text ?? ULID.make(), form: i["kind"]?.string ?? "blog", title: $0, body: i["body"]?.text ?? "", rating: i["rating"]?.int ?? 0, saved: i["saved"]?.bool ?? false, createdAt: day(i["createdAt"]), sourceURL: i["sourceUrl"]?.string, origin: "nuzehub") } }
        alerts = (d["alerts"]?.array ?? []).compactMap { a in guard let s = a["symbol"]?.string, let v = a["price"]?.double else { return nil }; return PriceAlert(id: a["id"]?.text ?? ULID.make(), symbol: s, above: a["direction"]?.string != "below", price: v) }
        watch = (d["watchlist"]?.array ?? []).compactMap(\.string).enumerated().map { WatchSymbol(symbol: $1, order: $0) }
        votes = (d["newsVotes"]?.array ?? d["votes"]?.array ?? []).compactMap { v in v["url"]?.string.map { StoryVote(url: $0, title: v["title"]?.text ?? "", summary: v["summary"]?.text ?? "", vote: v["vote"]?.int ?? 1, at: day(v["at"])) } }
        saved = ((d["clippings"]?.array ?? []) + (d["quoteNotes"]?.array ?? [])).map { c in SavedStory(id: c["id"]?.text ?? ULID.make(), title: c["title"]?.text ?? c["url"]?.text ?? "Clipping", url: c["url"]?.text ?? "", source: c["source"]?.text ?? "", summary: c["text"]?.text ?? "", savedAt: day(c["at"])) }
        saved += (p["pins"]?.array ?? []).compactMap { c in c["url"]?.string.map { SavedStory(id: c["id"]?.text ?? ULID.make(), title: c["title"]?.text ?? $0, url: $0, source: "Pinned", summary: "") } }
        links = (d["links"]?.array ?? d["savedLinks"]?.array ?? []).compactMap { l in l["url"]?.string.map { SavedLink(id: l["id"]?.text ?? ULID.make(), url: $0, title: l["title"]?.text ?? $0, note: l["note"]?.text ?? "", at: day(l["at"])) } }
        func turns(_ v: JSON?) -> [ChatTurn] { (v?.array ?? []).compactMap { t in t["content"]?.string.map { ChatTurn(role: t["role"]?.string ?? "user", text: $0, origin: "nuzehub") } } }
        if let b = d["brief"], let t = b["text"]?.string, !t.isEmpty { history.append(HistoryEntry(id: "nuzehub-brief", at: day(b["at"]), brief: t)) }
        history += (d["timeline"]?.array ?? []).map { t in HistoryEntry(id: t["id"]?.text ?? ULID.make(), at: day(t["at"]), brief: t["brief"]?.text ?? "", headlines: (t["headlines"]?.array ?? []).map { SavedHeadline(title: $0["title"]?.text ?? "", url: $0["url"]?.text ?? "", source: $0["source"]?.text ?? "") }, note: turns(t["chat"]).map { "\($0.role): \($0.text)" }.joined(separator: "\n\n")) }
        pins = (d["mapPins"]?.array ?? d["pins"]?.array ?? []).compactMap { m in guard let la = m["lat"]?.double, let lo = m["lon"]?.double else { return nil }; return MapPin(id: m["id"]?.text ?? ULID.make(), title: m["title"]?.text ?? "Pin", note: m["note"]?.text ?? "", lat: la, lon: lo, at: day(m["at"])) }
        chats = (d["chatLogs"]?.array ?? []).map { ChatLog(id: $0["id"]?.text ?? ULID.make(), title: $0["title"]?.text ?? "Chat", at: day($0["at"]), turns: turns($0["turns"])) }
        let open = turns(d["briefChat"]); if !open.isEmpty { chats.append(ChatLog(id: "nuzehub-brief-chat", title: "NuzeHub chat", turns: open)) }
        let brainChat = turns(j["brain"]?["chat"]); if !brainChat.isEmpty { chats.append(ChatLog(id: "nuzehub-brain-chat", title: "NuzeHub brain chat", turns: brainChat)) }
        automations = (d["automations"]?.array ?? []).flatMap { a -> [Automation] in
            (a["actions"]?.array ?? []).enumerated().compactMap { n, x in
                guard let k = Automation.Action(rawValue: x["kind"]?.string ?? "") else { return nil }
                var o = Automation(id: (a["id"]?.text ?? ULID.make()) + (n == 0 ? "" : "-\(n)"), name: a["name"]?.text ?? k.label, enabled: a["enabled"]?.bool ?? false, action: k, mode: a["mode"]?.string ?? "interval", everyMinutes: a["everyMinutes"]?.int ?? 30, time: a["time"]?.string ?? "08:00", days: (a["days"]?.array ?? []).compactMap(\.int), onceAt: Clock.date(a["onceAt"]?.string),
                                   words: x["keywords"]?.text ?? "", threshold: k == .priceMove ? x["thresholdPct"]?.double ?? 2 : k == .autoArchive ? x["minScore"]?.double ?? 10 : x["minMagnitude"]?.double ?? 0, region: x["region"]?.text ?? "", message: x["message"]?.text ?? "", windowStart: a["windowStart"]?.text ?? "", windowEnd: a["windowEnd"]?.text ?? "")
                o.lastRun = Clock.date(a["lastRunAt"]?.string); o.lastNote = a["lastNote"]?.text ?? ""; o.seen = (a["seenUrls"]?.array ?? []).compactMap(\.string); return o
            }
        }
        notices = (d["automationNotices"]?.array ?? d["notices"]?.array ?? []).map { Notice(id: $0["id"]?.text ?? ULID.make(), at: day($0["at"]), title: $0["title"]?.text ?? "", body: $0["body"]?.text ?? "") }
        notes = (j["brain"]?["notes"]?.array ?? []).compactMap { n in
            guard let id = n["id"]?.string, let title = n["title"]?.string else { return nil }
            var f = FrontMatter(""); f.body = (n["body"]?.text ?? "") + "\n"
            f.set("id", id); f.set("title", title); f.set("created", n["createdAt"]?.text ?? ""); f.set("updated", n["updatedAt"]?.text ?? ""); let para = n["para"]?.string ?? "inbox"; f.set("para", para)
            f.set("tags", (n["tags"]?.array ?? []).compactMap(\.string)); f.set("privacy", "local"); f.set("source", "nuzehub")
            for (from, to) in [("sourceKind", "source_kind"), ("sourceTag", "source_tag"), ("url", "url"), ("summary", "summary"), ("takeaway", "takeaway"), ("attachmentId", "attachment_id"), ("attachmentMime", "attachment_mime")] { if let v = n[from]?.string, !v.isEmpty { f.set(to, v) } }
            let acts = (n["actions"]?.array ?? []).compactMap(\.string); if !acts.isEmpty { f.set("actions", acts) }
            return (title, para, f.text, id)
        }
    }

    public var counts: [String: Int] {
        let list: [(String, Int)] = [("feeds", feeds.count), ("topics", topics.count), ("tasks", tasks.count), ("events", events.count), ("ideas", ideas.count), ("price alerts", alerts.count), ("watchlist", watch.count), ("likes", votes.count), ("saved stories", saved.count), ("links", links.count),
            ("history", history.count), ("map pins", pins.count), ("chats", chats.count), ("automations", automations.count), ("notices", notices.count), ("notes", notes.count)]
        return Dictionary(uniqueKeysWithValues: list.filter { $0.1 > 0 })
    }
    public var total: Int { counts.values.reduce(0, +) }
    public var withoutSecrets: JSON {
        var o = raw.object
        for k in ["marketKeys", "aiKeys", "key", "seats", "remote"] { o[k] = nil }
        return .object(o)
    }
    static let dirs = ["inbox": "00 Inbox", "projects": "10 Projects", "areas": "20 Areas", "resources": "30 Resources", "archives": "40 Archives"]

    func write(to s: DataStore) throws {
        let d = s.desk
        func add<T: DeskItem>(_ l: [T]) throws { try d.put(l.filter { d.get(T.self, $0.id) == nil }) }
        try add(feeds); try add(topics); try add(tasks); try add(events); try add(ideas); try add(alerts); try add(watch); try add(votes); try add(saved); try add(links)
        try add(history); try add(pins); try add(chats); try add(automations); try add(notices)
        if d.get(DeskPrefs.self, "main") == nil, raw["desk"] != nil || raw["prefs"] != nil { try d.put(prefs) }
        if !holdingsNote.trimmed.isEmpty { try d.put(SavedLink(id: "nuzehub-holdings-note", url: "", title: "Holdings note from NuzeHub", note: holdingsNote)) }
        guard !notes.isEmpty else { return }
        // Notes NuzeHub already keeps in the vault are recognized by id and never written twice.
        let index = BrainIndex(vault: s.vault, files: try s.vault.scan()), have = Set(index.notes.values.compactMap(\.noteID))
        for n in notes where !have.contains(n.id) { _ = try s.vault.save(Data(n.text.utf8), to: s.vault.newPath(folder: Self.dirs[n.para] ?? "00 Inbox", title: n.title), expected: nil, from: "NuzeHub import") }
    }
}

/// Service keys in the login Keychain. Never written to a data file or sent to another Mac.
public enum KeyVault {
    static let service = "com.nuzeva.app.keys"
    public static func set(_ name: String, _ value: String?) throws {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
        SecItemDelete(q as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var a = q; a[kSecValueData] = Data(value.utf8); a[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let rc = SecItemAdd(a as CFDictionary, nil)
        guard rc == errSecSuccess else { throw NuzevaError("The Keychain did not accept the key (\(rc)).") }
    }
    public static func get(_ name: String) -> String? {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecReturnData: true, kSecUseAuthenticationUI: kSecUseAuthenticationUISkip]
        var o: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &o) == errSecSuccess ? (o as? Data).map { String(decoding: $0, as: UTF8.self) } : nil
    }
    public static func moveFromNuzeHub(_ file: URL) throws -> Int { let i = try NuzeHubImport(data: try Data(contentsOf: file)); for (k, v) in i.keys { try set(k, v) }; return i.keys.count }
}
