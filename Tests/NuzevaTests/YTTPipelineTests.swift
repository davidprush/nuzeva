import XCTest
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaLibrary
import NuzevaYTT

final class YTTPipelineTests: XCTestCase {
    typealias V = FakeYouTube.Video
    let id = "aaaaaaaaaa1"
    func extractor(_ yt: FakeYouTube, tool: URL? = nil, auth: YouTubeAuth = .none, gate: YTTGate? = nil) -> YTTExtractor { YTTExtractor(gate: gate ?? YTTGate(transport: yt, pace: .test()), tool: tool, auth: auth, languages: ["en"]) }
    func service(_ yt: FakeYouTube, _ c: TestClock = TestClock(), store: DataStore? = nil, auth: YouTubeAuth = .none) throws -> (YTTService, DataStore) { let s = try store ?? makeStore("Q"); return (YTTService(store: s, transport: yt, pace: .test(c), auth: { auth }), s) }
    func job(_ y: YTTService, _ id: String) async throws -> YTTJob { let s = await y.status(); return try XCTUnwrap(s.jobs.first { $0.id == id }) }

    // MARK: Outcomes
    func testEveryOutcomeIsNamedForWhatHappened() async {
        func run(_ v: V? = nil, _ set: (FakeYouTube) -> Void = { _ in }) async -> TranscriptOutcome { let yt = FakeYouTube(v.map { [id: $0] } ?? [:]); set(yt); return await extractor(yt).fetch(id).outcome }
        let good = V("Talk", "2026-12-20"); var seen: [TranscriptOutcome: TranscriptOutcome] = [:]
        seen[.saved] = await run(good)
        seen[.noCaptions] = await run(V("Talk", "2026-12-20", tracks: []))
        seen[.botCheck] = await run(good) { $0.player = { _, _ in FakeYouTube.bot } }
        seen[.rateLimited] = await run(good) { $0.player = { _, _ in YTResponse(status: 429) } }
        seen[.needsPOToken] = await run(good) { $0.caption = { _ in YTResponse(status: 200) } }
        seen[.restricted] = await run(V("Talk", "2026-12-20", status: "LOGIN_REQUIRED", reason: "Sign in to confirm your age"))
        seen[.live] = await run(V("Talk", "2026-12-20", tracks: [], live: "live"))
        seen[.networkError] = await run(good) { $0.offline = true }
        for o in TranscriptOutcome.allCases { XCTAssertEqual(seen[o], o) }
        let more: [(TranscriptOutcome, V)] = [(.live, V("T", "", live: "upcoming")), (.live, V("T", "", status: "LIVE_STREAM_OFFLINE", reason: "Premieres in 3 hours")), (.restricted, V("T", "", status: "UNPLAYABLE", reason: "Join this channel to get access to members-only content")), (.restricted, V("T", "", status: "ERROR", reason: "Video unavailable")), (.botCheck, V("T", "", status: "LOGIN_REQUIRED")), (.networkError, V("T", "", status: "UNPLAYABLE", reason: "The page needs to be reloaded."))]
        for (o, v) in more { let got = await run(v); XCTAssertEqual(got, o, v.reason) }
    }
    func testWordsFromYtDlpAreClassified() {
        for (w, o) in [("ERROR: [youtube] x: Sign in to confirm you\u{2019}re not a bot.", TranscriptOutcome.botCheck), ("ERROR: Unable to download video subtitles for 'en': HTTP Error 429: Too Many Requests", .rateLimited), ("WARNING: [youtube] x: There are missing subtitles languages because a PO token was not provided.", .needsPOToken), ("ERROR: [youtube] x: Private video. Sign in if you've been granted access", .restricted), ("ERROR: [youtube] x: This live event will begin in 2 hours.", .live)] { XCTAssertEqual(PlayerAnswer.classify(words: w), o, w) }
        XCTAssertNil(PlayerAnswer.classify(words: "WARNING: [youtube] a429bcdefgh: something else")); XCTAssertNil(PlayerAnswer.classify(words: ""))
    }
    /// The bug in build 23: yt-dlp wrote an info file and a warning, and the video was counted as "without captions".
    func testARefusalIsNeverReportedAsNoCaptions() async throws {
        let info = #"{"id":"aaaaaaaaaa1","title":"Talk","channel":"C","subtitles":{},"automatic_captions":{},"formats":[]}"#
        for (err, want) in [("WARNING: [youtube] aaaaaaaaaa1: Sign in to confirm you're not a bot", TranscriptOutcome.botCheck), ("WARNING: [youtube] HTTP Error 429: Too Many Requests", .rateLimited), ("WARNING: PO token was not provided", .needsPOToken), ("", .networkError)] {
            let yt = FakeYouTube([id: V("Talk", "2026-12-20")]); yt.player = { _, _ in YTResponse(status: 500) }
            let r = await extractor(yt, tool: try fakeYtDlp(tempDir("yt"), tracks: info, err: err)).fetch(id); XCTAssertEqual(r.outcome, want, err); XCTAssertTrue(r.confirmedBy.isEmpty)
        }
        for refused in [FakeYouTube.bot, YTResponse(status: 429)] {
            let yt = FakeYouTube([id: V("Talk", "2026-12-20")]), c = TestClock(), (y, s) = try service(yt, c); yt.player = { n, _ in n == "WEB" ? nil : refused }
            let r = await y.grab(id, .init(), tool: nil); XCTAssertFalse(r.ok); XCTAssertFalse(r.message.lowercased().contains("no captions")); XCTAssertFalse(r.message.contains("without captions"))
            var j = try await job(y, id); XCTAssertEqual(j.state, .waiting); XCTAssertNotNil(j.next); XCTAssertTrue(j.outcome!.refused)
            // YouTube relents, and the queue saves it with no one pressing anything.
            yt.player = nil; var notes = await y.runDue(tool: nil); XCTAssertTrue(notes.isEmpty, "not before its time"); c.add(3600)
            notes = await y.runDue(tool: nil); j = try await job(y, id); XCTAssertEqual(j.state, .saved, "\(notes)"); XCTAssertTrue(s.vault.exists(j.path!))
        }
    }
    func testNoCaptionsNeedsTwoClients() async {
        let yt = FakeYouTube([id: V("Talk", "2026-12-20", tracks: [])]); var r = await extractor(yt).fetch(id)
        XCTAssertEqual(r.outcome, .noCaptions); XCTAssertEqual(r.confirmedBy, ["ANDROID", "IOS"]); XCTAssertEqual(r.attempts.map(\.client), ["ANDROID", "IOS"], "both checks are shown")
        yt.player = { c, _ in c == "ANDROID" ? nil : FakeYouTube.bot }; r = await extractor(yt).fetch(id); XCTAssertEqual(r.outcome, .botCheck); XCTAssertEqual(r.confirmedBy, ["ANDROID"])
        yt.player = { c, _ in c == "ANDROID" ? nil : YTResponse(status: 500) }; r = await extractor(yt).fetch(id); XCTAssertEqual(r.outcome, .networkError)
        yt.player = { c, _ in c == "ANDROID" || c == "ANDROID_VR" ? nil : FakeYouTube.bot }; r = await extractor(yt).fetch(id); XCTAssertEqual(r.outcome, .noCaptions); XCTAssertEqual(r.confirmedBy, ["ANDROID", "ANDROID_VR"])
    }

