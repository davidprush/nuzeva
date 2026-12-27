import XCTest
@testable import NuzevaStore
@testable import NuzevaLink

/// Counts what happens on many threads at once.
final class Tally: @unchecked Sendable {
    private let l = NSLock(); private var n: [String: Int] = [:], names: Set<String> = []
    func add(_ k: String, _ by: Int = 1) { l.withLock { n[k, default: 0] += by } }
    subscript(_ k: String) -> Int { l.withLock { n[k] ?? 0 } }
    func most(_ k: String, _ v: Int) { l.withLock { n[k] = max(n[k] ?? 0, v) } }
    func keep(_ s: String) { l.withLock { _ = names.insert(s) } }
    var kept: Set<String> { l.withLock { names } }
}
extension DataStore {
    /// Hides or shows the data folder's marker, which is how a missing drive looks, and lets the store notice.
    @discardableResult func drive(_ here: Bool) -> Bool {
        let a = URL(fileURLWithPath: config.data.path).appendingPathComponent("nuzeva-store.json"), b = a.appendingPathExtension("away")
        try? here ? fm.moveItem(at: b, to: a) : fm.moveItem(at: a, to: b)
        return checkDrive()
    }
}
func onThreads(_ n: Int, _ f: @escaping @Sendable (Int) -> Void) { DispatchQueue.concurrentPerform(iterations: n, execute: f) }

final class ConcurrencyTests: XCTestCase {
    // MARK: DataStore
    func testStoreIsOneConsistentViewWhileTheDriveComesAndGoes() throws {
        let s = try makeStore(), home = s.vault.root.path, away = s.paths.file("mirror/vault").resolvingSymlinksInPath().path, t = Tally()
        _ = try s.save("here", to: "00 Inbox/H.md", expected: nil); s.desk.onChange = { _ in t.add("told") }
        let end = Date().addingTimeInterval(2)
        onThreads(8) { i in
            var n = 0
            // A short rest each time: the lock is not fair, and nothing in the app asks for it without pause.
            while Date() < end { n += 1; if i > 0 { usleep(200) }
                switch i {
                case 0: s.drive(false); s.drive(true); t.add("flips")
                case 1: _ = s.checkDrive()
                case 2: try? s.setKeepAttachments(n % 2 == 0)
                case 3: try? s.desk.put(TaskItem(id: "t\(n % 20)", title: "\(n)")); s.desk.onChange = { _ in t.add("told") }
                default:
                    let v = s.view
                    if v.vault.root.path != (v.isReady ? home : away) { t.add("mixed") }
                    _ = (s.state, s.vault.root, s.config.keepAttachments, s.marker.storeID, s.desk.folder, s.desk.writable, s.dataURL)
                }
            }
        }
        XCTAssertGreaterThan(t["flips"], 5); XCTAssertEqual(t["mixed"], 0, "a vault never goes with the other place's state"); XCTAssertGreaterThan(t["told"], 0)
        s.drive(true); XCTAssertTrue(s.isReady); XCTAssertEqual(try s.vault.text("00 Inbox/H.md"), "here")
        XCTAssertFalse(fm.fileExists(atPath: s.paths.file("mirror/desk").path), "nothing was written while the drive was away")
        XCTAssertEqual(try DataStore(paths: s.paths, device: "Mac").config, s.config, "the settings in use are the saved ones")
    }
    func testDeskRefusesWritesWhileTheDriveIsAway() throws {
        let s = try makeStore(); XCTAssertTrue(s.drive(false)); XCTAssertFalse(s.checkDrive()); XCTAssertFalse(s.desk.writable)
        XCTAssertThrowsError(try s.desk.put(TaskItem(id: "x", title: "x"))); XCTAssertThrowsError(try s.save("x", to: "00 Inbox/x.md", expected: nil)); XCTAssertThrowsError(try s.move(to: tempDir()))
        XCTAssertTrue(s.drive(true)); XCTAssertTrue(s.desk.writable); XCTAssertNoThrow(try s.desk.put(TaskItem(id: "x", title: "x")))
    }
    func testMoveKeepsWhatIsSavedMeanwhile() throws {
        let s = try makeStore(), dest = tempDir("dest"), t = Tally(), done = Tally(), other = tempDir("other"); for i in 0..<150 { _ = try s.save("old \(i)", to: "00 Inbox/old\(i).md", expected: nil) }
        try s.desk.put(TaskItem(id: "before", title: "before"))
        onThreads(5) { i in
            var n = 0
            switch i {
            case 0: do { try s.move(to: dest) { p in if p > 0.1 { done.add("started") } } } catch { t.add("failed") }; done.add("moved")
            case 1: while done["started"] == 0, done["moved"] == 0 { usleep(200) }; do { try s.move(to: other); t.add("two moves") } catch {}
                try? s.setKeepAttachments(false)
            case 2: while done["moved"] == 0 { let v = s.view; if !v.isReady || !(v.vault.root.path + "/").hasPrefix(v.dataURL.resolvingSymlinksInPath().path + "/") { t.add("mixed") } }
            case 3: while done["moved"] == 0, n < 400 { n += 1; let p = "00 Inbox/new\(n).md"; if (try? s.save("new \(n)", to: p, expected: nil)) != nil { t.keep(p) } }
            default: while done["moved"] == 0, n < 400 { n += 1; if (try? s.desk.put(TaskItem(id: "d\(n)", title: "d"))) != nil { t.keep("desk d\(n)") } }
            }
        }
        XCTAssertEqual(t["failed"], 0); XCTAssertEqual(t["mixed"], 0); XCTAssertEqual(t["two moves"], 0, "one move at a time"); XCTAssertTrue(s.dataURL.path.hasPrefix(dest.path)); XCTAssertFalse(s.config.keepAttachments, "a setting changed during the move stays")
        let again = try DataStore(paths: s.paths, device: "Mac")
        for x in [s, again] { for p in t.kept.sorted() { if p.hasPrefix("desk ") { XCTAssertNotNil(x.desk.get(TaskItem.self, String(p.dropFirst(5))), p) } else { XCTAssertTrue(x.vault.exists(p), p) } } }
        XCTAssertNotNil(again.desk.get(TaskItem.self, "before")); XCTAssertEqual(try again.vault.text("00 Inbox/old149.md"), "old 149"); XCTAssertEqual(again.config, s.config)
    }

