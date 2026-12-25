import XCTest
import NuzevaAdopt
import NuzevaLink
import NuzevaLibrary
import NuzevaYTT
@preconcurrency import NuzevaUI

final class YTTTests: XCTestCase {
    func testRefsParseVideosPlaylistsChannelsAndHandles() {
        XCTAssertEqual(YTRefs.parse("https://www.youtube.com/watch?v=dQw4w9WgXcQ"), YTRef(kind: .video, id: "dQw4w9WgXcQ", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertEqual(YTRefs.parse("https://youtu.be/dQw4w9WgXcQ?t=3")?.kind, .video)
        XCTAssertEqual(YTRefs.parse("https://www.youtube.com/shorts/dQw4w9WgXcQ")?.id, "dQw4w9WgXcQ")
        XCTAssertEqual(YTRefs.parse("dQw4w9WgXcQ")?.kind, .video)
        XCTAssertEqual(YTRefs.parse("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLabcdefghijk")?.kind, .video)
        XCTAssertEqual(YTRefs.parse("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLabcdefghijk", preferPlaylist: true)?.kind, .playlist)
        XCTAssertEqual(YTRefs.parse("https://www.youtube.com/playlist?list=PLabcdefghijk")?.id, "PLabcdefghijk")
        XCTAssertEqual(YTRefs.parse("PLabcdefghijk")?.kind, .playlist)
        XCTAssertEqual(YTRefs.parse("@veritasium")?.kind, .channel)
        XCTAssertEqual(YTRefs.parse("https://www.youtube.com/@veritasium/videos")?.id, "@veritasium")
        XCTAssertEqual(YTRefs.parse("https://www.youtube.com/channel/UCXuqSBlHAE6Xw-yeJA0Tunw")?.id, "UCXuqSBlHAE6Xw-yeJA0Tunw")
        XCTAssertNil(YTRefs.parse("https://example.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertNil(YTRefs.parse(""))
    }

    func testOneOffVideoAndPlaylistFirstNSaveInLibraryFormatAndKeepExistingNotes() async throws {
        let vault = sampleVault(), before = treeHash(vault)
        let s = try makeStore("YTT", adopt: vault)
        let yt = FakeYouTube(["aaaaaaaaaa1": .init("Talk one", "2026-12-01"), "aaaaaaaaaa2": .init("Talk two", "2026-12-02"), "aaaaaaaaaa3": .init("Talk three", "2026-12-03"), "aaaaaaaaaa4": .init("Talk four", "2026-12-04")]), y = YTTService(store: s, transport: yt, pace: .test(), auth: { .none })
        let tool = try fakeYtDlp(tempDir("yt"), list: yt.order, title: "Ice talks")
        var o = YTTService.GrabOptions(); o.first = 2
        let one = await y.grab("https://www.youtube.com/watch?v=aaaaaaaaaa1", o, tool: tool)
        XCTAssertTrue(one.ok, one.message); XCTAssertEqual(one.saved.count, 1); XCTAssertTrue(one.saved[0].hasPrefix("30 Resources/YouTube/One-Off/"), one.saved[0])
        let text = try s.vault.text(one.saved[0]), f = FrontMatter(text)
        XCTAssertEqual(f.string("video_id"), "aaaaaaaaaa1"); XCTAssertEqual(f.string("channel"), "Fixture Channel"); XCTAssertEqual(f.string("ytt_origin"), "one-off"); XCTAssertEqual(f.string("transcript_source"), "innertube"); XCTAssertEqual(f.string("published"), "2026-12-01"); XCTAssertTrue(f.list("tags").contains("one-off"))
        XCTAssertTrue(text.contains("- [00:00:01](https://www.youtube.com/watch?v=aaaaaaaaaa1&t=1s) Welcome to Talk one. ^s0000"), text)
        let again = await y.grab("aaaaaaaaaa1", o, tool: tool); XCTAssertTrue(again.message.contains("already"), again.message); XCTAssertEqual(try s.vault.text(one.saved[0]), text)
        o.follow = true
        let pl = await y.grab("https://www.youtube.com/playlist?list=PLfixturelist1", o, tool: tool)
        XCTAssertTrue(pl.ok, pl.message); XCTAssertEqual(pl.saved.count, 1, "first 2 of the playlist, one already saved: \(pl.message)")
        XCTAssertEqual(FrontMatter(try s.vault.text(pl.saved[0])).string("playlist_id"), "PLfixturelist1")
        let src = await y.sources(); XCTAssertEqual(src.map(\.id), ["playlist:PLfixturelist1"]); XCTAssertEqual(src.first?.title, "Ice talks"); XCTAssertEqual(src.first?.scheduleOn, false)
        let after = treeHash(s.vault.root)
        for (p, h) in before { XCTAssertEqual(after[p], h, "existing note changed: \(p)") }
        let bad = await y.grab("not a link", o, tool: tool); XCTAssertFalse(bad.ok)
        o.follow = false; let none = await y.grab("aaaaaaaaaa3", o, tool: nil); XCTAssertTrue(none.ok, "a single video needs no yt-dlp: \(none.message)")
    }

    func testFollowPauseResumeRemoveAndTakeoutCSVAndZip() async throws {
        let s = try makeStore("YTTF"), y = YTTService(store: s)
        let a = try await y.follow("@glaciers"); XCTAssertEqual(a.scope, "channel")
        _ = try await y.follow("https://www.youtube.com/playlist?list=PLfixturelist2")
        do { _ = try await y.follow("https://www.youtube.com/watch?v=aaaaaaaaaa1"); XCTFail("a video is not a channel") } catch {}
        try await y.setPaused(a.id, true); var l = await y.sources(); XCTAssertEqual(l.first { $0.id == a.id }?.paused, true)
        try await y.setPaused(a.id, false); l = await y.sources(); XCTAssertEqual(l.first { $0.id == a.id }?.paused, false)
        try await y.setPausedAll(true); var st = await y.settings(); XCTAssertTrue(st.pausedAll)
        try await y.setPausedAll(false)
        let csv = "Channel Id,Channel Url,Channel Title\nUCaaaaaaaaaaaaaaaaaaaaaa,http://www.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaaa,\"Talks, with commas\"\nUCbbbbbbbbbbbbbbbbbbbbbb,http://www.youtube.com/channel/UCbbbbbbbbbbbbbbbbbbbbbb,Second \"quoted\" channel\nUCaaaaaaaaaaaaaaaaaaaaaa,http://www.youtube.com/channel/UCaaaaaaaaaaaaaaaaaaaaaa,Duplicate\n"
        let dir = tempDir("takeout"), csvFile = dir.appendingPathComponent("subscriptions.csv"); put(csv, csvFile)
        var r = try await y.importTakeout(csvFile); XCTAssertTrue(r.ok, r.message); XCTAssertTrue(r.message.contains("2 channels added"), r.message)
        r = try await y.importTakeout(csvFile); XCTAssertTrue(r.message.contains("0 channels added, 2 already followed"), r.message)
        l = await y.sources(); XCTAssertTrue(l.contains { $0.title == "Talks, with commas" && $0.origin == "takeout" }); XCTAssertTrue(l.contains { $0.title == "Second quoted channel" })
        let zipDir = dir.appendingPathComponent("Takeout/YouTube and YouTube Music/subscriptions"); try fm.createDirectory(at: zipDir, withIntermediateDirectories: true)
        put("Channel Id,Channel Url,Channel Title\nUCcccccccccccccccccccccc,http://www.youtube.com/channel/UCcccccccccccccccccccccc,Zipped channel\n", zipDir.appendingPathComponent("subscriptions.csv"))
        let zip = dir.appendingPathComponent("takeout.zip"), p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.arguments = ["-qr", zip.path, "Takeout"]; p.currentDirectoryURL = dir; try p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0)
        r = try await y.importTakeout(zip); XCTAssertTrue(r.message.contains("1 channels added"), r.message)
        let before = await y.sources(); try await y.unfollow("playlist:PLfixturelist2"); let after = await y.sources(); XCTAssertEqual(after.count, before.count - 1)
        // Library channels followed before the YTT page become YTT sources once.
        try await y.adoptLibraryChannels([TranscriptChannel(id: "c1", name: "Old channel", url: "https://www.youtube.com/@oldchannel")])
        try await y.adoptLibraryChannels([TranscriptChannel(id: "c1", name: "Old channel", url: "https://www.youtube.com/@oldchannel")])
        let fin = await y.sources(); XCTAssertEqual(fin.filter { $0.key == "@oldchannel" }.count, 1)
    }

    func testSchedulesIntervalClockWindowDaysZonesAndChecks() throws {
        let tz = TimeZone(identifier: "America/New_York")!
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date { cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))! }
        var s = YTTSource(scope: "channel", key: "@a", title: "A", url: "https://www.youtube.com/@a", now: at(2026, 12, 1, 0, 0))
        XCTAssertFalse(YTTSchedule.isDue(s, now: at(2026, 12, 2, 0, 0)), "off by default")
        s.scheduleOn = true
        XCTAssertTrue(YTTSchedule.isDue(s, now: at(2026, 12, 1, 0, 1)), "interval runs once when switched on")
        s.lastRun = at(2026, 12, 1, 0, 1); s.everyMinutes = 360
        XCTAssertFalse(YTTSchedule.isDue(s, now: at(2026, 12, 1, 5, 0)))
        XCTAssertTrue(YTTSchedule.isDue(s, now: at(2026, 12, 1, 6, 2)))
        s.paused = true; XCTAssertFalse(YTTSchedule.isDue(s, now: at(2026, 12, 3, 0, 0)), "paused source")
        s.paused = false
        // Clock: 07:30 on Mondays and Wednesdays, New York. 2026-12-21 is a Monday.
        s.mode = "clock"; s.times = ["07:30"]; s.days = ["mon", "wed"]; s.timezone = "America/New_York"; s.lastRun = at(2026, 12, 20, 12, 0)
        XCTAssertFalse(YTTSchedule.isDue(s, now: at(2026, 12, 21, 7, 29)))
        XCTAssertTrue(YTTSchedule.isDue(s, now: at(2026, 12, 21, 7, 30)))
        XCTAssertEqual(YTTSchedule.next(s, now: at(2026, 12, 21, 7, 30)), at(2026, 12, 23, 7, 30))
        s.lastRun = at(2026, 12, 21, 7, 30)
        XCTAssertFalse(YTTSchedule.isDue(s, now: at(2026, 12, 22, 9, 0)), "Tuesday is not a chosen day")
        // A different zone: at 00:00 New York on Dec 20 it is 14:00 in Tokyo, so the next 07:30 Tokyo run is Dec 21.
        s.timezone = "Asia/Tokyo"; s.days = []; s.lastRun = at(2026, 12, 20, 0, 0)
        var tokyo = Calendar(identifier: .gregorian); tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(YTTSchedule.next(s, now: at(2026, 12, 20, 0, 0)), tokyo.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 7, minute: 30)))
        // Window 08:00-22:00 every 120 minutes.
        s.mode = "window"; s.windowBy = "every"; s.windowStart = "08:00"; s.windowEnd = "22:00"; s.everyMinutes = 120; s.timezone = "America/New_York"; s.lastRun = at(2026, 12, 21, 0, 0)
        let runs = YTTSchedule.runs(s, after: at(2026, 12, 21, 0, 0), through: at(2026, 12, 21, 23, 59), anchor: at(2026, 12, 21, 0, 0))
        XCTAssertFalse(runs.isEmpty)
        for r in runs { let m = cal.component(.hour, from: r) * 60 + cal.component(.minute, from: r); XCTAssertTrue(m >= 480 && m < 1320, "run outside window: \(r)") }
        // Checks
        var bad = s; bad.everyMinutes = 5; if case .success = YTTSchedule.check(bad) { XCTFail("5 minutes accepted") }
        bad = s; bad.timezone = "Mars/Base"; if case .success = YTTSchedule.check(bad) { XCTFail("bad zone accepted") }
        bad = s; bad.mode = "clock"; bad.times = ["25:00"]; if case .success = YTTSchedule.check(bad) { XCTFail("bad time accepted") }
        XCTAssertEqual(YTTSchedule.parseTimes("18:00, 7:30, 18:00"), ["07:30", "18:00"])
        XCTAssertTrue(YTTSchedule.summary(s).contains("08:00"))
    }

    func testSearchBooleanFieldsFiltersSavedSearchesAndInbox() async throws {
        func item(_ path: String, _ title: String, _ channel: String, _ published: String, _ dur: String, _ source: String, _ lang: String, _ tags: [String], _ lines: [String], oneOff: Bool = false, playlist: String = "") -> (YTTItem, Transcript) {
            var body = "---\ntitle: \"\(title)\"\nchannel: \(channel)\npublished: \(published)\nduration: \"\(dur)\"\nvideo_id: \(title.replacingOccurrences(of: " ", with: ""))\ntranscript_source: \(source)\nlanguage: \(lang)\ntags: [\(tags.map { "\"\($0)\"" }.joined(separator: ","))]\n"
            if oneOff { body += "ytt_origin: one-off\n" }; if !playlist.isEmpty { body += "playlist_id: \(playlist)\n" }
            body += "---\n\n# \(title)\n\n## Transcript\n\n" + lines.enumerated().map { "- [00:0\($0.offset):00](https://www.youtube.com/watch?v=x&t=\($0.offset * 60)s) \($0.element) ^s000\($0.offset)" }.joined(separator: "\n") + "\n"
            let n = Note(path: path, text: body, sha: "x", modified: Date()), t = Transcript(note: n, text: body)
            return (YTTSearch.item(note: n, text: body, lines: t.lines.count), t)
        }
        let all = [
            item("30 Resources/YouTube/Ice Lab/A.md", "Glacier flow", "Ice Lab", "2026-12-01", "10:00", "yt-dlp", "en", ["youtube", "transcript"], ["The glacier moves.", "Official numbers are late."]),
            item("30 Resources/YouTube/Ice Lab/B.md", "Ice cores", "Ice Lab", "2026-11-01", "45:00", "yt-dlp-auto", "en", ["youtube", "transcript", "climate"], ["Cores show old air.", "The glacier is old."]),
            item("30 Resources/YouTube/One-Off/C.md", "Rocket launch", "Space Cast", "2026-12-10", "05:00", "yt-dlp", "es", ["youtube", "transcript", "one-off"], ["Launch day arrived.", "No ice here."], oneOff: true, playlist: "PLspace"),
        ]
        func q(_ f: (inout YTTFilters) -> Void) -> [String] { var x = YTTFilters(); f(&x); return YTTSearch.run(all, filters: x).map(\.item.title) }
        XCTAssertEqual(Set(q { $0.query = "glacier" }), ["Glacier flow", "Ice cores"])
        XCTAssertEqual(q { $0.query = "glacier AND old" }, ["Ice cores"])
        XCTAssertEqual(q { $0.query = "glacier NOT old" }, ["Glacier flow"])
        XCTAssertEqual(Set(q { $0.query = "rocket OR cores" }), ["Ice cores", "Rocket launch"])
        XCTAssertEqual(q { $0.query = "\"official numbers\"" }, ["Glacier flow"])
        XCTAssertEqual(q { $0.query = "title:cores" }, ["Ice cores"])
        XCTAssertEqual(q { $0.query = "channel:space" }, ["Rocket launch"])
        XCTAssertEqual(q { $0.query = "tag:climate" }, ["Ice cores"])
        XCTAssertEqual(q { $0.channel = "Ice Lab"; $0.dateFrom = "2026-11-15" }, ["Glacier flow"])
        XCTAssertEqual(q { $0.dateTo = "2026-11-30" }, ["Ice cores"])
        XCTAssertEqual(q { $0.durationMinS = 2000 }, ["Ice cores"])
        XCTAssertEqual(q { $0.durationMaxS = 400 }, ["Rocket launch"])
        XCTAssertEqual(q { $0.source = "auto" }, ["Ice cores"])
        XCTAssertEqual(q { $0.language = "es" }, ["Rocket launch"])
        XCTAssertEqual(q { $0.tags = ["climate"] }, ["Ice cores"])
        XCTAssertEqual(q { $0.query = "glacier"; $0.sort = "relevance" }.first, "Glacier flow")
        let hit = YTTSearch.run(all, filters: { var x = YTTFilters(); x.query = "numbers"; return x }()).first; XCTAssertEqual(hit?.line, 1)
        // Inbox rail and scopes
        let items = all.map(\.0), src = [YTTSource(scope: "playlist", key: "PLspace", title: "Space list", url: "u"), YTTSource(scope: "channel", key: "@ice", title: "Ice Lab", url: "u")]
        let rail = YTTInbox.rail(items, sources: src)
        XCTAssertEqual(rail.all.count, 3); XCTAssertEqual(rail.oneOff?.count, 1); XCTAssertEqual(rail.playlists.map(\.label), ["Space list"]); XCTAssertEqual(Set(rail.channels.map(\.label)), ["Ice Lab", "Space Cast"])
        XCTAssertEqual(YTTInbox.scope(items, "channel:Ice Lab").count, 2); XCTAssertEqual(YTTInbox.scope(items, "playlist:PLspace").map(\.title), ["Rocket launch"]); XCTAssertEqual(YTTInbox.scope(items, YTTInbox.oneOff).map(\.title), ["Rocket launch"])
        XCTAssertTrue(items.first { $0.title == "Rocket launch" }!.isOneOff)
        // Saved searches are desk records
        let s = try makeStore("YTTS"), y = YTTService(store: s)
        var f = YTTFilters(); f.query = "glacier"; f.channel = "Ice Lab"
        try await y.saveSearch("Glacier talks", f)
        var saved = await y.searches(); XCTAssertEqual(saved.first?.filters, f)
        try await y.deleteSearch(saved[0].id); saved = await y.searches(); XCTAssertTrue(saved.isEmpty)
    }

    func testAdoptedTranscriptsStayReadableAndUnchanged() async throws {
        let vault = sampleVault(), before = treeHash(vault)
        let s = try makeStore("YTTA", adopt: vault), v = s.vault
        let notes = BrainIndex(vault: v, files: try v.scan()).notes.values.filter(\.isTranscript)
        XCTAssertFalse(notes.isEmpty)
        for n in notes { let t = Transcript(note: n, text: try v.text(n.path)); let it = YTTSearch.item(note: n, text: try v.text(n.path), lines: t.lines.count); XCTAssertFalse(it.videoID.isEmpty); XCTAssertFalse(t.lines.isEmpty) }
        let y = YTTService(store: s, transport: FakeYouTube(["bbbbbbbbbb1": .init("Demo talk", "2026-12-05", channel: "Demo Channel")]), pace: .test(), auth: { .none })
        let r = await y.grab("bbbbbbbbbb1", YTTService.GrabOptions(), tool: nil); XCTAssertEqual(r.saved.count, 1)
        let after = treeHash(v.root); for (p, h) in before { XCTAssertEqual(after[p], h, p) }
        // The Library reads the new note like any adopted one.
        let n = BrainIndex(vault: v, files: try v.scan()).notes[r.saved[0]]!; XCTAssertTrue(n.isTranscript)
        XCTAssertEqual(Transcript(note: n, text: try v.text(n.path)).lines.map(\.text).first, "Welcome to Demo talk.")
    }
}

