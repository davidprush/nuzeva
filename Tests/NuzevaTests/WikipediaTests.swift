import XCTest
import NuzevaLink
import NuzevaLibrary
import NuzevaMLX
@testable import NuzevaBrain
@preconcurrency @testable import NuzevaUI

/// The same tables, index and full-text table as a real library.
func wikiFixture(_ extra: [(String, String, String, String)] = [], meta: Bool = true) throws -> URL {
    let f = tempDir("wiki").appendingPathComponent("wikipedia.sqlite"), db = try SQLite(f)
    for q in ["CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT)", "CREATE TABLE shards(name TEXT PRIMARY KEY, articles INTEGER)",
              "CREATE TABLE articles(rowid INTEGER PRIMARY KEY, wid TEXT NOT NULL UNIQUE, title TEXT NOT NULL, url TEXT, date_created TEXT, abstract TEXT, text TEXT)", "CREATE INDEX articles_title ON articles(title COLLATE NOCASE)",
              "CREATE VIRTUAL TABLE wiki_fts USING fts5(title, abstract, text, content='articles', content_rowid='rowid', tokenize='porter unicode61')"] { _ = try db.run(q) }
    let base: [(String, String, String, String)] = [
        ("Glacier", "https://en.wikipedia.org/wiki/Glacier", "A glacier is a body of dense ice.", "# Glacier\n\nA **glacier** is a body of dense [ice](https://en.wikipedia.org/wiki/Ice) that moves.\n\n## Formation\n\nSnow piles up. See [Mercury (planet)](https://en.wikipedia.org/wiki/Mercury_(planet)) and [Sea ice](Sea_ice).\n\n" + (1...900).map { "Paragraph \($0) about moving ice." }.joined(separator: "\n\n") + "\n\nThe last line of the article."),
        ("Ice", "https://en.wikipedia.org/wiki/Ice", "Ice is frozen water.", "Ice is frozen water."), ("ICE", "https://en.wikipedia.org/wiki/ICE", "ICE is a train.", "ICE is a train in Germany."),
        ("Mercury (planet)", "https://en.wikipedia.org/wiki/Mercury_(planet)", "Mercury is a planet.", "Mercury is the first planet.")]
    let all = base + extra
    for (i, a) in all.enumerated() { _ = try db.run("INSERT INTO articles VALUES(?,?,?,?,?,?,?)", [.int(Int64(i + 1)), .text("w\(i)"), .text(a.0), .text(a.1), .text("2020-01-01"), .text(a.2), .text(a.3)]); _ = try db.run("INSERT INTO wiki_fts(rowid,title,abstract,text) VALUES(?,?,?,?)", [.int(Int64(i + 1)), .text(a.0), .text(a.2), .text(a.3)]) }
    if meta { _ = try db.run("INSERT INTO meta VALUES('articles',?)", [.text("\(all.count)")]) }
    _ = try db.run("PRAGMA wal_checkpoint(TRUNCATE)"); _ = try db.run("PRAGMA journal_mode=DELETE"); return f
}

final class WikipediaTests: XCTestCase {
    func library(_ f: URL?, expected: Bool = false) -> WikiLibrary { WikiLibrary(adopted: f, own: tempDir().appendingPathComponent("own.sqlite"), expected: expected) }

