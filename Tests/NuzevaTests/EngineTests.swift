import XCTest
import NuzevaMLX
import NuzevaAdopt
import NuzevaLink
import NuzevaLibrary
import NuzevaWorld
@preconcurrency import NuzevaUI

/// Answers feeds with one story and fails everything else, so no test needs the network.
struct StubHTTP: HTTPFetching {
    func get(_ url: String, headers: [String: String]) async throws -> Data {
        guard url.contains("rss") || url.contains("feed") else { throw NuzevaError("offline") }
        return Data("<rss><channel><item><title>Glacier in Kenya melts</title><link>https://x.test/\(Hash.sha256(Data(url.utf8)).prefix(6))</link><description>Words about ice.</description><pubDate>\(Clock.format(Date(), "EEE, dd MMM yyyy HH:mm:ss Z"))</pubDate></item></channel></rss>".utf8)
    }
}
@MainActor final class EngineTests: XCTestCase {
    var live: [Engine] = []
    override func tearDown() async throws { live.forEach { $0.stop() }; live = [] }
    func engine(_ n: String, starter: Bool = true, vault: URL? = nil) async throws -> Engine {
        let h = tempDir(n), p = AppPaths(home: h.appendingPathComponent("home")), e = Engine(paths: p, headless: true, name: n, http: StubHTTP()); live.append(e)
        try await e.use(try DataStore.create(paths: p, dataFolder: h.appendingPathComponent("Nuzeva"), adoptVault: vault, device: n, starter: starter), port: 0, browse: false, loops: false); await ready(e); return e
    }
    func ready(_ e: Engine) async { try? await Task.sleep(nanoseconds: 100_000_000); await until("index") { !e.indexing } }
    func until(_ w: String, _ s: Double = 20, _ f: @escaping @MainActor () -> Bool) async { let end = Date().addingTimeInterval(s); while Date() < end { if f() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }; XCTFail("timed out: \(w)") }

