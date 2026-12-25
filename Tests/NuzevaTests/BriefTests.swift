import XCTest
import NuzevaMLX
import NuzevaFeeds
@testable import NuzevaBrief
@preconcurrency @testable import NuzevaUI

final class BriefTests: XCTestCase {
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    func f(_ a: BriefAspect, _ v: BriefVerdict, _ n: String = "", age: Double = 0, prompt: String = "p", out: String = "o") -> BriefFeedback { BriefFeedback(at: at.addingTimeInterval(-age), aspect: a, verdict: v, note: n, prompt: prompt, output: out) }
    func testGuidanceUsesTheLatestTwelve() {
        XCTAssertEqual(BriefGuidanceText.build([]), ""); let l = (0..<20).map { f(.topics, .up, "note number \($0)", age: Double($0)) }.shuffled(), g = BriefGuidanceText.build(l, standing: " Keep it\n short ")
        XCTAssertTrue(g.hasPrefix("Standing guidance from this reader: Keep it short")); XCTAssertEqual(g.components(separatedBy: "note number").count - 1, 12); XCTAssertTrue(g.contains("note number 11")); XCTAssertFalse(g.contains("note number 12"))
        XCTAssertTrue(BriefGuidanceText.build([f(.freshness, .down)]).contains("Do less of this (freshness)"))
    }
    func testNudgesAreCappedAndReadBothDirections() {
        let now = Date(), c = [BriefCandidate(id: "a", title: "Football final tonight", score: 6, published: now), BriefCandidate(id: "b", title: "Climate talks open", score: 5, published: now), BriefCandidate(id: "c", title: "Rates held", score: 4.9, published: now, outlets: 3), BriefCandidate(id: "d", title: "Old climate story", score: 9, published: now.addingTimeInterval(-3 * 86400))]
        XCTAssertEqual(BriefFeedbackSignals([]).pick(c), ["a", "b", "c", "d"], "no feedback, no change")
        let s = BriefFeedbackSignals([f(.topics, .down, "Too much football, more climate")]); XCTAssertLessThan(s.nudge(c[0]), 0); XCTAssertGreaterThan(s.nudge(c[1]), 0)
        let many = BriefFeedbackSignals((0..<12).map { _ in f(.topics, .down, "less football final tonight") }); XCTAssertEqual(many.nudge(c[0]), -BriefFeedbackSignals.cap)
        XCTAssertFalse(BriefFeedbackSignals([f(.freshness, .down)]).pick(c).contains("d"), "stale stories go when freshness was poor"); XCTAssertEqual(BriefFeedbackSignals([f(.freshness, .down)]).pick(Array(c.suffix(2))).count, 2, "never fewer than three because of it")
        XCTAssertEqual(BriefFeedbackSignals([f(.sources, .down)]).nudge(c[2]), 1); XCTAssertEqual(BriefFeedbackSignals([f(.sources, .down)]).nudge(c[1]), 0)
    }
    func testExportRows() throws {
        let t = try BriefExport.jsonl([f(.topics, .up, prompt: "x", out: "good"), f(.topics, .down, "bad \"quoted\"\nline", prompt: "x", out: "poor"), f(.markets, .down, prompt: "y", out: "other")]), l: [JSON] = try t.split(separator: "\n").map { s in try JSON.parse(Data(s.utf8)) }
        XCTAssertEqual(l.compactMap { $0["type"]?.string }.sorted(), ["dpo", "dpo", "preference", "preference", "sft"]); let d = try XCTUnwrap(l.first { $0["type"]?.string == "dpo" && $0["rejected"]?.string == "poor" }); XCTAssertEqual(d["chosen"]?.string, "good"); XCTAssertEqual(d["same_prompt"]?.bool, true)
        let far = l.first { $0["rejected"]?.string == "other" }; XCTAssertEqual(far?["same_prompt"]?.bool, false); XCTAssertEqual(try BriefExport.jsonl([]), "")
    }
}
@MainActor final class BriefEngineTests: XCTestCase {
    var live: [Engine] = []
    override func tearDown() async throws { live.forEach { $0.stop() }; live = [] }
    func engine(_ n: String, starter: Bool = true) async throws -> Engine {
        let h = tempDir(n), p = AppPaths(home: h.appendingPathComponent("home")), e = Engine(paths: p, headless: true, name: n, http: StubHTTP()); live.append(e)
        try await e.use(try DataStore.create(paths: p, dataFolder: h.appendingPathComponent("Nuzeva"), adoptVault: nil, device: n, starter: starter), port: 0, browse: false, loops: false); await until("index") { !e.indexing }; return e
    }
    func until(_ w: String, _ f: @escaping @MainActor () -> Bool) async { let end = Date().addingTimeInterval(20); while Date() < end { if f() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }; XCTFail("timed out: \(w)") }