    // MARK: Waterfall
    func testWaterfallRotatesClientsThenYtDlpThenWatchPageThenSignIn() async throws {
        let yt = FakeYouTube([id: V("Talk", "2026-12-20")]), probe = #"{"id":"aaaaaaaaaa1","title":"Talk","channel":"C","upload_date":"20261220","duration":125,"formats":[{}],"subtitles":{"en":[{"ext":"vtt","url":"https://www.youtube.com/api/timedtext?v=aaaaaaaaaa1&lang=en&fmt=vtt"}]},"automatic_captions":{"fr":[{"url":"https://www.youtube.com/api/timedtext?v=aaaaaaaaaa1&lang=en&kind=asr&tlang=fr&fmt=vtt"}]}}"#
        let bot = "ERROR: [youtube] aaaaaaaaaa1: Sign in to confirm you're not a bot.", signed = YouTubeAuth(mode: .browser, browser: "firefox")
        yt.player = { c, _ in c == "ANDROID" ? FakeYouTube.bot : nil }
        var r = await extractor(yt).fetch(id); XCTAssertEqual(r.outcome, .saved); XCTAssertEqual(r.client, "IOS"); XCTAssertEqual(r.tier, .innertube); XCTAssertEqual(r.attempts.map(\.outcome), [.botCheck, .saved])
        yt.player = { c, _ in ["ANDROID", "IOS"].contains(c) ? FakeYouTube.bot : nil }; r = await extractor(yt).fetch(id); XCTAssertEqual(r.client, "ANDROID_VR")
        yt.player = { _, _ in FakeYouTube.bot }
        var dir = tempDir("yt"); r = await extractor(yt, tool: try fakeYtDlp(dir, tracks: probe), auth: signed).fetch(id)
        XCTAssertEqual(r.tier, .ytDlp); XCTAssertEqual(r.track, "en manual"); XCTAssertEqual(r.video?.source, "yt-dlp"); XCTAssertFalse(try String(contentsOf: dir.appendingPathComponent("args.log"), encoding: .utf8).contains("--cookies"), "no sign-in while tier 2 works")
        yt.player = { c, _ in c == "WEBPAGE" ? nil : FakeYouTube.bot }; r = await extractor(yt, tool: try fakeYtDlp(tempDir("yt"), err: bot), auth: signed).fetch(id); XCTAssertEqual(r.tier, .watchPage); XCTAssertEqual(r.client, "WEB")
        yt.player = { _, _ in FakeYouTube.bot }
        dir = tempDir("yt"); r = await extractor(yt, tool: try fakeYtDlp(dir, err: bot, cookiesTracks: probe), auth: signed).fetch(id); XCTAssertEqual(r.tier, .signIn); XCTAssertEqual(r.outcome, .saved)
        let calls = try String(contentsOf: dir.appendingPathComponent("args.log"), encoding: .utf8).split(separator: "\n"); XCTAssertEqual(calls.count, 2); XCTAssertFalse(calls[0].contains("--cookies")); XCTAssertTrue(calls[1].contains("--cookies-from-browser firefox"))
        // Off: never. On, but no bot check: never.
        dir = tempDir("yt"); r = await extractor(yt, tool: try fakeYtDlp(dir, err: bot, cookiesTracks: probe)).fetch(id); XCTAssertEqual(r.outcome, .botCheck); XCTAssertFalse(try String(contentsOf: dir.appendingPathComponent("args.log"), encoding: .utf8).contains("--cookies"))
        yt.player = { _, _ in YTResponse(status: 429) }; dir = tempDir("yt"); r = await extractor(yt, tool: try fakeYtDlp(dir, err: "ERROR: HTTP Error 429", cookiesTracks: probe), auth: signed).fetch(id); XCTAssertEqual(r.outcome, .rateLimited); XCTAssertFalse(try String(contentsOf: dir.appendingPathComponent("args.log"), encoding: .utf8).contains("--cookies"))
    }

