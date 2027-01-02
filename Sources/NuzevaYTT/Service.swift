import Foundation
import NuzevaCore
import NuzevaBrain
import NuzevaStore
import NuzevaLibrary

public struct YTTOutcome: Codable, Sendable {
    public var ok = true
    public var message = ""
    public var saved: [String] = []
    public var already = 0
    /// Videos per outcome in this run.
    public var counts: [String: Int] = [:]
    /// Every step of a channel test.
    public var steps: [String] = []
    public init(ok: Bool = true, message: String = "") { self.ok = ok; self.message = message }
}

/// Runs YTT work against one Mac's store: grabs, followed sources, schedules, Takeout and saved searches.
/// The vault is the adopted SecondBrain, so new notes are normal vault files that sync to linked Macs.
/// The Primary keeps one of these for as long as it runs, so there is one queue and one request rate for every way to start a download.
public actor YTTService {
    public let store: DataStore
    let gate: YTTGate
    private let auth: @Sendable () -> YouTubeAuth
    private var q: YTTQueueFile, loaded: URL
    /// Videos being fetched now. Two runs never fetch the same one.
    private var active: Set<String> = []
    private var tell: (@Sendable (YTTStatus) -> Void)?
    private var halted = false
    /// Stops after the video in hand, for a Mac that is no longer the Primary or is closing.
    public func setHalted(_ h: Bool) { halted = h }
    /// AUTH is this Mac's YouTube sign-in choice. It is read for each run, so a change in Settings counts at once.
    public init(store: DataStore, transport: YTTransport = YTNetwork.shared, pace: YTTPace = YTTPace(), auth: @escaping @Sendable () -> YouTubeAuth = { .current() }) {
        self.store = store; self.auth = auth
        loaded = store.dataURL.appendingPathComponent(YTTQueueFile.name); q = SafeFile.load(YTTQueueFile.self, from: loaded) ?? YTTQueueFile()
        gate = YTTGate(transport: transport, pace: pace, limits: q.limits)
    }
    var desk: DeskStore { store.desk }

    public func sources() -> [YTTSource] { desk.all(YTTSource.self).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
    public func settings() -> YTTSettings { desk.get(YTTSettings.self, "main") ?? YTTSettings() }
    public func searches() -> [YTTSavedSearch] { desk.all(YTTSavedSearch.self).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }

    func writable() throws { try store.requireWritable() }

    // MARK: Followed channels and playlists
    @discardableResult public func follow(_ raw: String, origin: String = "added") throws -> YTTSource {
        try writable()
        guard let ref = YTRefs.parse(raw, preferPlaylist: true), ref.kind != .video else { throw NuzevaError("Paste a channel or playlist address, an @handle or a channel id.") }
        let s = YTTSource(scope: ref.kind.rawValue, key: ref.id, title: ref.id, url: ref.url, origin: origin)
        if let old = desk.get(YTTSource.self, s.id) { return old }
        try desk.put(s); return s
    }
    public func unfollow(_ id: String) async throws { try writable(); try desk.delete(YTTSource.self, id); await openQueue(); for j in q.jobs.values where j.source == id && j.state == .waiting { q.jobs[j.id] = nil }; q.sources[id] = nil; await keep() }
    public func setPaused(_ id: String, _ paused: Bool) throws { try writable(); guard var s = desk.get(YTTSource.self, id) else { return }; s.paused = paused; try desk.put(s) }
    public func setPausedAll(_ p: Bool) throws { try writable(); var s = settings(); s.pausedAll = p; try desk.put(s) }
    public func setSettings(_ f: @Sendable (inout YTTSettings) -> Void) throws { try writable(); var s = settings(); f(&s); s.newest = min(500, max(1, s.newest)); try desk.put(s) }
    public func saveSchedule(_ s: YTTSource) throws -> YTTSource {
        try writable()
        switch YTTSchedule.check(s) {
        case .failure(let e): throw e
        case .success(var x): if var cur = desk.get(YTTSource.self, s.id) { cur.mode = x.mode; cur.everyMinutes = x.everyMinutes; cur.times = x.times; cur.windowStart = x.windowStart; cur.windowEnd = x.windowEnd; cur.windowBy = x.windowBy; cur.days = x.days; cur.timezone = x.timezone; cur.scheduleOn = x.scheduleOn; x = cur }; try desk.put(x); return x }
    }

    /// Channels followed in the Library's Sync panel before the YTT page existed show up here too, once.
    public func adoptLibraryChannels(_ channels: [TranscriptChannel]) throws {
        guard store.isReady else { return }
        for c in channels {
            guard let ref = YTRefs.parse(c.url, preferPlaylist: true), ref.kind != .video else { continue }
            let id = "\(ref.kind.rawValue):\(ref.id)"
            if desk.get(YTTSource.self, id) == nil, !desk.everything().contains(where: { $0.kind == YTTSource.kind && $0.id == id }) {
                var s = YTTSource(scope: ref.kind.rawValue, key: ref.id, title: c.name.hasPrefix("http") ? ref.id : c.name, url: ref.url, origin: "library"); s.paused = !c.enabled; try desk.put(s)
            }
        }
    }

    // MARK: Takeout
    public func importTakeout(_ file: URL) throws -> YTTOutcome {
        try writable()
        let list = try Takeout.read(file)
        guard !list.isEmpty else { return YTTOutcome(ok: false, message: "No channels were found in \(file.lastPathComponent).") }
        var added = 0, had = 0
        for c in list {
            let id = "channel:\(c.id)"
            if desk.get(YTTSource.self, id) != nil { had += 1; continue }
            let ref = YTRefs.parse(c.id) ?? YTRefs.parse(c.url)
            var s = YTTSource(scope: "channel", key: c.id, title: c.title, url: c.url.hasPrefix("http") ? c.url : (ref?.url ?? c.url), origin: "takeout"); s.paused = false
            try desk.put(s); added += 1
        }
        return YTTOutcome(message: "Takeout: \(added) channels added" + (had > 0 ? ", \(had) already followed" : "") + ".")
    }

    // MARK: Saved searches
    public func saveSearch(_ name: String, _ f: YTTFilters) throws { try writable(); let n = name.trimmed; guard !n.isEmpty else { throw NuzevaError("Name the search first.") }; try desk.put(YTTSavedSearch(name: n, filters: f)) }
    public func deleteSearch(_ id: String) throws { try writable(); try desk.delete(YTTSavedSearch.self, id) }

    // MARK: Queue file
    /// The data drive can come and go, so the file is read again when its place changes.
    private func openQueue() async {
        let u = store.dataURL.appendingPathComponent(YTTQueueFile.name); guard u != loaded else { return }
        loaded = u; q = SafeFile.load(YTTQueueFile.self, from: u) ?? YTTQueueFile(); await gate.restore(q.limits)
    }
    private func keep() async {
        q.limits = await gate.limits; q.prune()
        // Linked Macs that never run the queue get no file.
        let snapshot = q
        let expected = loaded
        store.performIfWritable { dataURL in
            let target = dataURL.appendingPathComponent(YTTQueueFile.name)
            guard expected == target,
                  !snapshot.jobs.isEmpty || !snapshot.sources.isEmpty || FileManager.default.fileExists(atPath: target.path) else { return }
            try? SafeFile.saveDurable(snapshot, to: target)
        }
        if let tell { tell(await status()) }
    }
    public func onChange(_ f: (@Sendable (YTTStatus) -> Void)?) async { tell = f; if let f { f(await status()) } }
    /// Waiting videos first, soonest first, then the ones finished last.
    public func status() async -> YTTStatus {
        await openQueue()
        var s = YTTStatus(); let now = gate.pace.now(), l = await gate.limits
        let wait = q.jobs.values.filter { $0.state == .waiting }.sorted { ($0.next ?? .distantPast, $1.added, $0.id) < ($1.next ?? .distantPast, $0.added, $1.id) }
        let done = q.jobs.values.filter { $0.state != .waiting }.sorted { ($0.last ?? $0.added, $0.id) > ($1.last ?? $1.added, $1.id) }
        s.jobs = Array(wait.prefix(200) + done.prefix(100)); s.waiting = wait.count; s.running = active.sorted()
        s.blockedUntil = await gate.blockedUntil(); s.resting = l.resting(now).map { .init(name: $0.name, until: $0.until) }
        s.lastHour = l.lastHour(now); s.perHour = gate.pace.perHour; s.signIn = auth().usesCookies; s.ytDlp = YTTDownloader.find() != nil
        return s
    }

    private func extractor(_ tool: URL?, _ languages: [String]) -> YTTExtractor { YTTExtractor(gate: gate, tool: tool, auth: auth(), languages: languages) }

    /// Fetches every video that is due and that PICK allows, newest first and one-offs before channels. Returns the ids it finished.
    private func drain(_ tool: URL?, _ pick: (YTTJob) -> Bool) async -> [String] {
        func due() -> YTTJob? {
            let t = gate.pace.now()
            return q.jobs.values.filter { $0.state == .waiting && !active.contains($0.id) && ($0.next ?? .distantPast) <= t && pick($0) }
                .max { ($0.isOneOff ? 1 : 0, $0.publishedAt ?? $0.added, $1.id) < ($1.isOneOff ? 1 : 0, $1.publishedAt ?? $1.added, $0.id) }
        }
        guard due() != nil else { return [] }
        var have = YTTNotes.have(store.vault), out: [String] = [], offline = 0
        while store.isReady, store.desk.writable, !halted, !Task.isCancelled, let j = due() {
            if await gate.blockedUntil() != nil { break }
            guard q.jobs[j.id]?.state == .waiting, active.insert(j.id).inserted else { continue }
            if let tell { tell(await status()) }
            let ex = extractor(tool, j.languages); var r = await ex.fetch(j.id), day = q.jobs[j.id]?.day ?? j.day
            if r.waitUntil != nil { active.remove(j.id); await keep(); break }
            if r.video != nil { if day.isEmpty { day = r.video!.published }; if day.isEmpty { day = await ex.published(j.id) }; r.video!.published = day }
            active.remove(j.id)
            // The source may have been removed while this ran.
            guard var cur = q.jobs[j.id] else { continue }
            cur.day = day; YTTRetry.settle(&cur, r, now: gate.pace.now())
            if let v = r.video {
                do { cur.path = try YTTNotes.save(v, vault: store.vault, have: &have, oneOff: cur.isOneOff, playlist: cur.playlist) ?? cur.path }
                catch { cur.state = .waiting; cur.outcome = nil; cur.detail = "The note could not be saved: \(error.localizedDescription)"; cur.next = gate.pace.now().addingTimeInterval(YTTRetry.base) }
            }
            q.jobs[cur.id] = cur; out.append(cur.id)
            if r.outcome.refused { await gate.queueRefused() } else if r.outcome == .saved { await gate.queueAccepted() }
            await keep()
            // Three videos in a row with no usable answer usually means this Mac is offline, so the rest keep their tries.
            offline = r.outcome == .networkError ? offline + 1 : 0; if offline >= 3 { break }
        }
        return out
    }

    /// Puts videos in the queue. A video whose note was deleted is fetched again.
    private func enqueue(_ l: [YtDlpProbe.Listed], source: String, playlist: String?, languages: [String], have: Set<String>, now: Date) {
        for v in l where !have.contains(v.id) {
            if var j = q.jobs[v.id] { if j.state == .saved { j.wake(); q.jobs[v.id] = j }; continue }
            q.jobs[v.id] = YTTJob(id: v.id, title: v.title, source: source, added: now, publishedAt: v.at, day: v.exact ? v.at.map { Clock.day($0) } ?? "" : "", playlist: playlist, languages: languages)
        }
    }

    /// "3 new, 2 waiting after a bot check, next try 14:20".
    private func tally(_ ids: [String], source: String?) -> YTTOutcome {
        var o = YTTOutcome(); let jobs = ids.compactMap { q.jobs[$0] }
        for j in jobs { if j.state == .saved, let p = j.path { o.saved.append(p) }; o.counts[j.outcome?.rawValue ?? "not_saved", default: 0] += 1 }
        func n(_ x: TranscriptOutcome) -> Int { o.counts[x.rawValue] ?? 0 }
        var p = ["\(o.saved.count) new"]
        for (x, words) in [(TranscriptOutcome.botCheck, "stopped by a bot check"), (.rateLimited, "rate limited"), (.needsPOToken, "needing a PO token"), (.networkError, "with a network error"), (.live, "live or upcoming"), (.restricted, "restricted"), (.noCaptions, "with no captions")] where n(x) > 0 { p.append("\(n(x)) \(words)") }
        if let k = o.counts["not_saved"] { p.append("\(k) could not be written") }
        if let source {
            let left = q.jobs.values.filter { $0.source == source && $0.state == .waiting }, idle = left.filter { $0.next == nil && !active.contains($0.id) }.count
            if idle > 0 { p.append("\(idle) queued") }
            if let t = left.compactMap(\.next).min() { p.append("next try \(Self.clock(t, now: gate.pace.now()))") }
        }
        o.message = p.joined(separator: ", "); return o
    }
    static func clock(_ t: Date, now: Date) -> String { Clock.format(t, Clock.day(t) == Clock.day(now) ? "HH:mm" : "EEE HH:mm") }

    // MARK: Grabs
    public struct GrabOptions: Codable, Sendable { public var first = 5, follow = false, languages: [String] = ["en"]; public init() {} }

    /// One video, or the first N videos of a playlist or channel. What cannot be saved now stays in the queue and is tried again.
    public func grab(_ raw: String, _ o: GrabOptions, tool: URL? = YTTDownloader.find()) async -> YTTOutcome {
        guard let ref = YTRefs.parse(raw) else { return YTTOutcome(ok: false, message: "That is not a YouTube video, playlist or channel address.") }
        do { try writable() } catch { return YTTOutcome(ok: false, message: error.localizedDescription) }
        await openQueue()
        let have = YTTNotes.have(store.vault), now = gate.pace.now(), langs = o.languages.isEmpty ? ["en"] : o.languages
        if ref.kind == .video, have.contains(ref.id) { return YTTOutcome(message: "That video is already in your transcripts. Nothing was changed.") }
        let first = ref.kind == .video ? 1 : min(500, max(1, o.first)), playlist = ref.kind == .playlist ? ref.id : nil
        var list = [YtDlpProbe.Listed(id: ref.id, title: ref.id)], title = ""
        if ref.kind != .video {
            let d = YTTDiscovery(gate: gate, tool: tool, auth: auth(), extractor: extractor(tool, langs)), l = await d.list(ref.url, limit: first)
            list = l.videos; title = l.title
            if l.refusal != nil {
                // The feed has the newest 15 without yt-dlp.
                guard let f = await d.feed(ref, channelID: ref.kind == .channel ? await d.channelID(ref) : nil) else { await keep(); return YTTOutcome(ok: false, message: "Nothing was saved: \(l.detail)") }
                list = f.videos; title = f.title
            }
            list = Array(list.prefix(first))
        }
        enqueue(list, source: YTTJob.oneOff, playlist: playlist, languages: langs, have: have, now: now)
        let ids = Set(list.map(\.id)).subtracting(have)
        for id in ids where q.jobs[id]?.state != .saved && !active.contains(id) { q.jobs[id]?.wake() }
        await keep()
        do {
            if o.follow, ref.kind != .video { var s = try follow(ref.url, origin: "grab"); if !title.isEmpty, s.title == s.key { s.title = title; try desk.put(s) } }
            else if ref.kind != .video, !title.isEmpty, var s = desk.get(YTTSource.self, "\(ref.kind.rawValue):\(ref.id)"), s.title == s.key { s.title = title; try desk.put(s) }
        } catch { return YTTOutcome(ok: false, message: error.localizedDescription) }
        let ran = await drain(tool) { ids.contains($0.id) }
        // Another run may be fetching one of these already.
        while !active.isDisjoint(with: ids) { try? await Task.sleep(nanoseconds: 100_000_000) }
        var out = tally(ids.sorted(), source: nil); out.already = list.count - ids.count
        let left = ids.compactMap { q.jobs[$0] }.filter { $0.state != .saved }
        if ref.kind == .video, let j = left.first {
            out.ok = false; out.message = "Nothing was saved: " + Self.explain(j, now: gate.pace.now())
            if !ran.contains(j.id), j.last == nil { out.message = "Queued. YouTube requests are resting" + ((await gate.blockedUntil()).map { " until \(Self.clock($0, now: gate.pace.now()))" } ?? " for now") + ", and Nuzeva gets this video after that." }
            return out
        }
        if list.isEmpty { out.message = "Nothing new was found for that \(ref.kind.rawValue)."; return out }
        let what = ref.kind == .video ? "video" : "\(ref.kind.rawValue), first \(first)", rest = out.message.components(separatedBy: ", ").dropFirst()
        out.message = "\(out.saved.count) new transcript\(out.saved.count == 1 ? "" : "s") saved (\(what))" + (out.already > 0 ? ", \(out.already) already there" : "") + rest.map { ", " + $0 }.joined() + "."
        return out
    }
    /// One video's outcome in a sentence, with the next try.
    static func explain(_ j: YTTJob, now: Date) -> String {
        var s = "\(j.outcome?.label.lowercased() ?? "not tried yet")"
        if !j.detail.isEmpty { s += " (\(j.detail))" }
        if let t = j.next { s += ". Nuzeva tries again at \(clock(t, now: now))" } else if j.gaveUp { s += ". Nuzeva stopped trying; Retry now starts again" }
        return s.hasSuffix(".") ? s : s + "."
    }

    // MARK: Followed sources
    /// Finds and saves what is new in one followed source. SINCE backfills every video from that day on.
    public func sync(_ id: String, since: String? = nil, tool: URL? = YTTDownloader.find(), now: Date = Date()) async -> YTTOutcome {
        let o = await run(id, since: since, tool: tool, now: now)
        // The page's own Last run counts a single channel's run too.
        if store.isReady, let s = desk.get(YTTSource.self, id) { var x = settings(); x.lastRun = now; x.lastNote = "\(s.title): \(o.message)".clipped(400); try? desk.put(x) }
        return o
    }
    private func run(_ id: String, since: String?, tool: URL?, now: Date) async -> YTTOutcome {
        guard let s = desk.get(YTTSource.self, id) else { return YTTOutcome(ok: false, message: "That source is no longer followed.") }
        do { try writable() } catch { return YTTOutcome(ok: false, message: error.localizedDescription) }
        if let since, Clock.date(since) == nil || since.count != 10 { return YTTOutcome(ok: false, message: "The date must look like 2026-12-20.") }
        await openQueue()
        let set = settings(), have = YTTNotes.have(store.vault)
        guard let ref = YTRefs.parse(s.url, preferPlaylist: s.isPlaylist) else { return YTTOutcome(ok: false, message: "\(s.title) has no usable address.") }
        let d = YTTDiscovery(gate: gate, tool: tool, auth: auth(), extractor: extractor(tool, set.languages)), jobs = q.jobs
        let f = await d.find(ref, state: q.sources[id] ?? .init(), newest: set.newest, since: since) { have.contains($0) || jobs[$0] != nil }
        var out: YTTOutcome
        if f.videos.isEmpty, f.refusal != nil { await keep(); out = YTTOutcome(ok: false, message: "Failed: \(f.detail)"); if let r = f.refusal { out.counts[r.rawValue] = 1 } }
        else {
            var st = q.sources[id] ?? .init(); if !f.channelID.isEmpty { st.channelID = f.channelID }; if f.listed { st.listed = now }; q.sources[id] = st
            enqueue(f.videos, source: id, playlist: s.isPlaylist ? s.key : nil, languages: set.languages, have: have, now: gate.pace.now()); await keep()
            out = tally(await drain(tool) { $0.source == id }, source: id)
            if since != nil { out.message = "\(f.videos.count) found since \(since!): " + out.message; if f.refusal != nil { out.message += ", but the list may be incomplete (\(f.detail.clipped(120)))" } }
        }
        if var cur = desk.get(YTTSource.self, id) { if !f.title.isEmpty, cur.title == cur.key { cur.title = f.title }; cur.lastRun = now; cur.lastNote = out.message; cur.lastCount = out.saved.count; try? desk.put(cur) }
        return out
    }

    /// Before build 24 a refused video could be counted as "without captions", and its id was not kept. Listing the source again finds each of those videos.
    func needsRecheck(_ s: YTTSource) -> Bool { !s.paused && q.sources[s.id] == nil && s.lastNote.contains("without captions") }

    /// Runs every schedule that is due, then every video whose next try has come. Called by the Primary's own loop, so it runs while the headless Primary runs.
    public func runDue(now: Date = Date(), tool: URL? = YTTDownloader.find()) async -> [String] {
        guard store.isReady, store.desk.writable else { return [] }
        guard !settings().pausedAll else { return [] }
        await openQueue()
        var notes: [String] = []
        for s in sources() where YTTSchedule.isDue(s, now: now) || needsRecheck(s) { let r = await run(s.id, since: nil, tool: tool, now: now); notes.append("\(s.title): \(r.message)") }
        let on = Set(sources().filter { !$0.paused }.map(\.id)), ran = await drain(tool) { $0.isOneOff || on.contains($0.source) }
        if !ran.isEmpty {
            notes.append("Queue: \(tally(ran, source: nil).message)")
            for id in Set(ran.compactMap { q.jobs[$0]?.source }) { if var s = desk.get(YTTSource.self, id) { let t = tally(ran.filter { q.jobs[$0]?.source == id }, source: id); s.lastNote = t.message; s.lastCount = t.saved.count; try? desk.put(s) } }
        }
        if !notes.isEmpty { var x = settings(); x.lastRun = now; x.lastNote = notes.joined(separator: "; ").clipped(400); try? desk.put(x) }
        return notes
    }

    /// Runs every followed source that is not paused, or only the ones named in ONLY.
    public func runAll(only: Set<String>? = nil, tool: URL? = YTTDownloader.find(), now: Date = Date()) async -> YTTOutcome {
        let on = sources().filter { !$0.paused && (only?.contains($0.id) ?? true) }
        guard !on.isEmpty else { return YTTOutcome(message: "No followed channels or playlists to run.") }
        var out = YTTOutcome(), bad = 0
        for s in on { let r = await run(s.id, since: nil, tool: tool, now: now); out.saved += r.saved; out.counts.merge(r.counts, uniquingKeysWith: +); if !r.ok { bad += 1 } }
        let n = out.saved.count, held = [TranscriptOutcome.botCheck, .rateLimited, .needsPOToken, .networkError].reduce(0) { $0 + (out.counts[$1.rawValue] ?? 0) } - bad
        let more = (held > 0 ? ", \(held) waiting to be tried again" : "") + (bad > 0 ? ", \(bad) source\(bad == 1 ? "" : "s") failed" : "")
        var x = settings(); x.lastRun = now; x.lastNote = "\(n) new" + more; try? desk.put(x)
        out.ok = bad == 0; out.message = "Run finished: \(n) new transcript\(n == 1 ? "" : "s")" + more + "."; return out
    }

    // MARK: Controls
    /// Checks a source's feed and the newest video's captions. Nothing is saved.
    public func test(_ id: String, tool: URL? = YTTDownloader.find()) async -> YTTOutcome {
        guard let s = desk.get(YTTSource.self, id), let ref = YTRefs.parse(s.url, preferPlaylist: s.isPlaylist) else { return YTTOutcome(ok: false, message: "That source is no longer followed.") }
        await openQueue()
        let ex = extractor(tool, settings().languages), d = YTTDiscovery(gate: gate, tool: tool, auth: auth(), extractor: ex); var o = YTTOutcome(), newest: YtDlpProbe.Listed?
        var cid = q.sources[id]?.channelID ?? ""; if cid.isEmpty, ref.kind == .channel { cid = await d.channelID(ref) ?? "" }
        if let f = await d.feed(ref, channelID: cid.isEmpty ? nil : cid) { o.steps.append("Feed: \(f.videos.count) videos"); newest = f.videos.first } else {
            let l = await d.list(ref.url, limit: 1); o.steps.append("Feed: no answer"); o.steps.append(l.refusal.map { "yt-dlp list: \($0.label), \(l.detail)" } ?? "yt-dlp list: ready"); newest = l.videos.first
        }
        guard let v = newest else { await keep(); o.ok = false; o.message = "Test of \(s.title): no videos were found."; return o }
        let r = await ex.fetch(v.id); await keep()
        o.steps += r.attempts.map(\.line); o.ok = r.outcome == .saved || r.outcome == .noCaptions || r.outcome == .live; o.counts = [r.outcome.rawValue: 1]
        o.message = "Test of \(s.title): " + (r.outcome == .saved ? "works" : r.outcome.label.lowercased()) + " on \u{201C}\((v.title.isEmpty ? v.id : v.title).clipped(60))\u{201D}" + (r.outcome == .saved ? " with \([r.tier?.label ?? "", r.client == "yt-dlp" ? "" : r.client, r.track].filter { !$0.isEmpty }.joined(separator: ", "))" : r.detail.isEmpty ? "" : " (\(r.detail))") + ". Nothing was saved."
        return o
    }

    /// Tries waiting videos now, and the ones that had stopped: one video, one source, or all of them.
    public func retry(_ id: String? = nil, tool: URL? = YTTDownloader.find(), now: Date = Date()) async -> YTTOutcome {
        do { try writable() } catch { return YTTOutcome(ok: false, message: error.localizedDescription) }
        await openQueue()
        let ids = Set(q.jobs.values.filter { ($0.state == .waiting || $0.gaveUp || $0.id == id) && $0.state != .saved && (id == nil || $0.id == id || $0.source == id) && !active.contains($0.id) }.map(\.id))
        guard !ids.isEmpty else { return YTTOutcome(message: "Nothing is waiting to be tried again.") }
        for x in ids { q.jobs[x]?.wake() }
        await keep()
        let ran = await drain(tool) { ids.contains($0.id) }; var o = tally(ran, source: nil)
        if ran.count < ids.count { o.message += ", \(ids.count - ran.count) still queued" + ((await gate.blockedUntil()).map { " until \(Self.clock($0, now: gate.pace.now()))" } ?? "") }
        for src in Set(ran.compactMap { q.jobs[$0]?.source }) { if var s = desk.get(YTTSource.self, src) { let t = tally(ran.filter { q.jobs[$0]?.source == src }, source: src); s.lastNote = t.message; s.lastCount = t.saved.count; try? desk.put(s) } }
        var x = settings(); x.lastRun = now; x.lastNote = "Retry: \(o.message)".clipped(400); try? desk.put(x)
        o.message = "Retry finished: \(o.message)."; return o
    }

    /// Ends every rest, so the next run asks YouTube again at once. The hourly count stays.
    public func resetCooldowns() async -> YTTOutcome {
        await openQueue(); let n = await gate.limits.resting(gate.pace.now()).count, all = await gate.limits.all.until.map { $0 > gate.pace.now() } ?? false
        await gate.reset(); await keep()
        return YTTOutcome(message: n == 0 && !all ? "Nothing was cooling down." : "Cool-downs were reset. Waiting videos keep their next try; use Retry now to start them.")
    }
}