@MainActor final class YTTEngineTests: XCTestCase {
    var live: [Engine] = []
    override func tearDown() async throws { live.forEach { $0.stop() }; live = [] }
    func engine(_ n: String, vault: URL? = nil, yt: FakeYouTube = FakeYouTube([:])) async throws -> Engine {
        let h = tempDir(n), p = AppPaths(home: h.appendingPathComponent("home")), e = Engine(paths: p, headless: true, name: n, http: StubHTTP()); live.append(e); e.yttTransport = yt; e.yttPace = .test()
        try await e.use(try DataStore.create(paths: p, dataFolder: h.appendingPathComponent("Nuzeva"), adoptVault: vault, device: n), port: 0, browse: false, loops: false)
        try? await Task.sleep(nanoseconds: 100_000_000); await until("index") { !e.indexing }; return e
    }
    func until(_ w: String, _ s: Double = 25, _ f: @escaping @MainActor () -> Bool) async { let end = Date().addingTimeInterval(s); while Date() < end { if f() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }; XCTFail("timed out: \(w)") }

    /// A headless Primary runs a due YTT schedule from its own loop and the new note reaches a linked client.
    func testHeadlessPrimaryRunsScheduleAndClientReceivesTranscript() async throws {
        let p = try await engine("YTTP", vault: sampleVault(), yt: FakeYouTube(["cccccccccc1": .init("Scheduled talk", "2026-12-20")])), c = try await engine("YTTC")
        let y = try XCTUnwrap(p.yttService)
        var s = try await y.follow("@scheduledchannel"); s.scheduleOn = true; s.mode = "interval"; s.everyMinutes = 60
        _ = try await y.saveSchedule(s); p.reloadYTT()
        let tool = try fakeYtDlp(tempDir("yt"), list: [("cccccccccc1", "Scheduled talk")])
        setenv("NUZEVA_YTDLP", tool.path, 1); defer { unsetenv("NUZEVA_YTDLP") }
        XCTAssertTrue(p.headless)
        await p.runYTTDue(now: Date())
        await until("index sees the scheduled transcript") { p.index.notes.values.contains { $0.title == "Scheduled talk" } }
        let items = await p.yttItems()
        XCTAssertTrue(items.contains { $0.0.title == "Scheduled talk" }, "schedule did not save a transcript: \(p.yttSources.map(\.lastNote))")
        XCTAssertEqual(p.yttSources.first?.lastNote.hasPrefix("1 new"), true, "\(p.yttSources.map(\.lastNote))")
        // Not due again right away.
        await p.runYTTDue(now: Date().addingTimeInterval(60)); let again = await p.yttItems(); XCTAssertEqual(again.filter { $0.0.title == "Scheduled talk" }.count, 1)
        p.showCode()
        try await c.join(nil, address: "127.0.0.1", port: try XCTUnwrap(p.link).port, code: try XCTUnwrap(p.pairCode).digits)
        await until("transcript reaches the client") { c.index.notes.values.contains { $0.title == "Scheduled talk" } }
        await until("followed channel reaches the client") { c.yttSources.contains { $0.key == "@scheduledchannel" } }
        let path = try XCTUnwrap(c.index.notes.values.first { $0.title == "Scheduled talk" }?.path)
        XCTAssertEqual(c.text(path), p.text(path))
    }