    func testNotesFromCaptureToRename() async throws {
        let e = try await engine("A"), p = try e.capture("Buy stakes\nfor the tomatoes"); XCTAssertTrue(p.hasPrefix("00 Inbox/"))
        let q = try e.newNote("Plan", body: "See [[Buy stakes]].\n\n- [ ] First step\n", folder: "10 Projects"); await until("notes") { e.note(q) != nil && e.index.incoming[p]?.contains(q) == true }
        try e.move(p, to: "20 Areas/Garden stakes.md"); XCTAssertTrue(e.text(q).contains("[[Garden stakes]]"), e.text(q)); await until("moved") { e.note("20 Areas/Garden stakes.md") != nil && !e.indexing }
        let t = try XCTUnwrap(e.note(q)?.tasks.first); e.toggle(t); XCTAssertTrue(e.text(q).contains("- [x] First step"))
        let d = try e.daily(); XCTAssertEqual(d, try e.daily()); XCTAssertTrue(e.text(d).contains(Clock.day()))
        try e.trash(q); await until("trash") { e.note(q) == nil && !e.indexing }
    }
    func testStaleSaveKeepsBoth() async throws {
        let e = try await engine("A"), p = try e.newNote("Two hands", body: "one\n"), sha = Hash.sha256(Data(e.text(p).utf8)); _ = try e.save("theirs\n", to: p, expected: sha)
        let c = try e.save("mine\n", to: p, expected: sha); XCTAssertNotEqual(c, p); XCTAssertEqual(e.text(p), "theirs\n"); XCTAssertEqual(e.text(c), "mine\n")
    }
    func testSecretNotesStayHidden() async throws {
        let e = try await engine("A", vault: sampleVault()); await until("vault") { e.index.notes.count >= 5 && !e.indexing }
        XCTAssertNil(e.note("20 Areas/Secret plan.md")); XCTAssertFalse(e.visibleNotes.contains { $0.title == "Secret plan" }); var hits = await e.find("xylophone"); XCTAssertTrue(hits.isEmpty)
        let chat = try await e.ask("xylophone", in: nil, scope: AskScope()); XCTAssertFalse(chat.turns.contains { $0.sources.contains { $0.text.contains("xylophone") } })
        XCTAssertThrowsError(try e.setPasscode("12")); try e.setPasscode("open sesame"); e.unlocked = false; XCTAssertFalse(e.unlock("nope")); XCTAssertTrue(e.unlock("open sesame")); XCTAssertNotNil(e.note("20 Areas/Secret plan.md")); hits = await e.find("xylophone"); XCTAssertFalse(hits.isEmpty)
    }
    func testNewsRulesAndHistory() async throws {
        let e = try await engine("A"); await e.refreshNews(); XCTAssertGreaterThan(e.ranked.count, 0); XCTAssertFalse(e.world.feedsOK.isEmpty)
        let r = Automation(name: "Ice", action: .breakingNews, words: "glacier"); e.put(r); await e.run(r); let n = e.notices.count; XCTAssertGreaterThan(n, 0)
        await e.run(try XCTUnwrap(e.automations.first { $0.id == r.id })); XCTAssertEqual(e.notices.count, n, "the same story must not alert twice")
        try await e.writeBrief(model: false); XCTAssertEqual(e.brief?.origin, "app"); try e.saveHistory(note: ""); XCTAssertEqual(e.history.count, 1)
        let s = try XCTUnwrap(e.ranked.first?.story), p = try e.saveStory(s); XCTAssertTrue(e.text(p).contains(s.url)); XCTAssertEqual(e.saved.count, 1)
    }
    func testAnswersWithoutAndWithAModel() async throws {
        let e = try await engine("A", vault: sampleVault()); await until("vault") { e.index.notes.count >= 5 && !e.indexing }
        // Without a model: the answer comes from search, never from MLX. The chosen model is set aside for this question.
        let chosen = e.local.answerModel; e.local.answerModel = "none"
        let c = try await e.ask("What does Thwaites say?", in: nil, scope: AskScope()), a = try XCTUnwrap(c.turns.last); XCTAssertEqual(a.role, "assistant"); XCTAssertFalse(a.sources.isEmpty)
        XCTAssertFalse(a.origin.lowercased().contains("mlx"), a.origin)
        e.local.answerModel = chosen
        // With a model: runs whenever the worker and a model are on this Mac, with or without NUZEVA_WORKER.
        guard ModelWorker.find() != nil, e.answerModel != nil else { throw XCTSkip("no worker or model on this Mac") }
        let c2 = try await e.ask("What does Thwaites say?", in: nil, scope: AskScope()), m = try XCTUnwrap(c2.turns.last); XCTAssertTrue(m.origin.lowercased().contains("mlx"), m.origin)
        XCTAssertFalse(m.text.isEmpty); print("ASK [\(m.origin)] \(m.text.prefix(160))")
        let n = try await e.buildMeaning(); XCTAssertGreaterThan(n, 0); let h = await e.find("ocean getting higher"); XCTAssertFalse(h.isEmpty); print("MEANING \(n) indexed, first \(h.first?.path ?? "-")")
    }
    func testClientFollowsAndWorksAlone() async throws {
        let p = try await engine("P"), c = try await engine("C", starter: false); await p.refreshNews(); p.showCode()
        try await c.join(nil, address: "127.0.0.1", port: try XCTUnwrap(p.link).port, code: try XCTUnwrap(p.pairCode).digits); XCTAssertFalse(c.isPrimary)
        await until("notes arrive") { !c.indexing && c.index.notes.count == p.index.notes.count }; XCTAssertEqual(c.world.stories.map(\.url).sorted(), p.world.stories.map(\.url).sorted()); XCTAssertEqual(c.feeds.count, p.feeds.count)
        c.put(TaskItem(id: "t1", title: "From the client")); await c.link?.syncNow(); await until("task reaches the Primary") { p.tasks.contains { $0.id == "t1" } }
        p.stop(); await c.link?.syncNow(); let q = try c.newNote("Written alone", body: "offline\n"); await until("offline note") { c.note(q) != nil }; XCTAssertTrue(c.canWrite)
        let port = try XCTUnwrap(c.fleet?.primary?.port); try await p.open(port: port, browse: false, loops: false); for _ in 0..<40 { await c.link?.syncNow(); if p.store?.vault.exists(q) == true { break }; try await Task.sleep(nanoseconds: 200_000_000) }; XCTAssertEqual(p.text(q), c.text(q))
    }
    func testOnlyOneNodePerUser() throws {
        let p = AppPaths(home: tempDir("lock")), a = NodeLock(p), b = NodeLock(p); XCTAssertNil(NodeLock.owner(p)); XCTAssertTrue(a.take("headless")); XCTAssertFalse(b.take("app")); a.note("headless", port: 5); XCTAssertEqual(NodeLock.owner(p)?.port, 5); a.free(); XCTAssertTrue(b.take("app")); b.free()
    }
    func testShapesAcrossTheDateLine() throws {
        let w = WorldShapes.shared; XCTAssertGreaterThan(w.countries.count, 150)
        for c in w.countries where c.name != "Antarctica" { for p in c.polygons { for r in p { for (a, b) in zip(r, r.dropFirst()) { XCTAssertLessThan(abs(a.lon - b.lon), 180, c.name) } } } }
        XCTAssertEqual(w.country(at: LatLon(66.5, -175))?.name, "Russia"); XCTAssertEqual(w.country(at: LatLon(66.5, 175))?.name, "Russia"); XCTAssertEqual(w.country(at: LatLon(40, -100))?.id, "840")
    }
}
