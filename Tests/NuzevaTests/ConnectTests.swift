import XCTest
import NuzevaMLX
@testable import NuzevaConnect
@preconcurrency @testable import NuzevaUI

/// Fixed answers in place of a model.
struct MockSynthesizer: BrainSynthesizer { let answer: @Sendable (String, String) throws -> String; func generate(system: String, prompt: String, max: Int) async throws -> (text: String, model: String) { (try answer(system, prompt), "mock") } }

/// Notes that connect, one that does not, and one that is secret but would connect.
func brainVault() -> URL {
    let v = tempDir("brain")
    put("---\ntitle: Solar plan\ntags: [\"energy\"]\n---\nMarta Quill said the Alder Valley solar farm will cost 40 million dollars. The turbines and inverter panels arrive in March.\n", v.appendingPathComponent("10 Projects/Solar plan.md"))
    put("---\ntitle: Budget review\ntags: [\"energy\"]\n---\nMarta Quill said the Alder Valley solar farm will cost 65 million dollars. The inverter panels and turbines are late.\n", v.appendingPathComponent("20 Areas/Budget review.md"))
    put("---\ntitle: Alder Valley walk\n---\nA long walk in Alder Valley. Marta Quill showed the inverter hall and the turbines.\n", v.appendingPathComponent("30 Resources/Alder Valley walk.md"))
    put("---\ntitle: Bread\n---\nFlour, water, salt and a slow night of rest for the dough.\n", v.appendingPathComponent("30 Resources/Bread.md"))
    put("---\ntitle: Hidden deal\nprivacy: secret\n---\nMarta Quill said the Alder Valley solar farm will be sold to xylophone holdings with its turbines and inverter panels.\n", v.appendingPathComponent("20 Areas/Hidden deal.md"))
    return v
}
final class ConnectTests: XCTestCase {
    func items(_ v: URL = brainVault()) throws -> [BrainItem] { let k = Vault(root: v, support: tempDir("support"), device: "T"); return BrainItems.make(BrainIndex(vault: k, files: try k.scan())) }
    func graph(_ l: [BrainItem], _ r: [ConnectionRule] = ConnectionRules.builtIn, file: URL = tempDir().appendingPathComponent("connections.sqlite")) throws -> ConnectionGraph { try ConnectionGraph(l, CandidateIndex(file).update(l).features, rules: r) }