    // MARK: Tracks
    func testTrackPriorityAndNoTranslations() {
        func t(_ l: String, _ auto: Bool = false, _ x: String = "") -> CaptionTrack { CaptionTrack(language: l, auto: auto, url: "https://www.youtube.com/api/timedtext?lang=\(l)\(x)") }
        func order(_ l: [CaptionTrack], _ w: [String] = ["en"]) -> [String] { TrackPicker.order(l, languages: w).map(\.label) }
        XCTAssertEqual(order([t("en", true), t("en-US"), t("de"), t("en-GB"), t("en")]), ["en manual", "en-GB manual", "en-US manual", "en automatic"])
        XCTAssertEqual(order([t("en", true), t("en-GB")]), ["en-GB manual", "en automatic"])
        XCTAssertEqual(order([t("en", true, "&tlang=en"), t("en", false, "&tlang=en")]), [])
        XCTAssertEqual(order([t("es", true), t("fr")], ["en"]), ["fr manual", "es automatic"], "the video's own language, not a translation")
        XCTAssertEqual(order([t("en"), t("es", true)], ["es", "en"]), ["es automatic", "en manual"])
    }
    func testFormatIsReplacedNotRepeated() {
        for u in ["https://www.youtube.com/api/timedtext?v=a&fmt=srv3&lang=en", "https://www.youtube.com/api/timedtext?fmt=vtt&v=a&fmt=srv1&lang=en", "https://www.youtube.com/api/timedtext?v=a&lang=en"] { XCTAssertEqual(CaptionURL.with(format: "json3", u), "https://www.youtube.com/api/timedtext?v=a&lang=en&fmt=json3") }
        XCTAssertNil(CaptionURL.allowed("https://example.com/api/timedtext?v=a")); XCTAssertNil(CaptionURL.allowed("http://www.youtube.com/api/timedtext")); XCTAssertNil(CaptionURL.allowed("https://youtube.com.evil.example/x"))
    }
    func testA429OnOneTrackTriesTheOtherOriginal() async {
        let yt = FakeYouTube([id: V("Talk", "2026-12-20", tracks: [("en-GB", false), ("en", true)])]); yt.caption = { $0.contains("lang=en-GB") ? YTResponse(status: 429) : nil }
        let r = await extractor(yt).fetch(id); XCTAssertEqual(r.outcome, .saved); XCTAssertEqual(r.client, "ANDROID"); XCTAssertEqual(r.track, "en automatic"); XCTAssertEqual(r.attempts.map(\.outcome), [.rateLimited, .saved]); XCTAssertEqual(r.video?.source, "innertube-auto")
        XCTAssertTrue(yt.log.filter { $0.hasPrefix("caption") }.allSatisfy { !$0.contains("tlang") && $0.components(separatedBy: "fmt=").count == 2 })
    }

