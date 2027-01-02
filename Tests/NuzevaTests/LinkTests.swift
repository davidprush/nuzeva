import XCTest
import Network
import NuzevaLink

final class Node { let store: DataStore, link: NodeLink
    init(_ n: String, headless: Bool = false, paths: AppPaths? = nil) throws { store = try paths.map { try DataStore(paths: $0, device: n) } ?? makeStore(n); link = try NodeLink(paths: store.paths, store: store, name: n, port: 0, headless: headless) } }

final class LinkTests: XCTestCase {
    var nodes: [Node] = []
    func node(_ n: String) async throws -> Node { let x = try Node(n); try await x.link.start(browse: false); nodes.append(x); return x }
    override func tearDown() { nodes.forEach { $0.link.stop() }; nodes = [] }
    func pair(_ c: Node, _ p: Node) async throws { let code = p.link.pairing.renew(ttl: 120).digits; try await c.link.join(nil, address: "127.0.0.1", port: p.link.port, code: code); await c.link.syncNow() }
    func same(_ a: Node, _ b: Node) -> Bool { let f = { (n: Node) in try? n.store.vault.scan().mapValues(\.sha) }; return f(a) == f(b) && a.store.desk.digest() == b.store.desk.digest() }
    func settle(_ a: Node, _ b: Node, _ w: String) async { for _ in 0..<40 { a.link.scanAsPrimary(); await b.link.syncNow(); if same(a, b) { return }; try? await Task.sleep(nanoseconds: 150_000_000) }; XCTFail("not the same: \(w)") }

