import Foundation
import SwiftUI
import UserNotifications
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaLink
import NuzevaFeeds
import NuzevaHazards
import NuzevaMarkets
import NuzevaLibrary
import NuzevaYTT
import NuzevaMLX
import NuzevaBrief
import NuzevaConnect

/// Choices that belong to this Mac only.
public struct LocalPrefs: Codable, Sendable, Equatable {
    public var theme = "system", textScale = 1.0, answerModel = "", searchModel = "", projection = "naturalEarth", hiddenPanels: [String] = [], panelOrder: [String: [String]] = [:], panelHeights: [String: Double] = [:], hotkey = true, lastTab = "HUD", modelsOnRequestOnly = true
    /// Set once the one-time move of a saved HUDdy or HUDdy Slate look to System has been done.
    public var themeSystemMoved = false
    /// Optional YouTube authentication for yt-dlp: "none" (default), "browser" or "file".
    public var youtubeAuthMode = "none", youtubeAuthBrowser = "", youtubeAuthFile = ""
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), z = LocalPrefs()
        theme = (try? c.decode(String.self, forKey: .theme)) ?? z.theme; textScale = (try? c.decode(Double.self, forKey: .textScale)) ?? 1; answerModel = (try? c.decode(String.self, forKey: .answerModel)) ?? ""; searchModel = (try? c.decode(String.self, forKey: .searchModel)) ?? ""
        projection = (try? c.decode(String.self, forKey: .projection)) ?? z.projection; hiddenPanels = (try? c.decode([String].self, forKey: .hiddenPanels)) ?? []; panelOrder = (try? c.decode([String: [String]].self, forKey: .panelOrder)) ?? [:]; panelHeights = (try? c.decode([String: Double].self, forKey: .panelHeights)) ?? [:]
        themeSystemMoved = (try? c.decode(Bool.self, forKey: .themeSystemMoved)) ?? false; hotkey = (try? c.decode(Bool.self, forKey: .hotkey)) ?? true; lastTab = (try? c.decode(String.self, forKey: .lastTab)) ?? "HUD"; modelsOnRequestOnly = (try? c.decode(Bool.self, forKey: .modelsOnRequestOnly)) ?? true
        youtubeAuthMode = (try? c.decode(String.self, forKey: .youtubeAuthMode)) ?? "none"; youtubeAuthBrowser = (try? c.decode(String.self, forKey: .youtubeAuthBrowser)) ?? ""; youtubeAuthFile = (try? c.decode(String.self, forKey: .youtubeAuthFile)) ?? ""
    }
}

/// What the Primary fetched last. Clients copy it; every Mac keeps it for when the network is away.
public struct WorldCache: Codable, Sendable {
    public var stories: [Story] = [], hazards: [Hazard] = [], quotes: [Quote] = []
    public var storiesAt: Date?, hazardsAt: Date?, quotesAt: Date?, feedsOK: [String] = [], feedsFailed: [String: String] = [:], hazardsFailed: [String: String] = [:], quotesFailed: [String: String] = [:]
    public init() {}
}