    // MARK: Limits
    func testPaceAndHourlyLimit() async throws {
        let c = TestClock(), start = c.now, yt = FakeYouTube([:]); var p = YTTPace.test(c); XCTAssertEqual(YTTPace().gap, 2); XCTAssertEqual(YTTPace().jitter, 1); XCTAssertEqual(YTTPace().perHour, 300)
        p.gap = 2; p.jitter = 1; p.perHour = 5; let g = YTTGate(transport: yt, pace: p)
        for _ in 0..<5 { _ = try await g.send(YTRequest(url: "https://www.youtube.com/@x")) }
        let spent = c.now.timeIntervalSince(start); XCTAssertGreaterThanOrEqual(spent, 8); XCTAssertLessThanOrEqual(spent, 12)
        do { _ = try await g.send(YTRequest(url: "https://www.youtube.com/@x")); XCTFail("sixth request in the hour") } catch let e as YTTHourlyLimit { XCTAssertEqual(e.until.timeIntervalSince(start), 3600, accuracy: 0.01) }
        XCTAssertEqual(yt.count("page"), 5); c.add(3600); _ = try await g.send(YTRequest(url: "https://www.youtube.com/@x")); XCTAssertEqual(yt.count("page"), 6)
    }
    func testClientsRotateBeforeOneRests() async {
        let c = TestClock(), yt = FakeYouTube([id: V("Talk", "2026-12-20")]), g = YTTGate(transport: yt, pace: .test(c)); yt.player = { n, _ in n == "ANDROID" ? FakeYouTube.bot : nil }
        for _ in 0..<2 { let r = await extractor(yt, gate: g).fetch(id); XCTAssertEqual(r.client, "IOS") }
        var rests = await g.isResting("ANDROID"); XCTAssertFalse(rests, "two refusals only move on"); _ = await extractor(yt, gate: g).fetch(id); rests = await g.isResting("ANDROID"); XCTAssertTrue(rests)
        let n = yt.count("player ANDROID \(id)"); _ = await extractor(yt, gate: g).fetch(id); XCTAssertEqual(yt.count("player ANDROID \(id)"), n, "a resting client is not asked")
        c.add(901); rests = await g.isResting("ANDROID"); XCTAssertFalse(rests); XCTAssertEqual((1...9).map { YTTPace().rest($0) / 60 }, [15, 30, 60, 120, 240, 480, 960, 1440, 1440])
    }