    func testWrongCodeThenRight() async throws {
        let p = try await node("P"), c = try await node("C"), code = p.link.pairing.renew(ttl: 120).digits, wrong = String(format: "%06d", (Int(code)! + 1) % 1_000_000)
        do { try await c.link.join(nil, address: "127.0.0.1", port: p.link.port, code: wrong); XCTFail("a wrong code must fail") } catch {}
        let codeDeadline = Date().addingTimeInterval(3)
        while p.link.pairing.current()?.digits == code && Date() < codeDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotEqual(p.link.pairing.current()?.digits, code, "a wrong try uses the code up"); XCTAssertEqual(p.link.fleet.fleet.devices.count, 1); XCTAssertTrue(c.link.isPrimary)
        try await pair(c, p); XCTAssertEqual(p.link.fleet.fleet.devices.count, 2); XCTAssertFalse(c.link.isPrimary)
        let used = p.link.pairing.current()?.digits, x = try await node("X"); if let used { do { try await x.link.join(nil, address: "127.0.0.1", port: p.link.port, code: used); if used == code { XCTFail() } } catch {} }
    }
    func testNoCodeNoEntry() async throws {
        let p = try await node("P"), c = try await node("C"); p.link.pairing.close()
        do { try await c.link.join(nil, address: "127.0.0.1", port: p.link.port, code: "123456"); XCTFail() } catch {}
        XCTAssertEqual(p.link.fleet.fleet.devices.count, 1)
    }
    func testThreeWaySyncConflictDeleteAndDesk() async throws {
        let p = try await node("P"), a = try await node("A"), b = try await node("B")
        _ = try p.store.save("from primary", to: "00 Inbox/P.md", expected: nil); _ = try a.store.save("from a", to: "00 Inbox/A.md", expected: nil)
        try await pair(a, p); try await pair(b, p); await settle(p, a, "first"); await settle(p, b, "first b")
        XCTAssertEqual(try b.store.vault.text("00 Inbox/A.md"), "from a"); XCTAssertEqual(try a.store.vault.text("00 Inbox/P.md"), "from primary")
        try a.store.desk.put(TaskItem(id: "ta", title: "from A")); await settle(p, a, "desk"); await settle(p, b, "desk b"); XCTAssertEqual(b.store.desk.get(TaskItem.self, "ta")?.title, "from A")
        // Both sides edit the same note.
        try Data("primary edit".utf8).write(to: p.store.vault.url("00 Inbox/P.md")); try Data("client edit".utf8).write(to: a.store.vault.url("00 Inbox/P.md"))
        await settle(p, a, "conflict"); let texts = try p.store.vault.scan().keys.filter { $0.hasPrefix("00 Inbox/P") }.map { try p.store.vault.text($0) }; XCTAssertEqual(Set(texts), ["primary edit", "client edit"], "both edits are kept")
        // Delete on one, unchanged on the other: moves to the trash.
        await settle(p, b, "b catches up"); _ = try a.store.vault.moveToTrash("00 Inbox/A.md"); await settle(p, a, "delete"); await settle(p, b, "delete b"); XCTAssertFalse(b.store.vault.exists("00 Inbox/A.md"))
        XCTAssertTrue(treeHash(b.store.vault.trash).values.contains(Hash.sha256(Data("from a".utf8))), "still in the trash")
        // Delete here, edited there: the edit wins.
        _ = try a.store.vault.moveToTrash("00 Inbox/P.md"); try Data("edited after".utf8).write(to: p.store.vault.url("00 Inbox/P.md")); await settle(p, a, "delete against edit"); XCTAssertEqual(try a.store.vault.text("00 Inbox/P.md"), "edited after")
    }
    func testOfflineEditsWaitAndRelaunch() async throws {
        let p = try await node("P"), c = try await node("C"); try await pair(c, p); await settle(p, c, "start")
        let port = p.link.port; p.link.stop(); _ = try c.store.save("written while away", to: "00 Inbox/Off.md", expected: nil); await c.link.syncNow()
        XCTAssertFalse(c.link.status.connected); XCTAssertEqual(try c.store.vault.text("00 Inbox/Off.md"), "written while away"); XCTAssertGreaterThan(c.link.status.waiting, 0)
        let store = try DataStore(paths: p.store.paths, device: "P"), again = try NodeLink(paths: p.store.paths, store: store, name: "P", port: port); try await again.start(browse: false); defer { again.stop() }
        XCTAssertEqual(again.me.fingerprint, p.link.me.fingerprint); XCTAssertTrue(again.isPrimary)
        for _ in 0..<60 where !store.vault.exists("00 Inbox/Off.md") { await c.link.syncNow(); try? await Task.sleep(nanoseconds: 200_000_000) }
        XCTAssertEqual(try store.vault.text("00 Inbox/Off.md"), "written while away")
    }
    func testVanishedVaultDoesNotDeleteEverywhere() async throws {
        let p = try await node("P"), c = try await node("C"); for i in 0..<12 { _ = try p.store.save("n\(i)", to: "00 Inbox/n\(i).md", expected: nil) }
        try await pair(c, p); await settle(p, c, "start"); let n = try c.store.vault.scan().count
        for f in try fm.contentsOfDirectory(at: p.store.vault.root, includingPropertiesForKeys: nil) { try fm.removeItem(at: f) }
        p.link.scanAsPrimary(); await c.link.syncNow(); XCTAssertEqual(try c.store.vault.scan().count, n, "the client keeps its notes"); XCTAssertFalse(p.link.ledger.held.isEmpty)
    }
    func testMovePrimaryLosesNothing() async throws {
        let p = try await node("P"), a = try await node("A"), b = try await node("B"); for i in 0..<8 { _ = try p.store.save("n\(i)", to: "00 Inbox/n\(i).md", expected: nil) }
        try await pair(a, p); try await pair(b, p); await settle(p, a, "a"); await settle(p, b, "b"); let had = try p.store.vault.scan().mapValues(\.sha)
        _ = try a.store.save("late", to: "00 Inbox/late.md", expected: nil); try await a.link.becomePrimary()
        XCTAssertTrue(a.link.isPrimary); await waitFor(10, "old Primary steps down") { !p.link.isPrimary }
        for (k, v) in had { XCTAssertEqual(try a.store.vault.scan()[k]?.sha, v) }
        await settle(a, p, "old primary follows"); await settle(a, b, "third Mac follows"); XCTAssertEqual(b.link.fleet.fleet.primaryID, a.link.me.id); XCTAssertEqual(try b.store.vault.text("00 Inbox/late.md"), "late")
    }
    func testTakeOverThenOldPrimaryReturns() async throws {
        let p = try await node("P"), c = try await node("C"); try await pair(c, p); await settle(p, c, "start"); p.link.stop()
        await c.link.takeOver(); XCTAssertTrue(c.link.isPrimary); _ = try c.store.save("new boss", to: "00 Inbox/N.md", expected: nil); _ = try p.store.save("unsynced on old", to: "00 Inbox/O.md", expected: nil)
        let store = try DataStore(paths: p.store.paths, device: "P"), old = try NodeLink(paths: p.store.paths, store: store, name: "P", port: p.link.port); try await old.start(browse: false); defer { old.stop() }
        for _ in 0..<80 { await old.syncNow(); c.link.scanAsPrimary(); if !old.isPrimary, c.store.vault.exists("00 Inbox/O.md"), store.vault.exists("00 Inbox/N.md") { break }; try? await Task.sleep(nanoseconds: 250_000_000) }
        XCTAssertFalse(old.isPrimary, "two Primaries never stay"); XCTAssertEqual(try c.store.vault.text("00 Inbox/O.md"), "unsynced on old"); XCTAssertEqual(try store.vault.text("00 Inbox/N.md"), "new boss")
    }
    func testUnlinkedMacIsRefused() async throws {
        let p = try await node("P"), c = try await node("C"); try await pair(c, p); await p.link.unlink(c.link.me.id); _ = try p.store.save("private", to: "00 Inbox/after.md", expected: nil)
        await c.link.syncNow(); await c.link.syncNow(); XCTAssertFalse(c.store.vault.exists("00 Inbox/after.md"))
    }
    func testSilenceIsExplained() async throws {
        let c = try await node("Quiet"); c.link.reachesNetwork = { false }
        // A listener that accepts and never speaks TLS: the connection opens and stays silent, as it does before Allow is pressed.
        let mute = try NWListener(using: .tcp, on: .any), held = Held(); mute.newConnectionHandler = { k in held.add(k); k.start(queue: .global()) }; mute.start(queue: .global()); defer { mute.cancel() }
        for _ in 0..<50 where (mute.port?.rawValue ?? 0) == 0 { try await Task.sleep(nanoseconds: 50_000_000) }
        let port = mute.port!.rawValue
        do { try await c.link.join(nil, address: "127.0.0.1", port: port, code: "123456"); XCTFail("joined") } catch { XCTAssertTrue(error.localizedDescription.contains("Press Allow"), error.localizedDescription) }
        c.link.reachesNetwork = { true }
        do { try await c.link.join(nil, address: "127.0.0.1", port: port, code: "123456"); XCTFail("joined") } catch { XCTAssertTrue(error.localizedDescription.hasPrefix("No answer in 3 s."), error.localizedDescription) }
    }
    func testInterfaceNames() { XCTAssertEqual(Interfaces.classify(bsd: "bridge0", label: "Thunderbolt Bridge", type: "Bridge"), .thunderbolt); XCTAssertLessThan(LinkKind.thunderbolt, LinkKind.wifi); XCTAssertFalse(Interfaces.addresses().isEmpty) }
}

final class Held: @unchecked Sendable { private let l = NSLock(); private var a: [NWConnection] = []; func add(_ c: NWConnection) { l.withLock { a.append(c) } } }