/// Runs the services for one Mac: storage, link, feeds, automations and models. The window and the headless Primary share it.
@MainActor public final class Engine: ObservableObject {
    public let paths: AppPaths, headless: Bool, name: String?
    /// ui.json existed at launch but could not be read. It is left as it is, and nothing is saved over it while this copy runs.
    private var prefsUnreadable = false
    public private(set) var store: DataStore?, link: NodeLink?
    @Published public private(set) var ready = false
    @Published public private(set) var index = BrainIndex()
    @Published public private(set) var indexing = false
    @Published public private(set) var world = WorldCache()
    @Published public private(set) var ranked: [RankedStory] = []
    @Published public private(set) var refreshing: Set<String> = []
    @Published public private(set) var storeState = StoreState.ready
    @Published public private(set) var fleet: Fleet?
    @Published public private(set) var nearby: [NearbyMac] = []
    @Published public private(set) var sync = SyncStatus()
    @Published public private(set) var linkEvents: [LinkEvent] = []
    @Published public private(set) var pairCode: PairingDesk.Code?
    @Published public private(set) var models: [LocalModel] = []
    @Published public private(set) var modelBusy = ""
    @Published public private(set) var downloading: [String: Double] = [:]
    @Published public private(set) var snapshots: [Snapshot] = []
    @Published public var unlocked = false
    @Published public var toast: Toast?
    @Published public var local = LocalPrefs() { didSet { if local != oldValue { if !prefsUnreadable { try? SafeFile.save(local, to: paths.file("ui.json")) }; if local.theme != oldValue.theme || local.textScale != oldValue.textScale { Theme.apply(local) } } } }
    @Published public var focusEnd: Date?
    // Desk data
    @Published public private(set) var tasks: [TaskItem] = []
    @Published public private(set) var events: [EventItem] = []
    @Published public private(set) var feeds: [FeedSource] = []
    @Published public private(set) var topics: [Topic] = []
    @Published public private(set) var watch: [WatchSymbol] = []
    @Published public private(set) var holdings: [Holding] = []
    @Published public private(set) var alerts: [PriceAlert] = []
    @Published public private(set) var saved: [SavedStory] = []
    @Published public private(set) var votes: [StoryVote] = []
    @Published public private(set) var pins: [MapPin] = []
    @Published public private(set) var chats: [ChatLog] = []
    @Published public private(set) var ideas: [Idea] = []
    @Published public private(set) var history: [HistoryEntry] = []
    @Published public private(set) var links: [SavedLink] = []
    @Published public private(set) var automations: [Automation] = []
    @Published public private(set) var notices: [Notice] = []
    @Published public private(set) var channels: [TranscriptChannel] = []
    // YTT page data (NuzevaYTT). Synced desk records.
    @Published public private(set) var yttSources: [YTTSource] = []
    @Published public private(set) var yttSettings = YTTSettings()
    @Published public private(set) var yttSearches: [YTTSavedSearch] = []
    @Published public var yttBusy = false
    /// The Primary's queue. A client copies it while the YTT page is open.
    @Published public internal(set) var yttStatus = YTTStatus()
    /// One service for as long as the store is open, so there is one queue and one request rate.
    var yttCore: YTTService?, yttChecked = Date.distantPast, yttDueRunning = false, yttAsks = 0, yttTickets: Set<String> = [], yttResults: [String: YTTOutcome] = [:]
    /// Tests replace these.
    public var yttTransport: YTTransport = YTNetwork.shared, yttPace = YTTPace()
    @Published public private(set) var prefs = DeskPrefs()
    @Published public private(set) var brief: Brief?
    // Feedback on briefs (NuzevaBrief) and found connections (NuzevaConnect). Synced desk records.
    @Published public private(set) var briefFeedback: [BriefFeedback] = []
    @Published public private(set) var briefGuidance = BriefGuidance()
    @Published public private(set) var insights: [Insight] = []
    @Published public private(set) var connectionRules = ConnectionRules.merged([])
    @Published public internal(set) var analysis: AnalysisProgress?
    @Published public internal(set) var analysisNote = ""
    var analysisJob: Task<Void, Never>?
    /// What the Library tab says about the encyclopedia here and on the Primary.
    @Published public internal(set) var wikiShown = WikiShown()
    /// Tests answer prompts here, so no test starts a model.
    public var answerer: (@Sendable (_ system: String, _ prompt: String, _ max: Int) async throws -> Generated)?

    /// Export, import and undo, as the Data & Backup panel shows them.
    public private(set) lazy var portability = PortabilityModel(self)
    public private(set) var search: SearchIndex?, wiki: WikiLibrary?
    public let worker = ModelWorker()
    let http: HTTPFetching
    private var loop: Task<Void, Never>?, reindexWanted = false, runningRules: Set<String> = []
    public struct Toast: Equatable, Identifiable { public let id = UUID(); public let text: String, bad: Bool }