    // MARK: Ledger and scans
    func testHeldIsReadSafelyWhileScansWrite() {
        let g = Ledger(AppPaths(home: tempDir())), full = Dictionary(uniqueKeysWithValues: (0..<30).map { ("n\($0).md", FileStamp(sha: "s\($0)", size: 1, modified: Date())) }), t = Tally(); g.update(full)
        onThreads(6) { i in for _ in 0..<150 { if i < 2 { g.update([:]); g.update(full) } else { let h = g.held; if !h.isEmpty, h.count != 30 { t.add("torn") } } } }
        XCTAssertEqual(t["torn"], 0); g.update([:]); XCTAssertEqual(g.held.count, 30); g.reset(); XCTAssertTrue(g.held.isEmpty)
    }
    func testAnOldScanDoesNotUndoANewerChange() {
        let g = Ledger(AppPaths(home: tempDir())), f = { FileStamp(sha: $0, size: 1, modified: Date()) }; g.update(["a.md": f("1"), "b.md": f("1")])
        let at = g.rev, scan = ["a.md": f("1"), "b.md": f("1")]; g.note("new.md", "9", size: 1); g.note("a.md", "2", size: 1); g.note("b.md", nil, size: 0)
        XCTAssertFalse(g.update(scan, asOf: at)); XCTAssertEqual(g.live(), ["new.md": "9", "a.md": "2"], "files changed after the scan began are left alone")
        g.update(["new.md": f("9")], asOf: g.rev); XCTAssertEqual(g.live(), ["new.md": "9"])
    }
    func testScansNeverOverlapAndEveryCallerIsServed() {
        let turns = Turns(), t = Tally(), now = Tally()
        onThreads(8) { _ in for _ in 0..<20 {
            let before = t["begun"]
            turns.share { t.add("begun"); now.add("in"); t.most("top", now["in"]); usleep(300); now.add("in", -1) }
            if t["begun"] <= before { t.add("missed") }
        } }
        XCTAssertEqual(t["top"], 1); XCTAssertEqual(t["missed"], 0, "a scan began after every call"); XCTAssertLessThan(t["begun"], 160, "waiting callers share"); XCTAssertEqual(turns.alone { 7 }, 7)
    }
    func testScansDuringDriveChangesNeverDropNotes() async throws {
        let s = try makeStore("P"), l = try NodeLink(paths: s.paths, store: s, name: "P", port: 0); for i in 0..<10 { _ = try s.save("\(i)", to: "00 Inbox/\(i).md", expected: nil) }
        l.scanAsPrimary(); let had = l.ledger.live()
        await withTaskGroup(of: Void.self) { g in
            for i in 0..<6 { g.addTask { for _ in 0..<15 { if i == 0 { s.drive(false); s.drive(true) } else { l.scanAsPrimary(); _ = l.ledger.held.count }; await Task.yield() } } }
        }
        s.drive(true); l.scanAsPrimary(); XCTAssertEqual(l.ledger.live(), had); XCTAssertTrue(l.ledger.held.isEmpty)
    }