    func testPausedAllStopsSchedules() async throws {
        let p = try await engine("YTTPause", yt: FakeYouTube(["dddddddddd1": .init("Paused talk", "2026-12-20")])), y = try XCTUnwrap(p.yttService)
        var s = try await y.follow("@paused"); s.scheduleOn = true; _ = try await y.saveSchedule(s)
        try await y.setPausedAll(true)
        let notes = await y.runDue(tool: nil); XCTAssertTrue(notes.isEmpty)
        let got = await p.yttItems(); XCTAssertFalse(got.contains { $0.0.title == "Paused talk" })
    }

    /// A client keeps no queue. Its Run goes to the Primary, and its own sign-in choice is never used.
    func testClientRunsOnThePrimaryAndCopiesItsQueue() async throws {
        let yt = FakeYouTube(["eeeeeeeeee1": .init("Primary talk", "2026-12-20")]), mine = FakeYouTube([:])
        let p = try await engine("YTTRunP", yt: yt), c = try await engine("YTTRunC", yt: mine)
        p.showCode(); try await c.join(nil, address: "127.0.0.1", port: try XCTUnwrap(p.link).port, code: try XCTUnwrap(p.pairCode).digits)
        await until("the client is linked") { c.sync.connected && !c.isPrimary }
        c.local.youtubeAuthMode = "browser"; c.local.youtubeAuthBrowser = "firefox"
        XCTAssertTrue(p.yttRunsHere); XCTAssertFalse(c.yttRunsHere)
        let r = await c.yttGrab("eeeeeeeeee1", YTTService.GrabOptions()); XCTAssertTrue(r.ok, r.message); XCTAssertEqual(r.saved.count, 1)
        XCTAssertTrue(mine.log.isEmpty, "the client asked YouTube itself"); XCTAssertFalse(yt.log.isEmpty)
        await until("the note reaches the client") { c.index.notes.values.contains { $0.title == "Primary talk" } }
        await c.pullYTT(); XCTAssertEqual(c.yttStatus.jobs.map(\.id), ["eeeeeeeeee1"]); XCTAssertEqual(c.yttStatus.jobs.first?.client, "ANDROID"); XCTAssertFalse(c.yttStatus.signIn, "the client's choice does not count")
        let file = try XCTUnwrap(c.store).dataURL.appendingPathComponent(YTTQueueFile.name); XCTAssertFalse(fm.fileExists(atPath: file.path))
        // With the Primary away the client says so and does not download by itself.
        p.stop(); await until("the client sees that") { !c.sync.connected }
        let away = await c.yttGrab("eeeeeeeeee2", YTTService.GrabOptions()); XCTAssertFalse(away.ok); XCTAssertTrue(away.message.contains("Primary"), away.message); XCTAssertTrue(mine.log.isEmpty)
    }