    // MARK: Queue
    func testRetriesFiveTimesFromFifteenMinutesToADay() {
        XCTAssertEqual((1...5).map { YTTRetry.delay($0) / 60 }, [15, 60, 240, 960, 1440])
        var j = YTTJob(id: id, title: "T", source: "one-off", added: Date(), languages: ["en"]); let t = Date()
        for i in 1...5 { YTTRetry.settle(&j, YTTVideoResult(.botCheck), now: t); XCTAssertEqual(j.next?.timeIntervalSince(t), YTTRetry.delay(i)); XCTAssertEqual(j.state, .waiting) }
        YTTRetry.settle(&j, YTTVideoResult(.botCheck), now: t); XCTAssertEqual(j.state, .done); XCTAssertTrue(j.gaveUp); XCTAssertNil(j.next); j.wake(); XCTAssertEqual(j.state, .waiting); XCTAssertEqual(j.tries, 0)
        YTTRetry.settle(&j, YTTVideoResult(.live), now: t); XCTAssertEqual(j.next, t.addingTimeInterval(3600)); XCTAssertEqual(j.tries, 0, "waiting for a stream uses no retry")
        j.publishedAt = t.addingTimeInterval(-3600); YTTRetry.settle(&j, YTTVideoResult(.noCaptions), now: t); XCTAssertEqual(j.next, t.addingTimeInterval(3600), "a new upload can still get captions")
        j.publishedAt = t.addingTimeInterval(-20 * 3600); YTTRetry.settle(&j, YTTVideoResult(.noCaptions), now: t); XCTAssertEqual(j.next, t.addingTimeInterval(6 * 3600))
        j.publishedAt = t.addingTimeInterval(-5 * 86400); YTTRetry.settle(&j, YTTVideoResult(.noCaptions), now: t); XCTAssertEqual(j.state, .done); XCTAssertFalse(j.gaveUp)
    }
    func testQueueSurvivesARestartAndResetAndRetryWork() async throws {
        let c = TestClock(), yt = FakeYouTube([id: V("Talk", "2026-12-20")]), (y, s) = try service(yt, c); yt.player = { _, _ in FakeYouTube.bot }
        for _ in 0..<3 { _ = await y.retry(tool: nil); _ = await y.grab(id, .init(), tool: nil) }
        var st = await y.status(); XCTAssertEqual(st.resting.map(\.name), ["ANDROID", "ANDROID_VR", "IOS", "WEB"]); XCTAssertNotNil(st.blockedUntil); XCTAssertGreaterThan(st.lastHour, 0)
        let (z, _) = try service(yt, c, store: s), again = await z.status(); XCTAssertEqual(again.jobs.map(\.id), [id]); XCTAssertEqual(again.jobs.first?.outcome, .botCheck); XCTAssertEqual(again.resting.count, 4); XCTAssertEqual(again.lastHour, st.lastHour)
        yt.player = nil; var r = await z.retry(tool: nil); XCTAssertTrue(r.saved.isEmpty, "still resting: \(r.message)")
        r = await z.resetCooldowns(); XCTAssertTrue(r.message.contains("reset"), r.message); st = await z.status(); XCTAssertTrue(st.resting.isEmpty); XCTAssertNil(st.blockedUntil)
        r = await z.retry(id, tool: nil); XCTAssertEqual(r.saved.count, 1, r.message); let set = await z.settings(); XCTAssertNotNil(set.lastRun)
    }
    /// Build 23 kept no ids for its "without captions" videos, so the source is listed again and they are fetched.
    func testOldWithoutCaptionsVideosAreFetchedAgainOnce() async throws {
        let yt = FakeYouTube([id: V("Talk", "2026-12-20"), "aaaaaaaaaa2": V("Other", "2026-12-21")]), c = TestClock(), (y, s) = try service(yt, c); let src = try await y.follow("@old"); var x = src; x.lastRun = c.now; x.lastNote = "0 new, 2 without captions"; try s.desk.put(x)
        let quiet = try await y.follow("@quiet"); var z = quiet; z.lastRun = c.now; z.lastNote = "0 new"; try s.desk.put(z)
        let tool = try fakeYtDlp(tempDir("yt"), list: yt.order), notes = await y.runDue(now: c.now, tool: tool); XCTAssertEqual(notes.count, 1); XCTAssertTrue(notes[0].contains("2 new"), "\(notes)")
        let twice = await y.runDue(now: c.now, tool: tool); XCTAssertTrue(twice.isEmpty)
    }
    func testBackfillFromADayAndGapsUseTheList() async throws {
        let yt = FakeYouTube(["aaaaaaaaaa1": V("Old", "2026-12-18"), "aaaaaaaaaa2": V("First", "2026-12-20"), "aaaaaaaaaa3": V("Last", "2026-12-23")]), (y, s) = try service(yt); let src = try await y.follow("@fill"), dir = tempDir("yt"), log = dir.appendingPathComponent("args.log")
        // The list has one more that the feed lacks. It gives no date, so the date is looked up.
        yt.videos["aaaaaaaaaa4"] = V("Unlisted in feed", "2026-12-21"); let tool = try fakeYtDlp(dir, list: yt.order)
        let r = await y.sync(src.id, since: "2026-12-20", tool: tool); XCTAssertEqual(r.saved.count, 3, r.message); XCTAssertTrue(r.message.hasPrefix("3 found since 2026-12-20"), r.message)
        XCTAssertEqual(Set(YTTNotes.have(s.vault)), ["aaaaaaaaaa2", "aaaaaaaaaa3", "aaaaaaaaaa4"]); XCTAssertEqual(FrontMatter(try s.vault.text(r.saved.first { $0.contains("First") }!)).string("published"), "2026-12-20")
        let calls = try String(contentsOf: log, encoding: .utf8); XCTAssertTrue(calls.contains("/shorts") && calls.contains("/streams") && calls.contains("/videos"))
        // A normal run after that asks only the feed.
        yt.videos["aaaaaaaaaa5"] = V("Newer", "2026-12-24"); let n = await y.sync(src.id, tool: tool); XCTAssertTrue(n.saved.contains { $0.contains("Newer") }, n.message); XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), calls)
        let bad = await y.sync(src.id, since: "yesterday", tool: tool); XCTAssertFalse(bad.ok)
        // An hourly limit and a feed that is down are refusals or failures, never "nothing new".
        yt.feedStatus = 404; let none = await y.sync(src.id, tool: nil); XCTAssertFalse(none.ok); XCTAssertTrue(none.message.hasPrefix("Failed"), none.message); let set = await y.settings(); XCTAssertTrue(set.lastNote.contains("Failed"))
    }
    func testChannelTestSavesNothing() async throws {
        let yt = FakeYouTube([id: V("Talk", "2026-12-20")]), (y, s) = try service(yt), src = try await y.follow("@try"), before = treeHash(s.vault.root); var r = await y.test(src.id, tool: nil)
        XCTAssertTrue(r.ok); XCTAssertTrue(r.message.contains("InnerTube, ANDROID, en manual"), r.message); XCTAssertEqual(treeHash(s.vault.root), before); let st = await y.status(); XCTAssertTrue(st.jobs.isEmpty)
        yt.player = { _, _ in FakeYouTube.bot }; r = await y.test(src.id, tool: nil); XCTAssertFalse(r.ok); XCTAssertTrue(r.message.contains("bot check"), r.message); XCTAssertGreaterThanOrEqual(r.steps.count, 4)
    }
    func testOfflineStopsEarlyAndPausedSourcesWait() async throws {
        var v: [String: V] = [:]; for i in 1...6 { v["aaaaaaaaaa\(i)"] = V("T\(i)", "2026-12-2\(i % 5)") }
        let yt = FakeYouTube(v), c = TestClock(), (y, _) = try service(yt, c), src = try await y.follow("@six"); yt.player = { _, _ in YTResponse(status: 503) }
        _ = await y.sync(src.id, tool: nil); var st = await y.status(); XCTAssertEqual(st.jobs.filter { $0.outcome == .networkError }.count, 3); XCTAssertEqual(st.jobs.filter { $0.outcome == nil }.count, 3)
        yt.player = nil; c.add(7200); try await y.setPaused(src.id, true); let quiet = await y.runDue(tool: nil); XCTAssertTrue(quiet.isEmpty); try await y.setPaused(src.id, false); _ = await y.runDue(tool: nil); st = await y.status(); XCTAssertEqual(st.jobs.filter { $0.state == .saved }.count, 6)
    }
}