    func testLookupOrder() throws {
        let f = try wikiFixture(), h = try Hash.file(f), w = library(f)
        XCTAssertEqual(w.status(), WikiStatus(adopted: 4, own: 0, available: true)); XCTAssertEqual(w.count(), 4)
        XCTAssertEqual(try w.lookup("Ice", rowid: 2)?.rowid, 2); XCTAssertEqual(try w.lookup("Glacier", rowid: 2)?.title, "Glacier", "a row number from another copy must not open the wrong page")
        XCTAssertEqual(try w.lookup("ICE")?.text, "ICE is a train in Germany."); XCTAssertEqual(try w.lookup("Ice")?.text, "Ice is frozen water."); XCTAssertEqual(try w.lookup("gLACIER")?.title, "Glacier"); XCTAssertEqual(try w.lookup("planet mercury")?.title, "Mercury (planet)")
        XCTAssertNil(try w.lookup("planet mercury", strict: true)); XCTAssertNil(try w.lookup("Zebra crossing"))
        XCTAssertEqual(w.search("glacier").first?.title, "Glacier"); XCTAssertEqual(w.search("ICE").first?.title, "ICE", "the exact name comes first")
        for hit in w.search("ice") { XCTAssertEqual(try w.lookup(hit.title, rowid: hit.rowid)?.title, hit.title) }
        XCTAssertEqual(try Hash.file(f), h, "an adopted library is never written"); XCTAssertEqual(try fm.contentsOfDirectory(atPath: f.deletingLastPathComponent().path), ["wikipedia.sqlite"])
        XCTAssertEqual(library(try wikiFixture(meta: false)).count(), 4, "counted when the file does not say")
    }
    /// A real library has millions of rows and one title index. A lookup that cannot use it reads the whole table.
    func testTitleLookupUsesTheIndex() throws {
        let db = try SQLite(try wikiFixture())
        func plan(_ q: String) throws -> String { try db.run("EXPLAIN QUERY PLAN " + q, [.text("Glacier")]).map { $0.text("detail") }.joined(separator: " ") }
        XCTAssertTrue(try plan("SELECT title FROM articles WHERE title = ?1 LIMIT 1").contains("SCAN articles"), "the old lookup read every row")
        let now = try plan(WikiLibrary.titleQuery); XCTAssertTrue(now.contains("SEARCH articles USING INDEX articles_title"), now); XCTAssertFalse(now.contains("SCAN"), now)
    }
    func testMissingLibraryIsSaid() throws {
        let gone = library(tempDir().appendingPathComponent("no/wikipedia.sqlite"), expected: true); XCTAssertNotNil(gone.problem); XCTAssertFalse(gone.status().available)
        let bad = tempDir().appendingPathComponent("wikipedia.sqlite"); put("not a database, only words that go on for a while", bad); let b = library(bad, expected: true); XCTAssertTrue(b.problem != nil || (try? b.lookup("Ice")) == nil || b.status().problem != nil)
        XCTAssertEqual(library(nil).count(), 0)
    }
    func testWireKeepsOldShapes() throws {
        let a = WikiArticle(title: "Ice", url: "u", abstract: "s", text: "t", rowid: 7), h = try WikiWire.hits([a]), t = try WikiWire.article(a)
        XCTAssertEqual(try Coding.decoder.decode([[String]].self, from: h.body), [["Ice", "u", "s"]]); XCTAssertEqual(try Coding.decoder.decode([String].self, from: t.body), ["Ice", "u", "s", "t"])
        XCTAssertEqual(try WikiWire.hits(h.args, h.body).first?.rowid, 7); XCTAssertEqual(try WikiWire.article(t.args, t.body).fromPrimary, true)
        XCTAssertNil(try WikiWire.hits(.object([:]), h.body).first?.rowid); XCTAssertThrowsError(try WikiWire.article(.null, Data("x".utf8)))
    }
    func testLinksFindAndNotes() throws {
        let a = try XCTUnwrap(library(try wikiFixture()).lookup("Glacier")), n = WikiText.normalise(a.text), b = Markdown.parse(n)
        XCTAssertGreaterThan(b.count, 900, "nothing is cut off"); XCTAssertEqual(b.last.map(WikiText.plain), "The last line of the article.")
        XCTAssertEqual(WikiText.links(in: a.text), ["Ice", "Mercury (planet)", "Sea ice"]); XCTAssertNil(WikiText.title(from: "https://example.com/wiki/Ice"))
        let line = try XCTUnwrap(b.compactMap { x -> String? in if case .paragraph(let s) = x, s.contains("planet") { return s }; return nil }.first), run = RichText.make(line).runs.compactMap(\.link).compactMap { WikiText.title(from: $0) }; XCTAssertEqual(run, ["Mercury (planet)", "Sea ice"], line)
        XCTAssertEqual(WikiText.hits("MOVING ICE", in: b).count, 900); XCTAssertEqual(WikiText.hits("", in: b), []); XCTAssertEqual(String(RichText.marked(RichText.make("Moving ice"), "ICE").characters), "Moving ice")
        let note = WikiText.note(a); XCTAssertTrue(note.contains("CC BY-SA 4.0")); XCTAssertTrue(note.contains("https://en.wikipedia.org/wiki/Glacier")); XCTAssertTrue(note.contains("The last line of the article.")); XCTAssertFalse(note.contains(WikiText.scheme))
        let e = WikiText.excerpt(a, ["Snow piles up."]); XCTAssertTrue(e.contains("> Snow piles up.")); XCTAssertFalse(e.contains("Paragraph 5")); XCTAssertTrue(e.contains("CC BY-SA 4.0")); XCTAssertTrue(WikiText.excerpt(a, []).contains("> A glacier is a body of dense ice."))
    }
    func testBackHistory() {
        func a(_ t: String) -> WikiArticle { WikiArticle(title: t, url: "", abstract: "", text: "") }
        var t = WikiTrail(); XCTAssertFalse(t.back()); t.open(a("One")); t.open(a("Two")); t.open(a("Two")); t.open(a("Three")); XCTAssertTrue(t.back()); XCTAssertEqual(t.current?.title, "Two"); XCTAssertTrue(t.back()); XCTAssertEqual(t.current?.title, "One"); XCTAssertFalse(t.back())
    }
    func testHeaderNeverShowsABareZeroOnAClient() {
        var s = WikiShown(); XCTAssertFalse(s.text.contains("0")); s.isClient = true; s.primaryName = "Demo Mac"; s.checked = true; s.primary = WikiStatus(adopted: 6_894_217, available: true)
        XCTAssertEqual(s.text, "6,894,217 articles on Demo Mac"); XCTAssertNil(s.hint); s.primary = nil; s.primaryProblem = "Demo Mac did not answer."; XCTAssertFalse(s.text.contains("0")); XCTAssertEqual(s.hint, "Demo Mac did not answer.")
    }
}

