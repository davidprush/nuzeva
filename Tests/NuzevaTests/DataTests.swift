import XCTest
import CoreGraphics
import NuzevaFeeds
import NuzevaHazards
import NuzevaMarkets
import NuzevaWorld
import NuzevaGraph
import NuzevaLibrary
import NuzevaMLX

final class DataTests: XCTestCase {
    let feed = FeedSource(id: "f", name: "Feed", url: "https://f.test/rss")
    func testFeeds() throws {
        let rss = "<rss><channel><title>Chan</title><item><title>Kenya&#8217;s &amp;amp; rains &lt;b&gt;ease&lt;/b&gt;</title><link>https://a.test/1</link><description><![CDATA[<p>Text &amp; more</p>]]></description><pubDate>Tue, 22 Dec 2026 12:00:00 GMT</pubDate></item><item><title>No link</title></item></channel></rss>"
        let s = try FeedParser.parse(Data(rss.utf8), feed: feed); XCTAssertEqual(s.count, 1); XCTAssertEqual(s[0].title, "Kenya\u{2019}s & rains ease"); XCTAssertEqual(s[0].summary, "Text & more"); XCTAssertEqual(s[0].published, Clock.date("2026-12-22T12:00:00Z"))
        let atom = "<feed xmlns=\"http://www.w3.org/2005/Atom\"><entry><title>One</title><link rel=\"alternate\" href=\"https://a.test/2\"/><updated>2026-12-22T01:02:03Z</updated></entry></feed>"; XCTAssertEqual(try FeedParser.parse(Data(atom.utf8), feed: feed).first?.url, "https://a.test/2")
        XCTAssertThrowsError(try FeedParser.parse(Data("<html>".utf8), feed: feed))
    }
    func testRanking() {
        let now = Date(), t = [Topic(name: "Climate", weight: 8)]; func s(_ n: String, _ u: String, _ src: String = "A") -> Story { Story(title: n, url: u, source: src, published: now.addingTimeInterval(-3600)) }
        var p = DeskPrefs(); p.blockWords = ["celebrity"]; p.boostWords = ["glacier"]; p.blockedHosts = ["bad.test"]
        let r = Ranker.rank([s("Football results", "https://a.test/1"), s("Climate glacier report", "https://a.test/2"), s("Celebrity climate", "https://a.test/3"), s("Climate", "https://x.bad.test/4"), s("Glacier climate report released", "https://b.test/5", "B"), s("Football results", "https://a.test/1?utm_source=x", "C")], topics: t, prefs: p, votes: [], hours: 24, now: now)
        XCTAssertEqual(r.map(\.story.url), ["https://a.test/2", "https://a.test/1"]); XCTAssertEqual(r[0].alsoFrom, ["B"]); XCTAssertTrue(r[0].hits.contains("Climate"))
        let v = Ranker.rank([s("Football results tonight", "https://a.test/1"), s("Chess results tonight", "https://a.test/9")], topics: [], prefs: DeskPrefs(), votes: [StoryVote(url: "z", title: "Football match", summary: "", vote: 1)], hours: nil, now: now); XCTAssertEqual(v.first?.story.url, "https://a.test/1"); XCTAssertGreaterThan(v[0].taste, 0)
    }
    func testGazetteer() { let g = Gazetteer.shared; XCTAssertGreaterThan(g.list.count, 150); XCTAssertEqual(g.country(in: "Talks in Paris resume as French leaders meet"), "FR"); XCTAssertEqual(g.country(in: "Kenyan farmers wait"), "KE"); XCTAssertNil(g.country(in: "a new phone was announced")) }
    func testHazards() throws {
        let usgs = HazardSource.all[0], emsc = HazardSource.all[1], t = 1_797_953_503_000.0
        let a = try HazardParser.parse(Data("{\"features\":[{\"id\":\"q1\",\"properties\":{\"mag\":6.7,\"place\":\"Chile\",\"time\":\(t),\"url\":\"https://u.test\"},\"geometry\":{\"coordinates\":[-70,-30,20]}}]}".utf8), source: usgs)
        let b = try HazardParser.parse(Data("{\"features\":[{\"properties\":{\"mag\":6.6,\"flynn_region\":\"CHILE\",\"time\":\"\(Clock.iso(Date(timeIntervalSince1970: t / 1000 + 10)))\",\"lat\":-30.2,\"lon\":-70.1,\"unid\":\"u\"}}]}".utf8), source: emsc)
        XCTAssertEqual(a.first?.severity, .severe); XCTAssertEqual(b.count, 1); let m = HazardParser.merge([a, b]); XCTAssertEqual(m.count, 1); XCTAssertEqual(m[0].alsoFrom, ["emsc"])
        XCTAssertTrue(HazardFetcher.inRegion(m[0], "-30,-70,100")); XCTAssertFalse(HazardFetcher.inRegion(m[0], "japan")); XCTAssertEqual(HazardParser.km((0, 0), (0, 180)), 20015, accuracy: 40)
        XCTAssertEqual(try HazardParser.parse(Data(), source: HazardSource.all.first { $0.id == "gdacs-tc" }!).count, 0)
    }
    func testMarkets() throws {
        let d = 86400.0, now = Date().timeIntervalSince1970, j = "{\"chart\":{\"result\":[{\"meta\":{\"currency\":\"USD\",\"regularMarketPrice\":110,\"regularMarketTime\":\(now),\"chartPreviousClose\":50},\"timestamp\":[\(now - 2 * d),\(now - d),\(now)],\"indicators\":{\"quote\":[{\"close\":[90,100,null]}]}}]}}"
        let q = try MarketFetcher.parseYahoo(Data(j.utf8), symbol: "X", range: .fiveDays); XCTAssertEqual(q.change, 10, accuracy: 0.001); XCTAssertEqual(q.percent, 10, accuracy: 0.001); XCTAssertEqual(q.points.count, 3)
        XCTAssertEqual(Alerts.crossed([PriceAlert(id: "1", symbol: "X", above: true, price: 105), PriceAlert(id: "2", symbol: "X", above: false, price: 105)], quotes: [q]).map(\.id), ["1"])
        let p = Portfolio.sum([Holding(symbol: "X", quantity: 2), Holding(symbol: "Q", quantity: 1)], cash: 80, quotes: [q]); XCTAssertEqual(p.value, 300, accuracy: 0.01); XCTAssertEqual(p.unpriced, ["Q"]); XCTAssertEqual(p.shares.first?.part ?? 0, 220 / 300, accuracy: 0.001)
        XCTAssertFalse(MarketFetcher.valid("a b")); XCTAssertTrue(MarketFetcher.valid("^GSPC"))
    }
    func testGlobeMath() {
        let s = CGSize(width: 800, height: 600); var c = GlobeCamera(lat: 20, lon: 170, zoom: 1.4)
        for p in [LatLon(20, 170), LatLon(-10, -170), LatLon(60, 150)] { let q = c.project(p, in: s)!, b = c.place(at: q, in: s)!; XCTAssertEqual(b.lat, p.lat, accuracy: 0.01); XCTAssertEqual(b.lon, p.lon, accuracy: 0.01) }
        XCTAssertNil(c.project(LatLon(-20, -10), in: s)); c.drag(dx: 5000, dy: 9000, in: s); XCTAssertLessThanOrEqual(c.lat, 89)
        for pr in Projection.allCases { let m = MapCamera(projection: pr), p = LatLon(48.8, 2.3), b = m.place(at: m.project(p, in: s), in: s)!; XCTAssertEqual(b.lat, p.lat, accuracy: 0.02); XCTAssertEqual(b.lon, p.lon, accuracy: 0.02) }
        XCTAssertEqual(WorldShapes.shared.country(at: LatLon(47, 2.5))?.name, "France"); XCTAssertEqual(WorldShapes.shared.country(at: LatLon(-1, 37.5))?.name, "Kenya"); XCTAssertNil(WorldShapes.shared.country(at: LatLon(0, -30)))
        XCTAssertLessThan(Sun.overhead(Clock.date("2026-12-22T12:00:00Z")!).lat, -23); XCTAssertEqual(Sun.overhead(Clock.date("2026-12-22T12:00:00Z")!).lon, 0, accuracy: 3)
    }
    func testGlobeRendersOnMetal() throws {
        let r = try XCTUnwrap(GlobeRenderer()); r.camera = GlobeCamera(lat: 0, lon: 20); r.look.night = false; let px = try XCTUnwrap(r.image(width: 400, height: 400)), mid = (200 * 400 + 200) * 4, corner = 4 * 401
        XCTAssertGreaterThan(Int(px[mid]) + Int(px[mid + 1]) + Int(px[mid + 2]), 60, "Africa is lit"); XCTAssertLessThan(Int(px[corner]) + Int(px[corner + 1]) + Int(px[corner + 2]), 120)
    }
    func graph(_ n: Int) -> GraphData { GraphData(nodes: (0..<n).map { GraphNode(id: "\($0)", label: "\($0)", group: "g\($0 % 5)") }, edges: (1..<n).map { GraphEdge($0, $0 % 7 == 0 ? 0 : max(0, $0 - 1 - $0 % 3)) }) }
    func testGraphLayout() throws {
        let g = GraphData(nodes: (0..<8).map { GraphNode(id: "\($0)", label: "", group: "a") }, edges: [(0, 1), (1, 2), (0, 2), (0, 3), (4, 5), (5, 6), (4, 6), (4, 7)].map { GraphEdge($0.0, $0.1) }), l = try XCTUnwrap(GraphLayout(g)); l.step(400)
        func d(_ a: Int, _ b: Int) -> Float { let v = l.position(a) - l.position(b); return (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot() }
        XCTAssertLessThan(d(0, 1), d(0, 5)); XCTAssertGreaterThan(d(0, 1), 0.1); XCTAssertEqual(g.clusters().count, 2); XCTAssertTrue(l.settled || l.alpha < 0.1)
        let f = try XCTUnwrap(GraphLayout(g)); f.flat = true; f.step(300); for i in 0..<8 { XCTAssertEqual(f.position(i).z, 0, accuracy: 0.05) }
    }
    func testGraphTenThousand() throws { let l = try XCTUnwrap(GraphLayout(graph(10_000))), t = Date(); l.step(20); let ms = Date().timeIntervalSince(t) / 20 * 1000; print("GRAPH 10000 notes: \(ms) ms a step"); XCTAssertLessThan(ms, 60); XCTAssertFalse(l.position(5).x.isNaN) }
    func testTranscriptsAndCaptions() throws {
        let v = Vault(root: sampleVault(), support: tempDir(), device: "M"), p = "30 Resources/YouTube/Demo Channel/Demo talk.md", x = BrainIndex(vault: v, files: try v.scan()), t = Transcript(note: x.notes[p]!, text: try v.text(p))
        XCTAssertEqual(t.lines.map(\.seconds), [3, 68]); XCTAssertEqual(t.lines[1].text, "The shelf cracked in spring."); XCTAssertEqual(t.channel, "Demo Channel")
        let c = Captions.parse("WEBVTT\n\n00:00:01.000 --> 00:00:03.000\n<c>Hello</c> there\n\n00:00:03.000 --> 00:00:05.000\nHello there\n\n00:00:03.500 --> 00:00:05.000\nsecond line.\n\n00:01:00.000 --> 00:01:02.000\nLater\n"); XCTAssertEqual(c.map(\.text), ["Hello there second line.", "Later"]); XCTAssertEqual(c[1].seconds, 60)
        let made = TranscriptNotes.note(id: "abc", title: "New: talk", channel: "Chan", published: "2026-12-01", duration: 62, origin: "file", lines: c), saved = try TranscriptNotes.save(made, id: "abc", title: "New: talk", channel: "Chan", vault: v, have: []); let y = BrainIndex(vault: v, files: try v.scan()); XCTAssertTrue(y.notes[saved!]!.isTranscript); XCTAssertEqual(Transcript(note: y.notes[saved!]!, text: try v.text(saved!)).lines.count, 2); XCTAssertNil(try TranscriptNotes.save(made, id: "abc", title: "x", channel: "Chan", vault: v, have: ["abc"]))
    }
    func testWikiAdoptedFileIsNeverWritten() throws {
        let f = tempDir().appendingPathComponent("wiki.sqlite"); do { let db = try SQLite(f); for q in ["CREATE TABLE meta(key TEXT, value TEXT)", "INSERT INTO meta VALUES('articles','1')", "CREATE TABLE articles(rowid INTEGER PRIMARY KEY, wid INTEGER, title TEXT, url TEXT, abstract TEXT, text TEXT)", "CREATE VIRTUAL TABLE wiki_fts USING fts5(title, abstract, text)", "INSERT INTO articles VALUES(1, 9, 'Glacier', 'https://w.test/G', 'Ice that moves', 'A glacier is ice.')", "INSERT INTO wiki_fts(rowid,title,abstract,text) VALUES(1,'Glacier','Ice that moves','A glacier is ice.')", "PRAGMA wal_checkpoint(TRUNCATE)", "PRAGMA journal_mode=DELETE"] { _ = try db.run(q) } }
        let h = try Hash.file(f), w = WikiLibrary(adopted: f, own: tempDir().appendingPathComponent("own.sqlite")); XCTAssertEqual(w.search("glacier").first?.title, "Glacier"); XCTAssertEqual(w.article("Glacier")?.text, "A glacier is ice."); XCTAssertEqual(w.count(), 1); XCTAssertEqual(try Hash.file(f), h); XCTAssertEqual(try fm.contentsOfDirectory(atPath: f.deletingLastPathComponent().path), ["wiki.sqlite"])
    }
    func testFakeYtDlp() async throws {
        let t = tempDir().appendingPathComponent("yt"); put("#!/bin/sh\nprintf '{\"id\":\"v9\",\"title\":\"T\",\"channel\":\"C\",\"upload_date\":\"20261201\",\"duration\":60,\"subtitles\":{}}' > v9.info.json\nprintf 'WEBVTT\\n\\n00:00:01.000 --> 00:00:02.000\\nHello\\n' > v9.en.vtt\n", t); try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: t.path)
        let v = try await YtDlp.fetch("https://www.youtube.com/@x", tool: t, skip: []); XCTAssertEqual(v.first?.published, "2026-12-01"); XCTAssertEqual(v.first?.lines.first?.text, "Hello")
    }
    /// Runs only when the worker is built beside the tests and a small model is already on this Mac.
    func testRealModelAnswersAndCrashIsContained() async throws {
        guard let exe = ModelWorker.find(), let m = ModelCatalog.installed().first(where: { $0.id.contains("0.5B") }), let s = ModelCatalog.installed().first(where: \.forSearch) else { throw XCTSkip("no worker or model") }
        let w = ModelWorker(executable: exe), a = try await w.generate(m, system: "Answer in one short sentence.", prompt: "What color is a clear daytime sky?", maxTokens: 40); print("MODEL \(m.id): \(a.text) [\(a.tokens) tokens, \(a.seconds) s]"); XCTAssertGreaterThan(a.tokens, 1)
        let v = try await w.embed(s, ["ice sheets are melting", "glaciers lose mass", "stock prices rose"]); func dot(_ x: [Float], _ y: [Float]) -> Float { zip(x, y).map(*).reduce(0, +) }; XCTAssertGreaterThan(dot(v[0], v[1]), dot(v[0], v[2]))
        await w.stop(); try await Task.sleep(nanoseconds: 500_000_000); let again = try await w.embed(s, ["back"]); XCTAssertEqual(again.count, 1, "a new worker starts"); await w.stop()
        let bad = LocalModel(id: "x/mlx-bad", path: "/nonexistent", bytes: 0, forSearch: false); do { _ = try await w.generate(bad, system: "", prompt: "x"); XCTFail() } catch {}; await w.stop()
    }
}