    func testSecretNotesNeverEnter() throws {
        let l = try items(); XCTAssertEqual(l.count, 4); XCTAssertFalse(l.contains { $0.text.contains("xylophone") || $0.title == "Hidden deal" })
        let f = tempDir().appendingPathComponent("connections.sqlite"), g = try graph(l, file: f); XCTAssertFalse(g.edges.contains { $0.a.contains("Hidden") || $0.b.contains("Hidden") }); XCTAssertNil(try Data(contentsOf: f).range(of: Data("xylophone".utf8)))
    }
    func testRulesFindPairsTheSameWayEachTime() throws {
        let l = try items(), a = try graph(l), b = try graph(l.reversed()); XCTAssertEqual(a.edges.map(\.id).sorted(), b.edges.map(\.id).sorted()); XCTAssertFalse(a.edges.contains { $0.a.contains("Bread") || $0.b.contains("Bread") })
        let e = try XCTUnwrap(a.edges.first { Set([$0.a, $0.b]) == ["10 Projects/Solar plan.md", "20 Areas/Budget review.md"] }); XCTAssertEqual(e.relation, .contradicts, "40 against 65 million"); XCTAssertTrue(e.hits.contains { $0.type == .sharedNames }); XCTAssertFalse(e.evidence.isEmpty)
        for v in e.evidence { XCTAssertTrue(Quotes.holds(v.quote, in: try XCTUnwrap(a.items[v.item]).text), v.quote) }
        XCTAssertTrue(try graph(l, ConnectionRules.builtIn.map { var r = $0; r.enabled = false; return r }).edges.isEmpty); XCTAssertThrowsError(try ConnectionGraph(l, CandidateIndex(tempDir().appendingPathComponent("c.sqlite")).update(l).features, rules: ConnectionRules.builtIn, cancelled: { true }))
    }
    func testScopeStrengthAndOrder() throws {
        let l = try items(); var r = try XCTUnwrap(ConnectionRules.builtIn.first { $0.type == .sharedNames }); r.scope.folders = ["10 Projects", "20 Areas"]; let e = try graph(l, [r]).edges; XCTAssertEqual(e.count, 1); r.scope = RuleScope(kinds: [.transcript]); XCTAssertTrue(try graph(l, [r]).edges.isEmpty)
        r.scope = RuleScope(); r.minStrength = 1; XCTAssertTrue(try graph(l, [r]).edges.allSatisfy { $0.hits.allSatisfy { $0.strength >= 1 } })
        var all = ConnectionRules.merged([]); XCTAssertEqual(all.first?.id, "rule-names"); let c = ConnectionRules.move("rule-stance", up: true, in: all); all = ConnectionRules.merged(c); XCTAssertEqual(all.prefix(2).map(\.id), ["rule-stance", "rule-names"]); XCTAssertTrue(ConnectionRules.move("rule-stance", up: true, in: all).isEmpty)
    }
    func testTwoStoriesAloneAreNotAConnection() throws {
        func s(_ i: Int, _ k: BrainKind) -> BrainItem { BrainItem(id: "https://x.test/\(i)", kind: k, title: "Story \(i)", date: Date(), text: "Marta Quill opened the Alder Valley solar farm with its turbines and inverter panels.") }
        XCTAssertTrue(try graph([s(1, .news), s(2, .news), s(3, .brief)]).edges.isEmpty); XCTAssertFalse(try graph([s(1, .news), s(2, .note)]).edges.isEmpty)
        var r = try XCTUnwrap(ConnectionRules.builtIn.first { $0.type == .sharedNames }); r.scope = RuleScope(kinds: [.news]); XCTAssertEqual(try graph([s(1, .news), s(2, .news)], [r]).edges.count, 1)
    }
    func testQuotesMustBeWordForWord() {
        let t = "The inverter panels and\nturbines are late."; XCTAssertTrue(Quotes.holds("panels and turbines are late", in: t)); XCTAssertFalse(Quotes.holds("panels and turbines were late", in: t)); XCTAssertFalse(Quotes.holds("late", in: t)); XCTAssertFalse(Quotes.holds("nverter panels and", in: t))
    }
    func testInventedQuotesAreThrownAway() async throws {
        let g = try graph(try items()), good = "Alder Valley"
        func answer(_ q: String) -> MockSynthesizer { MockSynthesizer { _, p in
            // The numbers of the two items that carry a price.
            let n = p.matches(#"(?m)^\[(\d+)\] .*(Solar plan|Budget review)$"#); guard n.count == 2 else { return "[]" }; let x = n.first { $0[2] == "Solar plan" }![1], y = n.first { $0[2] == "Budget review" }![1]
            return "Here it is:\n\u{60}\u{60}\u{60}json\n[{\"title\":\"The price moved\",\"conclusion\":\"The solar farm went from 40 to 65 million.\",\"relation\":\"contradicts\",\"confidence\":0.9,\"items\":[\(x),\(y)],\"evidence\":[{\"item\":\(x),\"quote\":\"will cost 40 million dollars\"},{\"item\":\(y),\"quote\":\"\(q)\"}],\"why\":\"Both give a price.\"}]\n\u{60}\u{60}\u{60}" } }
        let ok = try await Synthesis.run(g, rules: ConnectionRules.builtIn, with: answer("will cost 65 million dollars")); let i = try XCTUnwrap(ok.insights.first { $0.byModel }); XCTAssertEqual(i.relation, .contradicts); XCTAssertEqual(Set(i.items.map(\.title)), ["Solar plan", "Budget review"]); XCTAssertEqual(i.evidence.count, 2); XCTAssertEqual(ok.discarded, 0)
        let bad = try await Synthesis.run(g, rules: ConnectionRules.builtIn, with: answer("will cost 90 million dollars")); XCTAssertFalse(bad.insights.contains { $0.byModel }); XCTAssertGreaterThan(bad.discarded, 0); XCTAssertFalse(bad.insights.isEmpty, "the rules' own findings stay"); XCTAssertFalse(good.isEmpty)
        for text in ["", "no idea", "[{\"title\":\"x\"}]", "[1,2"] { let r = try await Synthesis.run(g, rules: ConnectionRules.builtIn, with: MockSynthesizer { _, _ in text }); XCTAssertFalse(r.insights.contains { $0.byModel }); XCTAssertFalse(r.insights.isEmpty) }
        let down = try await Synthesis.run(g, rules: ConnectionRules.builtIn, with: MockSynthesizer { _, _ in throw NuzevaError("The model stopped.") }); XCTAssertNotNil(down.problem); XCTAssertFalse(down.insights.isEmpty)
    }
    func testYourRuleIsInThePrompt() async throws {
        let g = try graph(try items(), ConnectionRules.builtIn), lens = ConnectionRule(name: "Prices", type: .customLens, text: "Compare the prices people give"), seen = Seen()
        struct Spy: BrainSynthesizer { let seen: Seen; func generate(system: String, prompt: String, max: Int) async throws -> (text: String, model: String) { await seen.set(prompt); return ("[]", "mock") } }
        _ = try await Synthesis.run(g, rules: ConnectionRules.builtIn + [lens], with: Spy(seen: seen)); let all = await seen.all.joined(); XCTAssertTrue(all.contains("Compare the prices people give")); XCTAssertFalse(all.contains("xylophone")); XCTAssertTrue(all.count < 40_000)
    }
}
@MainActor final class ConnectEngineTests: XCTestCase {
    var live: [Engine] = []
    override func tearDown() async throws { live.forEach { $0.stop() }; live = [] }
    func engine(_ n: String, vault: URL? = nil, starter: Bool = true) async throws -> Engine {
        let h = tempDir(n), p = AppPaths(home: h.appendingPathComponent("home")), e = Engine(paths: p, headless: true, name: n, http: StubHTTP()); live.append(e)
        try await e.use(try DataStore.create(paths: p, dataFolder: h.appendingPathComponent("Nuzeva"), adoptVault: vault, device: n, starter: starter), port: 0, browse: false, loops: false); try await Task.sleep(nanoseconds: 100_000_000); await until("index") { !e.indexing }; return e
    }
    func until(_ w: String, _ f: @escaping @MainActor () -> Bool) async { let end = Date().addingTimeInterval(20); while Date() < end { if f() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }; XCTFail("timed out: \(w)") }

