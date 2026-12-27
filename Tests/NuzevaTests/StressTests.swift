import XCTest
@testable import NuzevaStore
@testable import NuzevaLink

/// A minute or more of everything at once, meant for the thread and address sanitizers. Runs only when asked for:
///   NUZEVA_STRESS_TEST=1 NUZEVA_NO_MODELS=1 swift test --sanitize=thread --filter StressTests
final class StressTests: XCTestCase {
    func testPrimaryClientDriveAndScansTogether() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["NUZEVA_STRESS_TEST"] == "1" else { throw XCTSkip("Set NUZEVA_STRESS_TEST=1 to run this.") }
        let seconds = max(60, Double(env["NUZEVA_STRESS_SECONDS"] ?? "") ?? 70), t = Tally(), began = Date(), end = began.addingTimeInterval(seconds)
        setenv("NUZEVA_MIRROR", "1", 1); defer { unsetenv("NUZEVA_MIRROR") }
        // P is Primary, C its client, L a client whose Primary has gone.
        let p = try Node("P"), c = try Node("C"), l = try Node("L"), gone = try Node("G"), all = [p, c, l]; XCTAssertTrue(p.store.mirrors)
        for n in [p, c, l, gone] { try await n.link.start(browse: n !== gone) }
        for (a, b) in [(c, p), (l, gone)] { try await a.link.join(nil, address: "127.0.0.1", port: b.link.port, code: b.link.pairing.renew(ttl: 120).digits); await a.link.syncNow() }
        gone.link.stop()
        let find = try SearchIndex(tempDir().appendingPathComponent("s.sqlite"))
        for n in all { n.link.onStatus = { t.add("status") }; n.link.onVaultChanged = { t.add("vault") }; n.link.onEvent = { _ in t.add("event") }; n.store.desk.onChange = { _ in t.add("desk") } }

        await withTaskGroup(of: Void.self) { g in
            func each(_ what: String, _ ms: UInt64, _ f: @escaping @Sendable (Int) async -> Void) { g.addTask { var n = 0; while Date() < end { n += 1; await f(n); t.add(what); try? await Task.sleep(nanoseconds: ms * 1_000_000) } } }
            for x in all {
                // What the window reads, several times a second.
                for _ in 0..<2 { each("reads", 5) { _ in
                    let v = x.store.view; if v.isReady != (v.vault.root.path != x.store.paths.file("mirror/vault").resolvingSymlinksInPath().path) { t.add("mixed") }
                    _ = (x.link.status, x.link.nearby, x.link.events.count, x.link.ledger.held.count, x.link.isFrozen, x.link.port, x.store.config, x.store.desk.folder, x.store.desk.all(TaskItem.self).count, x.link.fleet.fleet) } }
                each("saves", 60) { n in let f = "00 Inbox/\(x.link.info.name) \(n).md"; if (try? x.store.save("note \(n)", to: f, expected: nil)) != nil { t.keep("\(x.link.info.name)|\(f)") } }
                each("desk puts", 40) { n in try? x.store.desk.put(TaskItem(id: "\(x.link.info.name)\(n % 40)", title: "\(n)")); try? x.store.setKeepAttachments(n % 2 == 0) }
                each("index", 400) { _ in let v = x.store.vault; if let s = try? v.scan() { let i = BrainIndex(vault: v, files: s); try? find.update(i); find.prepareGraph(i, model: "m"); x.store.refreshMirror(s) } }
                each("models", 20) { n in _ = find.vectorModel; if n % 10 == 0 { find.loadVectors(model: "m\(n % 3)") } }
                // Overlapping rounds: scans on the Primary, whole syncs on the clients.
                for _ in 0..<4 { each("rounds", 30) { _ in await x.link.syncNow() } }
                each("network", 500) { _ in _ = await x.link.reachesNetwork(); x.link.refreshAdvert() }
            }
            for _ in 0..<3 { each("asks", 25) { _ in _ = try? await c.link.askPrimary(LinkMessage("digest"), timeout: 10) }; each("asks unanswered", 25) { _ in _ = try? await l.link.askPrimary(LinkMessage("digest"), timeout: 1) } }
            each("drops", 700) { _ in c.link.client.disconnect() }
            // Drives go away and come back, and now and then a data folder moves.
            for x in [p, c] { each("drive", 900) { n in
                if n % 8 == 0 { do { try x.store.move(to: tempDir("moved")); t.add("moves") } catch { t.add("move failed: \(error.localizedDescription)") } }
                else { if x.store.drive(false) { t.add("away") }; try? await Task.sleep(nanoseconds: 150_000_000); if x.store.drive(true) { t.add("back") } }
            } }
            each("checks", 50) { _ in for x in all { _ = x.store.checkDrive() } }
        }
        let ran = Date().timeIntervalSince(began)
        for x in all { x.store.drive(true); XCTAssertTrue(x.store.isReady) }
        var same = false
        for _ in 0..<60 where !same { p.link.scanAsPrimary(); await c.link.syncNow(); let a = try p.store.vault.scan().mapValues(\.sha), b = try c.store.vault.scan().mapValues(\.sha); same = a == b && p.store.desk.digest() == c.store.desk.digest(); if !same { try? await Task.sleep(nanoseconds: 200_000_000) } }
        if !same { let a = try p.store.vault.scan().mapValues(\.sha), b = try c.store.vault.scan().mapValues(\.sha), d = { (n: Node) in Dictionary(uniqueKeysWithValues: n.store.desk.everything().map { ("\($0.kind)|\($0.id)", $0.updated) }) }, x = d(p), y = d(c)
            print("DIFFERENT notes \(Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted().prefix(9)) desk \(Set(x.keys).union(y.keys).filter { x[$0] != y[$0] }.sorted().prefix(9)) held \(p.link.ledger.held.count) \(c.link.status)") }
        XCTAssertTrue(same, "Primary and client end up the same"); XCTAssertEqual(t["mixed"], 0); XCTAssertGreaterThanOrEqual(ran, 60)
        let kept = t.kept.map { $0.split(separator: "|").map(String.init) }, lost = kept.filter { k in (k[0] == "L" ? [l] : [p, c]).contains { !$0.store.vault.exists(k[1]) } }
        XCTAssertEqual(lost.count, 0, "every saved note is still there: \(lost.prefix(5))"); XCTAssertFalse(l.link.status.connected); XCTAssertNotNil(l.link.status.error)
        XCTAssertGreaterThan(t["away"], 10); XCTAssertGreaterThan(t["back"], 10); XCTAssertGreaterThan(t["moves"], 2)
        for x in all { x.link.stop() }
        print("STRESS ran \(Int(ran)) s: " + ["reads", "saves", "desk puts", "index", "rounds", "asks", "asks unanswered", "drops", "away", "back", "moves", "checks", "status", "vault"].map { "\($0) \(t[$0])" }.joined(separator: ", ") + ", notes \(kept.count), attempts \(c.link.client.attempts) and \(l.link.client.attempts)")
    }
}