    public init(paths: AppPaths = AppPaths(), headless: Bool = false, name: String? = nil, http: HTTPFetching = HTTPClient.shared) {
        self.paths = paths; self.headless = headless; if let name { try? SafeFile.write(Data(name.utf8), to: paths.file("name")) }; self.name = name ?? (try? String(contentsOf: paths.file("name"), encoding: .utf8)); self.http = http
        prefsUnreadable = Engine.prefsUnreadable(paths); local = Engine.loadPrefs(paths); Theme.apply(local)
    }
    /// True when ui.json exists but cannot be read or decoded as settings.
    static func prefsUnreadable(_ paths: AppPaths) -> Bool {
        let url = paths.file("ui.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        guard let data = try? Data(contentsOf: url) else { return true }
        return (try? Coding.decoder.decode(LocalPrefs.self, from: data)) == nil
    }
    /// Reads ui.json. Once, on the first launch after the update that made System the default, a saved "slate" or "huddy" becomes "system".
    /// The move is recorded in ui.json as "themeSystemMoved": true, so a later choice of HUDdy or HUDdy Slate stays.
    static func loadPrefs(_ paths: AppPaths) -> LocalPrefs {
        let url = paths.file("ui.json"), data = try? Data(contentsOf: url)
        var l = SafeFile.load(LocalPrefs.self, from: url) ?? LocalPrefs()
        guard !l.themeSystemMoved, !FileManager.default.fileExists(atPath: url.path) || (data != nil && (try? Coding.decoder.decode(LocalPrefs.self, from: data!)) != nil) else { return l }
        if l.theme == "slate" || l.theme == "huddy" { l.theme = "system" }
        l.themeSystemMoved = true
        try? SafeFile.save(l, to: url)
        return l
    }
    var prefsWritable: Bool { !prefsUnreadable }
    /// Takes the settings file an import or an undo wrote, byte for byte. A file that could not be read at launch stays untouched.
    func takePrefs(_ d: Data) throws {
        guard !prefsUnreadable else { throw NuzevaError("The settings file on this Mac could not be read, so settings were not changed.") }
        local = try Coding.decoder.decode(LocalPrefs.self, from: d); try SafeFile.write(d, to: paths.file("ui.json"))
    }
    public var hasStore: Bool { DataStore.exists(paths) }
    public var macName: String { name ?? MacInfo.current().name }
    public var isPrimary: Bool { link?.isPrimary ?? true }
    public var canWrite: Bool { storeState == .ready && !(link?.isFrozen ?? false) }

    // MARK: Start and stop
    public func open(port: UInt16 = Nuzeva.port, browse: Bool = true, loops: Bool = true) async throws {
        try paths.ensure(); try await use(try DataStore(paths: paths, device: macName), port: port, browse: browse, loops: loops)
    }
    public func use(_ s: DataStore, port: UInt16 = Nuzeva.port, browse: Bool = true, loops: Bool = true) async throws {
        stop(); openedAt = Date(); store = s; storeState = s.state; openYTT(s)
        search = try? SearchIndex(paths.file("search.sqlite")); openWiki()
        world = SafeFile.load(WorldCache.self, from: paths.file("cache/world.json")) ?? WorldCache()
        s.desk.onChange = { [weak self] k in Task { @MainActor in self?.loadDesk(k) } }
        loadDesk(nil)
        let l = try NodeLink(paths: paths, store: s, name: name, port: port, headless: headless); link = l
        l.onEvent = { [weak self] _ in Task { @MainActor in self?.pullLink() } }
        l.onStatus = { [weak self] in Task { @MainActor in self?.pullLink() } }
        l.onVaultChanged = { [weak self] in Task { @MainActor in self?.reindex() } }
        l.onRequest = { [weak self] m in try await self?.answer(m) }
        try await l.start(browse: browse); pullLink(); refreshModels(); ready = true; reindex(); portability.opened()
        if loops { loop = Task { [weak self] in while !Task.isCancelled { await self?.tick(); try? await Task.sleep(nanoseconds: 5_000_000_000) } } }
    }
    public func stop() { loop?.cancel(); loop = nil; closeYTT(); analysisJob?.cancel(); link?.stop(); link = nil; store = nil; ready = false; Task { [worker] in await worker.stop() } }
    func openWiki() { guard let s = store else { return }; wiki = WikiLibrary(adopted: s.config.wiki?.resolve(), own: paths.file("wiki-own.sqlite"), expected: s.config.wiki != nil); wikiShown = WikiShown(); Task { await refreshWiki() } }

    func pullLink() {
        guard let l = link else { return }
        let f = l.fleet.fleet; if f != fleet { fleet = f }; if l.nearby != nearby { nearby = l.nearby }; if l.status != sync { sync = l.status }; if l.events != linkEvents { linkEvents = l.events }
        let c = l.pairing.current(); if c != pairCode { pairCode = c }
    }
    private(set) var openedAt = Date()
    private var lastTick: [String: Date] = [:]
    private func every(_ k: String, _ s: Double, _ now: Date) -> Bool { if let l = lastTick[k], now.timeIntervalSince(l) < s { return false }; lastTick[k] = now; return true }
    func tick(now: Date = Date()) async {
        guard let s = store else { return }
        let was = s.state; _ = s.checkDrive()
        if s.state != was { storeState = s.state; loadDesk(nil); reindex(); openWiki(); say(s.isReady ? "The data drive is back." : "The data drive is away. You are looking at the last copy.", bad: !s.isReady); if s.isReady { link?.scanAsPrimary() } }
        pullLink()
        if let f = focusEnd, f <= now { focusEnd = nil; notify("Focus time is over", "Take a short break.") }
        let away = !isPrimary && !sync.connected
        if isPrimary || away {
            if every("news", 600, now) { Task { await self.refreshNews() } }
            if every("hazards", 300, now) { Task { await self.refreshHazards() } }
            if every("quotes", 300, now) { Task { await self.refreshQuotes() } }
        } else if every("pull", 45, now) { Task { await self.pullWorld() } }
        if isPrimary, s.isReady { await runDue(now: now) }
        // YTT schedules and retries run on the Primary, window or headless, checked once a minute, beside the rest of the loop.
        if isPrimary, s.isReady, now.timeIntervalSince(yttChecked) >= 60 { yttChecked = now; Task { await self.runYTTDue(now: now) } }
        if every("mirror", 60, now), s.mirrors { let f = index.files; Task.detached { s.refreshMirror(f) } }
        if every("snaps", 60, now) { refreshSnapshots() }
    }
    public func say(_ t: String, bad: Bool = false) { let x = Toast(text: t, bad: bad); toast = x; Task { try? await Task.sleep(nanoseconds: bad ? 8_000_000_000 : 4_000_000_000); if toast?.id == x.id { toast = nil } } }
    /// Runs something that can fail and shows the reason if it does.
    public func attempt(_ ok: String? = nil, _ f: () throws -> Void) { do { try f(); if let ok { say(ok) } } catch { say(error.localizedDescription, bad: true) } }
    public func attempt(_ ok: String? = nil, _ f: @escaping () async throws -> Void) { Task { do { try await f(); if let ok { say(ok) } } catch { say(error.localizedDescription, bad: true) } } }

    // MARK: Desk
    func loadDesk(_ kind: String?) {
        guard let d = store?.desk else { return }
        func on(_ k: String) -> Bool { kind == nil || kind == k }
        if on("task") { tasks = d.all(TaskItem.self) }; if on("event") { events = d.all(EventItem.self).sorted { $0.start < $1.start } }; if on("feed") { feeds = d.all(FeedSource.self).sorted { $0.name.lowercased() < $1.name.lowercased() } }; if on("topic") { topics = d.all(Topic.self).sorted { ($0.weight, $1.name) > ($1.weight, $0.name) } }
        if on("watch") { watch = d.all(WatchSymbol.self).sorted { $0.order < $1.order } }; if on("holding") { holdings = d.all(Holding.self) }; if on("alert") { alerts = d.all(PriceAlert.self) }; if on("saved") { saved = d.all(SavedStory.self).sorted { $0.savedAt > $1.savedAt } }
        if on("vote") { votes = d.all(StoryVote.self) }; if on("pin") { pins = d.all(MapPin.self) }; if on("chat") { chats = d.all(ChatLog.self).sorted { $0.at > $1.at } }; if on("idea") { ideas = d.all(Idea.self).sorted { $0.createdAt > $1.createdAt } }
        if on("history") { history = d.all(HistoryEntry.self).sorted { $0.at > $1.at } }; if on("link") { links = d.all(SavedLink.self).sorted { $0.at > $1.at } }; if on("automation") { automations = d.all(Automation.self).sorted { $0.name < $1.name } }; if on("notice") { notices = d.all(Notice.self).sorted { $0.at > $1.at } }
        if on("channel") { channels = d.all(TranscriptChannel.self).sorted { $0.name < $1.name } }; if on(YTTSource.kind) { yttSources = d.all(YTTSource.self).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }; if on(YTTSettings.kind) { yttSettings = d.get(YTTSettings.self, "main") ?? YTTSettings() }; if on(YTTSavedSearch.kind) { yttSearches = d.all(YTTSavedSearch.self).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }; if on("prefs") { prefs = d.get(DeskPrefs.self, "main") ?? DeskPrefs() }; if on("brief") { brief = d.get(Brief.self, "latest") }
        if on(BriefFeedback.kind) { briefFeedback = BriefFeedback.newestFirst(d.all(BriefFeedback.self)) }; if on(BriefGuidance.kind) { briefGuidance = d.get(BriefGuidance.self, "main") ?? BriefGuidance() }
        if on(Insight.kind) { insights = d.all(Insight.self).sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.id < $1.id } }; if on(ConnectionRule.kind) { connectionRules = ConnectionRules.merged(d.all(ConnectionRule.self)) }
        if ["topic", "vote", "prefs"].contains(where: on) { rerank() }
    }
    public func put<T: DeskItem>(_ x: T) { attempt { try need().desk.put(x) }; loadDesk(T.kind) }
    public func delete<T: DeskItem>(_ x: T) { attempt { try need().desk.delete(T.self, x.id) }; loadDesk(T.kind) }
    func need() throws -> DataStore { guard let s = store else { throw NuzevaError("Nuzeva is not set up yet.") }; try s.requireWritable(); return s }
    public func setPrefs(_ f: (inout DeskPrefs) -> Void) { var p = prefs; f(&p); put(p) }
    public func toggle(_ t: TaskItem) { var t = t; t.doneOn = t.isDone() ? nil : Clock.day(); put(t) }
    public var openTasks: [TaskItem] { let order = ["high": 0, "medium": 1, "low": 2]; return tasks.filter { !$0.isDone() }.sorted { (order[$0.priority] ?? 3, $0.due ?? "9", $0.createdAt) < (order[$1.priority] ?? 3, $1.due ?? "9", $1.createdAt) } }
    public var nextEvent: EventItem? { events.first { $0.start > Date() } }