    func testAnalyzeSaveDismissAndSync() async throws {
        let v = brainVault(), p = try await engine("P", vault: v); await until("vault") { p.index.notes.count >= 5 && !p.indexing }; XCTAssertTrue(p.insights.isEmpty, "nothing runs by itself")
        let before = treeHash(v); _ = try await p.analyze(); XCTAssertFalse(p.insights.isEmpty); XCTAssertTrue(p.insights.allSatisfy { $0.origin == "rules" && $0.status == .new }); XCTAssertEqual(treeHash(v), before, "looking changes no note"); let ids = Set(p.insights.map(\.id)); _ = try await p.analyze(); XCTAssertEqual(Set(p.insights.map(\.id)), ids, "the same Brain gives the same findings")
        // Drawn as rule edges, and never as links of your own.
        let g = GraphBuild.make(p, tags: false, suggested: true, ties: true); XCTAssertTrue(g.edges.contains { $0.tie != nil }); XCTAssertFalse(GraphBuild.make(p, tags: false, suggested: true).edges.contains { $0.tie != nil }); XCTAssertEqual(g.edges.firstIndex { $0.tie != nil }.map { k in g.edges[k...].allSatisfy { $0.tie != nil } }, true)
        let i = try XCTUnwrap(p.insights.first), n = try p.saveInsight(i); XCTAssertTrue(n.hasPrefix("30 Resources/Brain Insights/")); let t = p.text(n); for x in i.items { XCTAssertTrue(t.contains("[[\((x.id as NSString).deletingPathExtension)|"), t) }
        let after = treeHash(v).filter { !$0.key.contains("Brain Insights/") }; XCTAssertEqual(after, before, "the cited notes are not touched"); XCTAssertEqual(try p.saveInsight(try XCTUnwrap(p.insights.first { $0.id == i.id })), n); await until("saved note") { p.note(n) != nil && !p.indexing }; XCTAssertTrue(p.index.neighbours(n).contains(i.items[0].id))
        _ = try await p.analyze(); XCTAssertEqual(p.insights.first { $0.id == i.id }?.status, .saved)
        if let d = p.insights.first(where: { $0.status == .new }) { p.dismiss(d); _ = try await p.analyze(); XCTAssertEqual(p.insights.first { $0.id == d.id }?.status, .dismissed); XCTAssertFalse(p.openInsights.contains { $0.id == d.id }) }
        let c = try await engine("C", starter: false); p.showCode(); try await c.join(nil, address: "127.0.0.1", port: try XCTUnwrap(p.link).port, code: try XCTUnwrap(p.pairCode).digits); await until("findings on the client") { c.insights.contains { $0.id == i.id && $0.status == .saved } }
        c.put({ var r = c.connectionRules[0]; r.enabled = false; return r }()); try c.addRule("Compare the prices people give"); await c.link?.syncNow(); await until("rules on the Primary") { p.connectionRules.contains { $0.type == .customLens } && p.connectionRules.contains { $0.id == "rule-names" && !$0.enabled } }
        p.resetRules(); XCTAssertTrue(p.connectionRules.first { $0.id == "rule-names" }?.enabled == true); XCTAssertTrue(p.connectionRules.contains { $0.type == .customLens }, "your own rules stay")
    }
    func testANoteMadeSecretTakesItsFindingsWithIt() async throws {
        let v = brainVault(), e = try await engine("A", vault: v); await until("vault") { e.index.notes.count >= 5 && !e.indexing }; _ = try await e.analyze(); let n = "20 Areas/Budget review.md"; XCTAssertTrue(e.insights.contains { $0.items.contains { $0.id == n } })
        let t = e.text(n).replacingOccurrences(of: "title: Budget review\n", with: "title: Budget review\nprivacy: secret\n"); XCTAssertEqual(try e.save(t, to: n, expected: Hash.sha256(Data(e.text(n).utf8))), n); await until("findings go") { !e.insights.contains { $0.items.contains { $0.id == n } } && !e.indexing }
        let desk = try XCTUnwrap(e.store).dataURL; for case let u as URL in fm.enumerator(at: desk, includingPropertiesForKeys: nil)! where !u.path.hasPrefix(v.path) && u.pathExtension == "json" { XCTAssertNil(try Data(contentsOf: u).range(of: Data("cost 65 million".utf8)), u.lastPathComponent) }
        _ = try await e.analyze(); XCTAssertFalse(e.insights.contains { $0.items.contains { $0.id == n } })
    }
    func testStopLeavesEverythingAsItWas() async throws {
        let e = try await engine("A", vault: brainVault()); await until("vault") { e.index.notes.count >= 5 && !e.indexing }; e.answerer = { _, _, _ in try await Task.sleep(nanoseconds: 20_000_000_000); return Generated(text: "[]", tokens: 0, seconds: 0, model: "mock") }
        e.startAnalysis(); await until("groups") { (e.analysis?.total ?? 0) > 0 }; e.stopAnalysis(); await until("stopped") { e.analysis == nil }; XCTAssertTrue(e.insights.isEmpty); XCTAssertTrue(e.analysisNote.hasPrefix("Stopped"))
    }
    func testNoModelCanStartHere() { guard ModelCatalog.off else { return }; XCTAssertTrue(ModelCatalog.installed().isEmpty) }
}