/// A client with no library of its own, and a Primary that has one.
@MainActor final class WikipediaLinkTests: XCTestCase {
    var live: [Engine] = []
    override func tearDown() async throws { live.forEach { $0.stop() }; live = [] }
    func engine(_ n: String, starter: Bool = true, wiki: URL? = nil) async throws -> Engine {
        let h = tempDir(n), p = AppPaths(home: h.appendingPathComponent("home")), e = Engine(paths: p, headless: true, name: n, http: StubHTTP()); live.append(e)
        let s = try DataStore.create(paths: p, dataFolder: h.appendingPathComponent("Nuzeva"), adoptVault: nil, device: n, starter: starter); if let wiki { try s.setWiki(wiki) }
        try await e.use(s, port: 0, browse: false, loops: false); await until("index") { !e.indexing }; return e
    }
    func until(_ w: String, _ f: @escaping @MainActor () -> Bool) async { let end = Date().addingTimeInterval(20); while Date() < end { if f() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }; XCTFail("timed out: \(w)") }
    func pair(_ f: URL?) async throws -> (Engine, Engine) {
        let p = try await engine("Demo Primary", wiki: f), c = try await engine("Demo Client", starter: false); p.showCode()
        try await c.join(nil, address: "127.0.0.1", port: try XCTUnwrap(p.link).port, code: try XCTUnwrap(p.pairCode).digits); XCTAssertFalse(c.isPrimary); await until("client is ready") { !c.indexing }; return (p, c)
    }
    func testClientReadsThePrimarysLibrary() async throws {
        let f = try wikiFixture(), h = try Hash.file(f), (_, c) = try await pair(f); await c.refreshWiki()
        XCTAssertEqual(c.wiki?.count(), 0); XCTAssertEqual(c.wikiShown.text, "4 articles on Demo Primary")
        let r = await c.wikiFind("glacier"); XCTAssertNil(r.problem); let hit = try XCTUnwrap(r.hits.first); XCTAssertTrue(hit.fromPrimary); XCTAssertNotNil(hit.rowid)
        let opened = await c.wikiOpen(hit), g = try XCTUnwrap(opened.article); XCTAssertTrue(g.text.hasSuffix("The last line of the article."))
        // A link in the article, then back, as the reader does it.
        let reader = WikiReader(); await reader.show(g); reader.open(WikiArticle(title: "Mercury (planet)", url: "", abstract: "", text: ""), c, strict: true); await until("link opens") { !reader.loading }; XCTAssertEqual(reader.trail.current?.title, "Mercury (planet)"); XCTAssertTrue(reader.back()); XCTAssertEqual(reader.trail.current?.title, "Glacier"); XCTAssertFalse(reader.back())
        guard case .notFound(let m) = await c.wikiOpen(WikiArticle(title: "Mercury first", url: "", abstract: "", text: ""), strict: true) else { return XCTFail("a link must not open a similar page") }; XCTAssertTrue(m.contains("Demo Primary"))
        XCTAssertEqual(try Hash.file(f), h)
        // Saving: once, with its source, and never twice.
        let n = try c.saveWiki(g); XCTAssertEqual(n, "30 Resources/Wikipedia Notes/Glacier.md"); await until("note") { c.note(n) != nil && !c.indexing }; let was = c.text(n); XCTAssertEqual(try c.saveWiki(g), n); XCTAssertEqual(c.text(n), was); XCTAssertTrue(was.contains("CC BY-SA 4.0"))
        let x = try c.saveWikiExcerpt(g, ["Snow piles up."]); XCTAssertNotEqual(x, n); XCTAssertTrue(c.text(x).contains("> Snow piles up."))
        // Asking about it puts the article first.
        c.answerer = { _, p, _ in XCTAssertTrue(p.contains("dense")); return Generated(text: "It moves. [1]", tokens: 3, seconds: 0, model: "mock") }
        let chat = try await c.ask("What are the main points?", in: nil, scope: AskScope(), about: g); XCTAssertEqual(chat.turns.last?.sources.first?.title, "Glacier")
    }
    func testFailuresAreSaidAndRetryWorks() async throws {
        let (p, c) = try await pair(nil); await c.refreshWiki(); XCTAssertNotNil(c.wikiShown.hint); let a = WikiArticle(title: "Ice", url: "", abstract: "", text: "")
        guard case .noLibrary = await c.wikiOpen(a) else { return XCTFail("no library anywhere") }
        let reader = WikiReader(); reader.open(a, c); await until("reader") { !reader.loading }; XCTAssertNotNil(reader.problem)
        try XCTUnwrap(p.store).setWiki(try wikiFixture()); p.openWiki(); reader.retry(c); await until("retry") { !reader.loading }; XCTAssertNil(reader.problem); XCTAssertEqual(reader.trail.current?.text, "Ice is frozen water.")
        p.stop(); let gone = await c.wikiOpen(WikiArticle(title: "Glacier", url: "", abstract: "", text: "")); guard case .primaryUnavailable(let m) = gone else { return XCTFail("\(gone)") }; XCTAssertTrue(m.contains("Demo Primary did not answer")); XCTAssertTrue(gone.canRetry)
        await c.refreshWiki(); XCTAssertFalse(c.wikiShown.text.hasPrefix("0")); let r = await c.wikiFind("ice"); XCTAssertNotNil(r.problem)
    }
}