    // MARK: Notes
    public func reindex() {
        guard let s = store else { return }
        if indexing { reindexWanted = true; return }
        indexing = true; let old = index, find = search, vault = s.vault, model = local.searchModel
        Task.detached(priority: .utility) {
            let files = try? vault.scan(), next = files.map { BrainIndex(vault: vault, files: $0, previous: old) }
            if let next { try? find?.update(next); find?.prepareGraph(next, model: model) }
            await MainActor.run { if let next { self.index = next; self.dropUnreadableInsights() }; self.indexing = false; if self.reindexWanted { self.reindexWanted = false; self.reindex() } }
        }
    }
    public var visibleNotes: [Note] { index.visible(unlocked: unlocked) }
    public func note(_ p: String) -> Note? { index.notes[p].flatMap { unlocked || $0.privacy != .secret ? $0 : nil } }
    public func text(_ p: String) -> String { (try? store?.vault.text(p)) ?? "" }
    /// Returns the path the text ended up at. It differs when someone else changed the note first.
    @discardableResult public func save(_ text: String, to p: String, expected: String?) throws -> String {
        let s = try need(); guard canWrite else { throw NuzevaError("The Primary is being moved. Try again in a moment.") }
        let r = try s.save(text, to: p, expected: expected, from: macName); reindex()
        if case .keptBoth(let c) = r { say("This note changed somewhere else. Your text was kept as \u{201C}\((c as NSString).lastPathComponent)\u{201D}.", bad: true); return c }
        return p
    }
    @discardableResult public func newNote(_ title: String, body: String = "", folder: String = "00 Inbox", tags: [String] = [], source: String = "nuzeva", url: String? = nil) throws -> String {
        let s = try need(), t = title.trimmed.isEmpty ? "Untitled" : title.trimmed, para = folder.contains(" ") ? folder.split(separator: " ").dropFirst().first.map { $0.lowercased() } ?? "inbox" : folder.lowercased()
        let p = s.vault.newPath(folder: folder, title: t)
        return try save(NoteEdit.compose(title: t, body: body.isEmpty ? "# \(t)\n\n" : body, para: para, tags: tags, source: source, url: url), to: p, expected: nil)
    }
    public func dailyPath(_ d: Date = Date()) -> String { "Daily/\(Clock.day(d)).md" }
    @discardableResult public func daily(_ d: Date = Date()) throws -> String {
        let p = dailyPath(d), s = try need(); if s.vault.exists(p) { return p }
        let t = (try? s.vault.text("Templates/Daily.md")) ?? "---\ntitle: \"{{date:YYYY-MM-DD}}\"\ntags: [\"daily\"]\nprivacy: local\n---\n\n## Focus\n\n## Tasks\n\n## Log\n"
        return try save(NoteEdit.template(t, title: Clock.day(d), now: d), to: p, expected: nil)
    }
    public func capture(_ raw: String) throws -> String {
        let t = raw.trimmed; guard !t.isEmpty else { throw NuzevaError("Write something first.") }
        let first = t.components(separatedBy: "\n")[0].clipped(70); return try newNote(first, body: "# \(first)\n\n\(t)\n", tags: ["capture"])
    }
    public func toggle(_ t: NoteTask) { attempt { let s = try need(), src = try s.vault.text(t.note); guard let new = NoteEdit.toggle(t, in: src) else { throw NuzevaError("That line changed. Open the note and try again.") }; try save(new, to: t.note, expected: Hash.sha256(Data(src.utf8))) } }
    /// Moves or renames a note and updates every link that pointed at it.
    public func move(_ p: String, to new: String) throws {
        let s = try need(), old = (p as NSString).deletingPathExtension, name = (old as NSString).lastPathComponent, target = ((new as NSString).lastPathComponent as NSString).deletingPathExtension
        try s.vault.rename(p, to: new)
        if name != target { for q in index.incoming[p] ?? [] { let path = q == p ? new : q, src = try s.vault.text(path), t = NoteEdit.relink(src, from: [old, name], to: target); if t != src { try s.save(t, to: path, expected: Hash.sha256(Data(src.utf8)), from: "rename") } } }
        reindex()
    }
    public func trash(_ p: String) throws { let s = try need(); _ = try s.vault.moveToTrash(p); reindex(); say("Moved to Nuzeva's trash folder.") }
    public func linkNotes(_ a: String, _ b: String) throws { let s = try need(), src = try s.vault.text(a), name = ((b as NSString).lastPathComponent as NSString).deletingPathExtension; try save(src.trimmingCharacters(in: .newlines) + "\n\nRelated: [[\(name)]]\n", to: a, expected: Hash.sha256(Data(src.utf8))) }