    // MARK: NodeLink
    func testStartStopAndHandlersFromManyTasks() async throws {
        let s = try makeStore("N"), l = try NodeLink(paths: s.paths, store: s, name: "N", port: 0), t = Tally()
        let first = await l.reachesNetwork(); XCTAssertTrue(first, "set in init, and true before anything listens")
        await withTaskGroup(of: Void.self) { g in
            for i in 0..<8 { g.addTask { for n in 0..<8 {
                switch i {
                case 0, 1: try? await l.start(browse: n % 2 == 0)
                case 2: l.stop(); try? await Task.sleep(nanoseconds: 3_000_000)
                case 3: l.reachesNetwork = { true }; l.onStatus = { t.add("status") }; l.onVaultChanged = { t.add("vault") }; l.onEvent = { _ in t.add("event") }
                case 4: l.refreshAdvert(); l.log("x")
                case 5: await l.syncNow()
                default: _ = await l.reachesNetwork(); _ = (l.port, l.nearby, l.status, l.events, l.isPrimary, l.isFrozen, l.ledger.held)
                }
            } } }
        }
        l.stop(); try await l.start(browse: false); let port = l.port; XCTAssertGreaterThan(port, 0); try await l.start(browse: false); XCTAssertEqual(l.port, port, "a second start changes nothing")
        l.stop(); let c = try Node("C"); do { try await c.link.join(nil, address: "127.0.0.1", port: port, code: "123456"); XCTFail("still listening after stop") } catch {}
    }

    // MARK: SyncClient
    func linked() async throws -> (Node, Node) {
        let p = try Node("P"), c = try Node("C"); try await p.link.start(browse: false); try await c.link.start(browse: false)
        try await c.link.join(nil, address: "127.0.0.1", port: p.link.port, code: p.link.pairing.renew(ttl: 120).digits); await c.link.syncNow(); return (p, c)
    }
    func testCallersShareOneConnectionAttempt() async throws {
        let (p, c) = try await linked(); defer { c.link.stop(); p.link.stop() }
        for _ in 0..<5 {
            c.link.client.disconnect(); let was = c.link.client.attempts
            let ids = try await withThrowingTaskGroup(of: ObjectIdentifier.self) { g in for _ in 0..<24 { g.addTask { ObjectIdentifier(try await c.link.client.link()) } }; return try await g.reduce(into: Set<ObjectIdentifier>()) { $0.insert($1) } }
            XCTAssertEqual(ids.count, 1); XCTAssertEqual(c.link.client.attempts, was + 1)
        }
    }
    func testSharedAttemptFailsForAllAndIsForgotten() async throws {
        let (p, c) = try await linked(); defer { c.link.stop() }; p.link.stop(); c.link.stop(); c.link.fleet.edit { f in for i in f.devices.indices { f.devices[i].addresses = ["127.0.0.1"] } }; let was = c.link.client.attempts
        let failed = await withTaskGroup(of: Bool.self) { g in for _ in 0..<12 { g.addTask { do { _ = try await c.link.client.ask(LinkMessage("hello"), timeout: 2); return false } catch { return true } } }; return await g.reduce(into: 0) { $0 += $1 ? 1 : 0 } }
        XCTAssertEqual(failed, 12); XCTAssertLessThan(c.link.client.attempts - was, 12, "callers shared attempts")
        let again = c.link.client.attempts; do { _ = try await c.link.client.link(); XCTFail() } catch {}; XCTAssertEqual(c.link.client.attempts, again + 1, "a failed attempt is not kept")
    }
    func testAnAttemptFromBeforeADisconnectIsNotUsed() async throws {
        let (p, c) = try await linked(); defer { c.link.stop(); p.link.stop() }
        for _ in 0..<10 {
            c.link.client.disconnect(); let t = Task { try await c.link.client.link() }; await Task.yield(); c.link.client.disconnect()
            _ = try? await t.value; let r = try await c.link.client.ask(LinkMessage("digest")); XCTAssertEqual(r.op, "ok", "the next attempt works")
        }
    }

    func testDeskEditsDuringASyncAreNotForgotten() async throws {
        let (p, c) = try await linked(); defer { c.link.stop(); p.link.stop() }
        for r in 0..<6 {
            await withTaskGroup(of: Void.self) { g in
                g.addTask { for n in 0..<60 { try? c.store.desk.put(TaskItem(id: "r\(r)-\(n)", title: "\(n)")); try? await Task.sleep(nanoseconds: 1_500_000) } }
                g.addTask { for _ in 0..<12 { await c.link.syncNow() } }
            }
            for _ in 0..<3 { await c.link.syncNow() }
            let here = Set(c.store.desk.all(TaskItem.self).map(\.id)), there = Set(p.store.desk.all(TaskItem.self).map(\.id)); XCTAssertEqual(here.subtracting(there), [], "round \(r)")
        }
    }

    // MARK: Search
    func testVectorModelIsReadSafely() throws {
        let x = try SearchIndex(tempDir().appendingPathComponent("s.sqlite")), n = Note(path: "a.md", text: "words", sha: "1", modified: Date()), t = Tally()
        onThreads(6) { i in for k in 0..<100 { switch i { case 0: x.loadVectors(model: "model-with-a-long-name-\(k % 2)"); case 1: try? x.store([(n, [1, 0])], model: "another-model-with-a-long-name"); default: let m = x.vectorModel; if !m.isEmpty, !m.contains("with-a-long-name") { t.add("torn") }; _ = x.vectorCount } } }
        XCTAssertEqual(t["torn"], 0); x.loadVectors(model: "m"); XCTAssertEqual(x.vectorModel, "m")
    }
}