    func testBriefIsKeptOnceAndSectionsSeparately() async throws {
        let e = try await engine("A"); await e.refreshNews(); XCTAssertThrowsError(try e.recordBriefFeedback(.other, .up)); try await e.writeBrief(model: false); let b = try XCTUnwrap(e.brief); XCTAssertNil(e.briefNote(b), "a brief is not a note until you say so")
        let p = try e.saveBrief(b); XCTAssertTrue(p.hasPrefix("30 Resources/Briefs/")); await until("note") { e.note(p) != nil && !e.indexing }; XCTAssertEqual(e.briefNote(b), p); let was = e.text(p); XCTAssertTrue(was.contains(b.text.components(separatedBy: "\n")[0])); XCTAssertEqual(try e.saveBrief(b), p); XCTAssertEqual(e.text(p), was)
        let s = try XCTUnwrap(b.sections.first { !$0.items.isEmpty }), q = try e.saveBrief(b, section: s); XCTAssertNotEqual(q, p); XCTAssertTrue(e.text(q).contains(s.items[0])); await until("section") { e.briefNote(b, section: s) == q && !e.indexing }
        try e.trash(p); await until("gone") { e.briefNote(b) == nil && !e.indexing }; XCTAssertNotNil(e.brief)
    }
    func testFeedbackReachesTheModelPromptAndTheOtherMac() async throws {
        let p = try await engine("P"), c = try await engine("C", starter: false); await p.refreshNews(); try await p.writeBrief(model: false); p.showCode()
        try await c.join(nil, address: "127.0.0.1", port: try XCTUnwrap(p.link).port, code: try XCTUnwrap(p.pairCode).digits); await until("brief on the client") { c.brief != nil && !c.indexing }
        let f = try c.recordBriefFeedback(.markets, .down, note: "Give the currency change"); c.setBriefGuidance("Plain words"); await c.link?.syncNow(); await until("feedback reaches the Primary") { p.briefFeedback.contains { $0.id == f.id } && p.briefGuidance.text == "Plain words" }
        let seen = Seen(); p.answerer = { s, _, _ in await seen.set(s); return Generated(text: "A calm morning.", tokens: 3, seconds: 0, model: "mock") }
        try await p.writeBrief(model: true); let s = await seen.text; XCTAssertTrue(s.contains("Give the currency change"), s); XCTAssertTrue(s.contains("Standing guidance from this reader: Plain words")); XCTAssertEqual(p.brief?.text, "A calm morning.")
        p.removeBriefFeedback(f); await c.link?.syncNow(); await until("removal reaches the client") { c.briefFeedback.isEmpty }
        for i in 0..<45 { try p.recordBriefFeedback(.other, .up, note: "n\(i)") }; XCTAssertEqual(p.briefFeedback.count, BriefFeedback.keep); XCTAssertEqual(p.briefShapedBy, 12)
    }
}
actor Seen { private(set) var text = "", all: [String] = []; func set(_ s: String) { text = s; all.append(s) } }
