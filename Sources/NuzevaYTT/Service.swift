import Foundation
import NuzevaCore
import NuzevaBrain
import NuzevaStore
import NuzevaLibrary

public struct YTTOutcome: Sendable {
    public var ok = true
    public var message = ""
    public var saved: [String] = []
    public var already = 0
    public init(ok: Bool = true, message: String = "") { self.ok = ok; self.message = message }
}

/// Runs YTT work against one Mac's store: grabs, followed sources, schedules, Takeout and saved searches.
/// The vault is the adopted SecondBrain, so new notes are normal vault files that sync to linked Macs.
public actor YTTService {
    public let store: DataStore
    public init(store: DataStore) { self.store = store }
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
    public func unfollow(_ id: String) throws { try writable(); try desk.delete(YTTSource.self, id) }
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

    // MARK: Grabs
    public struct GrabOptions: Sendable { public var first = 5, follow = false, languages: [String] = ["en"]; public init() {} }

    /// One video, or the first N videos of a playlist or channel.
    public func grab(_ raw: String, _ o: GrabOptions, tool: URL? = YTTDownloader.find()) async -> YTTOutcome {
        guard let ref = YTRefs.parse(raw) else { return YTTOutcome(ok: false, message: "That is not a YouTube video, playlist or channel address.") }
        guard let tool else { return YTTOutcome(ok: false, message: "yt-dlp is not on this Mac. Install it with Homebrew (brew install yt-dlp), or import caption files in Library.") }
        do { try writable() } catch { return YTTOutcome(ok: false, message: error.localizedDescription) }
        var have = YTTNotes.have(store.vault)
        if ref.kind == .video, have.contains(ref.id) { return YTTOutcome(message: "That video is already in your transcripts. Nothing was changed.") }
        let first = ref.kind == .video ? 1 : min(500, max(1, o.first))
        let f = await YTTDownloader.fetch(ref, limit: first, languages: o.languages, tool: tool, skip: ref.kind == .video ? [] : have)
        if let e = f.error, f.videos.isEmpty { return YTTOutcome(ok: false, message: "Nothing was saved: \(e)") }
        var out = YTTOutcome()
        let playlist = ref.kind == .playlist ? ref.id : nil
        do {
            for v in f.videos.prefix(first) {
                if let p = try YTTNotes.save(v, vault: store.vault, have: &have, oneOff: true, playlist: playlist) { out.saved.append(p) } else { out.already += 1 }
            }
            if o.follow, ref.kind != .video {
                var s = try follow(ref.url, origin: "grab")
                if let t = ref.kind == .playlist ? f.playlistTitle : f.channelTitle, s.title == s.key { s.title = t; try desk.put(s) }
            } else if ref.kind != .video, var s = desk.get(YTTSource.self, "\(ref.kind.rawValue):\(ref.id)"), let t = ref.kind == .playlist ? f.playlistTitle : f.channelTitle, s.title == s.key { s.title = t; try desk.put(s) }
        } catch { return YTTOutcome(ok: false, message: error.localizedDescription) }
        let what = ref.kind == .video ? "video" : "\(ref.kind.rawValue), first \(first)"
        out.message = "\(out.saved.count) new transcript\(out.saved.count == 1 ? "" : "s") saved (\(what))" + (out.already > 0 ? ", \(out.already) already there" : "") + (f.missing.count > 0 ? ", \(f.missing.count) without captions" : "") + "."
        if out.saved.isEmpty, f.videos.isEmpty, f.missing.isEmpty { out.message = "Nothing new was found for that \(ref.kind.rawValue)." }
        return out
    }

    /// Fetches the newest videos of one followed source and saves the ones not in the vault yet.
    public func sync(_ id: String, tool: URL? = YTTDownloader.find(), now: Date = Date()) async -> YTTOutcome {
        guard var s = desk.get(YTTSource.self, id) else { return YTTOutcome(ok: false, message: "That source is no longer followed.") }
        guard let tool else { return YTTOutcome(ok: false, message: "yt-dlp is not on this Mac.") }
        do { try writable() } catch { return YTTOutcome(ok: false, message: error.localizedDescription) }
        let set = settings()
        guard let ref = YTRefs.parse(s.url, preferPlaylist: s.isPlaylist) else { return YTTOutcome(ok: false, message: "\(s.title) has no usable address.") }
        var have = YTTNotes.have(store.vault)
        let f = await YTTDownloader.fetch(ref, limit: set.newest, languages: set.languages, tool: tool, skip: have)
        var out = YTTOutcome()
        if let e = f.error { out.ok = false; out.message = "Failed: \(e)" }
        else {
            do { for v in f.videos { if let p = try YTTNotes.save(v, vault: store.vault, have: &have, oneOff: false, playlist: s.isPlaylist ? s.key : nil) { out.saved.append(p) } else { out.already += 1 } } } catch { out.ok = false; out.message = error.localizedDescription }
            if out.ok { out.message = "\(out.saved.count) new" + (f.missing.count > 0 ? ", \(f.missing.count) without captions" : "") }
        }
        if var cur = desk.get(YTTSource.self, id) {
            if let t = s.isPlaylist ? f.playlistTitle : f.channelTitle, cur.title == cur.key { cur.title = t }
            cur.lastRun = now; cur.lastNote = out.message; cur.lastCount = out.saved.count; s = cur; try? desk.put(cur)
        }
        return out
    }

    /// Runs every schedule that is due. Called by the Primary's own loop, so it runs while the headless Primary runs.
    public func runDue(now: Date = Date(), tool: URL? = YTTDownloader.find()) async -> [String] {
        guard store.isReady, store.desk.writable else { return [] }
        let set = settings()
        guard !set.pausedAll else { return [] }
        var notes: [String] = []
        for s in sources() where YTTSchedule.isDue(s, now: now) {
            let r = await sync(s.id, tool: tool, now: now)
            notes.append("\(s.title): \(r.message)")
        }
        if !notes.isEmpty { var x = settings(); x.lastRun = now; x.lastNote = notes.joined(separator: "; ").clipped(400); try? desk.put(x) }
        return notes
    }

    public func runAll(tool: URL? = YTTDownloader.find(), now: Date = Date()) async -> YTTOutcome {
        let on = sources().filter { !$0.paused }
        guard !on.isEmpty else { return YTTOutcome(message: "No followed channels or playlists to run.") }
        var n = 0, bad = 0
        for s in on { let r = await sync(s.id, tool: tool, now: now); n += r.saved.count; if !r.ok { bad += 1 } }
        var x = settings(); x.lastRun = now; x.lastNote = "\(n) new" + (bad > 0 ? ", \(bad) failed" : ""); try? desk.put(x)
        return YTTOutcome(ok: bad == 0, message: "Run finished: \(n) new transcript\(n == 1 ? "" : "s")" + (bad > 0 ? ", \(bad) sources failed" : "") + ".")
    }
}