    /// The Library's sync uses the same queue, and one channel's Run updates the page's Last run.
    func testLibrarySyncUsesTheSameQueueAndRunSetsLastRun() async throws {
        let p = try await engine("YTTLib", yt: FakeYouTube(["ffffffffff1": .init("Library talk", "2026-12-20")]))
        setenv("NUZEVA_YTDLP", try fakeYtDlp(tempDir("yt"), list: [("ffffffffff1", "Library talk")]).path, 1); defer { unsetenv("NUZEVA_YTDLP") }
        p.put(TranscriptChannel(id: "l1", name: "Library channel", url: "https://www.youtube.com/@librarychannel")); XCTAssertNil(p.yttSettings.lastRun)
        let said = try await p.syncTranscripts(); XCTAssertTrue(said.contains("1 new"), said)
        XCTAssertEqual(p.yttStatus.jobs.first?.source ?? "", "channel:@librarychannel"); XCTAssertNotNil(p.channels.first?.lastSync)
        let one = try await XCTUnwrap(p.yttService).follow("@single"); p.reloadYTT(); let before = p.yttSettings.lastRun
        try? await Task.sleep(nanoseconds: 20_000_000); _ = await p.yttRun(one.id)
        XCTAssertNotEqual(p.yttSettings.lastRun, before); XCTAssertTrue(p.yttSettings.lastNote.hasPrefix("@single") || p.yttSettings.lastNote.contains("new"), p.yttSettings.lastNote)
    }
}