    // MARK: Secret notes
    private struct Lock: Codable { var salt: Data, hash: String }
    public var hasPasscode: Bool { FileManager.default.fileExists(atPath: paths.file("passcode.json").path) }
    private static func stretch(_ code: String, _ salt: Data) -> String { var d = salt + Data(code.utf8); for _ in 0..<60_000 { d = Data(Hash.sha256(d + salt).utf8) }; return String(decoding: d, as: UTF8.self) }
    public func setPasscode(_ c: String) throws { guard c.count >= 4 else { throw NuzevaError("Use at least four characters.") }; let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) }); try SafeFile.save(Lock(salt: salt, hash: Self.stretch(c, salt)), to: paths.file("passcode.json"), permissions: 0o600); unlocked = true }
    public func unlock(_ c: String) -> Bool { guard let l = SafeFile.load(Lock.self, from: paths.file("passcode.json")), Self.stretch(c, l.salt) == l.hash else { return false }; unlocked = true; return true }

    // MARK: World
    func keepWorld() { try? SafeFile.save(world, to: paths.file("cache/world.json")) }
    func rerank() { ranked = Ranker.rank(world.stories, topics: topics, prefs: prefs, votes: votes, hours: 72) }
    public func refreshNews() async {
        guard refreshing.insert("news").inserted else { return }; defer { refreshing.remove("news") }
        let r = await FeedFetcher.fetch(feeds, http: http)
        world.feedsOK = r.ok.sorted(); world.feedsFailed = r.failed; world.storiesAt = Date()
        if !r.stories.isEmpty { var seen = Set(r.stories.map(\.url)); world.stories = r.stories + world.stories.filter { s in !r.ok.contains { id in feeds.first { $0.id == id }?.url == s.feedURL } && feeds.contains { $0.url == s.feedURL } && seen.insert(s.url).inserted } }
        keepWorld(); rerank()
    }
    public func refreshHazards() async {
        guard refreshing.insert("hazards").inserted else { return }; defer { refreshing.remove("hazards") }
        let r = await HazardFetcher.fetch(enabled: prefs.hazardSources, http: http)
        world.hazardsFailed = r.failed; if !r.ok.isEmpty { world.hazards = r.events; world.hazardsAt = Date() }; keepWorld()
    }
    public func refreshQuotes() async {
        guard refreshing.insert("quotes").inserted else { return }; defer { refreshing.remove("quotes") }
        let want = Array(NSOrderedSet(array: watch.map(\.id) + holdings.map(\.symbol) + alerts.map(\.symbol))) as? [String] ?? []
        let r = await MarketFetcher(http: http).quotes(want, sources: prefs.marketSources)
        world.quotesFailed = r.failed; if !r.quotes.isEmpty { let got = Set(r.quotes.map(\.symbol)); world.quotes = r.quotes + world.quotes.filter { !got.contains($0.symbol) && want.contains($0.symbol) }; world.quotesAt = Date() }
        keepWorld()
        if isPrimary, storeState == .ready { for a in Alerts.crossed(alerts, quotes: world.quotes) { put(a); post("\(a.symbol) is \(a.above ? "above" : "below") \(Fmt.price(a.price))", "Now \(Fmt.price(world.quotes.first { $0.symbol == a.symbol }?.price ?? 0))", level: "warn", link: "MARKETS") } }
    }
    public func pullWorld() async {
        guard let l = link, !isPrimary, let r = try? await l.askPrimary(LinkMessage("world.get", .object(["since": .number(world.storiesAt?.timeIntervalSince1970 ?? 0), "h": .number(world.hazardsAt?.timeIntervalSince1970 ?? 0), "q": .number(world.quotesAt?.timeIntervalSince1970 ?? 0)]))), !r.body.isEmpty, let w = try? Coding.decoder.decode(WorldCache.self, from: r.body) else { return }
        world = w; keepWorld(); rerank()
    }
    public func quote(_ s: String) -> Quote? { world.quotes.first { $0.symbol == s } }
    public func label(_ s: String) -> String { let l = watch.first { $0.id == s }?.label ?? ""; return l.isEmpty ? (quote(s)?.name ?? s) : l }
    public func vote(_ s: Story, _ v: Int) { if votes.first(where: { $0.id == s.url })?.vote == v { delete(StoryVote(url: s.url, title: "", summary: "", vote: v)) } else { put(StoryVote(url: s.url, title: s.title, summary: s.summary, vote: v)) } }
    @discardableResult public func saveStory(_ s: Story, text: String? = nil) throws -> String {
        let p = try newNote(s.title, body: "# \(s.title)\n\n> \(s.source)\(s.published.map { " \u{00B7} " + Clock.day($0) } ?? "") \u{00B7} [Open the original](\(s.url))\n\n\((text?.isEmpty == false ? text! : s.summary))\n", tags: ["news"], source: "news", url: s.url)
        try need().desk.put(SavedStory(title: s.title, url: s.url, source: s.source, summary: s.summary, notePath: p)); loadDesk("saved"); return p
    }
    public func article(_ s: Story) async throws -> [String] {
        let html = String(decoding: try await http.get(s.url, headers: ["Accept": "text/html"]), as: UTF8.self)
        guard let p = HTMLText.article(html) else { throw NuzevaError("This site does not share the text outside its own page.") }; return p
    }

    // MARK: Notices
    public func post(_ title: String, _ body: String, level: String = "info", link: String = "") { guard let s = store, s.isReady else { return }; try? s.desk.put(Notice(title: title, body: body, level: level, link: link)); for n in s.desk.all(Notice.self).sorted(by: { $0.at > $1.at }).dropFirst(200) { try? s.desk.delete(Notice.self, n.id) }; loadDesk("notice"); notify(title, body) }
    func notify(_ t: String, _ b: String) {
        guard !headless, Bundle.main.bundleIdentifier == Nuzeva.bundleID else { return }
        let c = UNMutableNotificationContent(); c.title = t; c.body = b; UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in if ok { UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) } }
    }

    // MARK: Snapshots
    public func refreshSnapshots() { guard let s = store, s.isReady else { return }; let d = s.dataURL; Task.detached { let l = Snapshots(dataFolder: d).list(); await MainActor.run { if l != self.snapshots { self.snapshots = l } } } }
    public func snapshot(_ why: String) async throws { let s = try need(), d = s.dataURL; _ = try await Task.detached { try Snapshots(dataFolder: d).take(vault: s.vault, desk: s.desk.folder, reason: why) }.value; refreshSnapshots() }
    public func restore(_ x: Snapshot) async throws -> Int { let s = try need(), d = s.dataURL; let n = try await Task.detached { try Snapshots(dataFolder: d).restore(x, vault: s.vault, desk: s.desk) }.value; loadDesk(nil); reindex(); refreshSnapshots(); return n }

    // MARK: Linking
    public func showCode() { guard isPrimary, let l = link else { return }; _ = l.pairing.renew(ttl: headless ? nil : 120); pullLink() }
    public func hideCode() { link?.pairing.close(); pullLink() }
    public func join(_ n: NearbyMac?, address: String, port: UInt16, code: String) async throws { guard let l = link else { throw NuzevaError("Nuzeva is not set up yet.") }; try await l.join(n, address: address, port: port, code: code); pullLink(); await l.syncNow(); pullLink(); loadDesk(nil); reindex(); await pullWorld() }
    public func becomePrimary() async throws { try await link?.becomePrimary(); pullLink() }
    public func takeOver() async { await link?.takeOver(); pullLink() }

    /// Answers other Macs.
    func answer(_ m: LinkMessage) async throws -> LinkMessage? {
        switch m.op {
        case "world.get":
            if m.args["since"]?.double ?? 0 >= world.storiesAt?.timeIntervalSince1970 ?? 0, m.args["h"]?.double ?? 0 >= world.hazardsAt?.timeIntervalSince1970 ?? 0, m.args["q"]?.double ?? 0 >= world.quotesAt?.timeIntervalSince1970 ?? 0 { return LinkMessage("ok") }
            return LinkMessage("ok", body: try Coding.encoder.encode(world))
        case "model.has": return LinkMessage("ok", .object(["model": .string(answerModel?.id ?? "")]))
        case "model.generate":
            guard let a = answerModel else { throw NuzevaError("The Primary has no answer model.") }
            let g = try await worker.generate(a, system: m.args["system"]?.string ?? "", prompt: m.args["prompt"]?.string ?? "", maxTokens: min(800, m.args["max"]?.int ?? 500))
            return LinkMessage("ok", .object(["text": .string(g.text), "model": .string(g.model), "tokens": .number(Double(g.tokens)), "seconds": .number(g.seconds)]))
        case "wiki.status", "wiki.search", "wiki.article": return try await answerWiki(m)
        default: return try await answerYTT(m)
        }
    }
    func setModelBusy(_ s: String) { modelBusy = s }
    func setDownload(_ id: String, _ p: Double?) { downloading[id] = p }
    func setModels(_ m: [LocalModel]) { models = m }
    func setRules(_ id: String, _ on: Bool) -> Bool { if on { return runningRules.insert(id).inserted }; runningRules.remove(id); return true }
}

public enum Fmt {
    public static func price(_ v: Double) -> String { let f = NumberFormatter(); f.numberStyle = .decimal; f.minimumFractionDigits = 2; f.maximumFractionDigits = abs(v) < 1 ? 4 : 2; return f.string(from: v as NSNumber) ?? "\(v)" }
    public static func percent(_ v: Double) -> String { String(format: "%+.2f%%", v) }
}
