import XCTest
import SwiftUI
import NuzevaLibrary
import NuzevaBrief
import NuzevaConnect
import NuzevaYTT
@testable import NuzevaPortability
@preconcurrency @testable import NuzevaUI

/// Every file below a folder with its hash, by relative path, also when the folder is reached through /private.
private func tree(_ root: URL) -> [String: String] {
    var o: [String: String] = [:]; guard let w = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.producesRelativePathURLs]) else { return o }
    while let u = w.nextObject() as? URL { if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { o[u.relativePath] = try! Hash.file(u) } }
    return o
}

/// Two made-up Macs with everything a real one has: identity, pairing, linked Macs, passcode, settings, notes and desk data.
final class PortabilityTests: XCTestCase {
    /// Values that must never be in a bundle. All are invented.
    static let macA = "Test Studio Seven", macB = "Test Notebook Nine", linked = "KitchenMini", secretWords = "xylophone lantern"
    static let privateKey = Data("words standing in for a link key".utf8).base64EncodedString(), passHash = String(repeating: "ab12", count: 16)

    final class Mac: @unchecked Sendable {
        let paths: AppPaths, store: DataStore, name: String; var role = "standalone", unlocked = false, prefsWritable = true
        init(_ name: String, starter: Bool = false) throws {
            let h = tempDir("mac"); self.name = name; paths = AppPaths(home: h.appendingPathComponent("home"))
            store = try DataStore.create(paths: paths, dataFolder: h.appendingPathComponent("Nuzeva"), device: name, starter: starter)
            NuzevaTests.put(name, paths.file("name"))
            NuzevaTests.put("{\"nodeID\":\"node-\(name.hashValue)\",\"privateKey\":\"\(PortabilityTests.privateKey)\"}", paths.file("identity.json")); NuzevaTests.put("{\"code\":\"481516\"}", paths.file("pairing.json"))
            NuzevaTests.put("{\"salt\":\"c2FsdHNhbHRzYWx0c2FsdA==\",\"hash\":\"\(PortabilityTests.passHash)\"}", paths.file("passcode.json"))
            NuzevaTests.put("{\"devices\":[{\"id\":\"n1\",\"info\":{\"name\":\"\(name)\"}},{\"id\":\"n2\",\"info\":{\"name\":\"\(PortabilityTests.linked)\"}}]}", paths.file("fleet.json")); NuzevaTests.put("10.9.8.7", paths.file("primary-address"))
            try SafeFile.save(LocalPrefs(), to: paths.file("ui.json"))
        }
        var prefs: LocalPrefs { get { try! Coding.decoder.decode(LocalPrefs.self, from: Data(contentsOf: paths.file("ui.json"))) } set { try! SafeFile.save(newValue, to: paths.file("ui.json")) } }
        var context: PortabilityContext { PortabilityContext(store: store, home: paths.home, prefs: try! JSON.from(prefs), prefsWritable: prefsWritable, role: role, secretsUnlocked: unlocked, marks: MachineMarks.read(home: paths.home, names: [name], roots: [paths.home, store.dataURL, store.vault.root], user: "sam"), tabs: ["HUD", "BRAIN", "SETTINGS"], models: ["org/here"], browsers: ["safari"], build: "27") }
        var port: Portability { let f = paths.file("ui.json"); return Portability(context) { try SafeFile.write($0, to: f) } }
        func note(_ rel: String, _ text: String, age: Double = 0) throws { try store.vault.save(Data(text.utf8), to: rel, expected: store.vault.shaOnDisk(rel)); if age != 0 { try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: store.vault.url(rel).path) } }
        func text(_ rel: String) -> String? { try? store.vault.text(rel) }
        var live: [String: JSON] { Dictionary(uniqueKeysWithValues: store.desk.everything().filter { !$0.deleted }.map { ($0.kind + "/" + $0.id, $0.body) }) }
        var vaultHash: [String: String] { tree(store.vault.root) }
        /// The files that make this Mac this Mac.
        var own: [String: String] { tree(paths.home).filter { ["name", "identity.json", "pairing.json", "passcode.json", "fleet.json", "primary-address", "store.json"].contains($0.key) } }
    }
    func record(_ m: Mac, _ kind: String, _ id: String, _ body: [String: JSON], _ updated: Date, deleted: Bool = false) throws { try m.store.desk.merge([DeskRecord(id: id, kind: kind, body: .object(body.merging(["id": .string(id)]) { a, _ in a }), updated: updated, device: m.name, deleted: deleted)]) }
    func file(_ n: String = "x") -> URL { tempDir("bundle").appendingPathComponent("\(n).nuzevabundle") }
    func bundle(_ m: Mac, _ change: (inout ExportScope) -> Void = { _ in }) throws -> OpenBundle { var s = ExportScope(); change(&s); let u = file(); _ = try m.port.export(s, to: u); return try OpenBundle(u) }
    func all(_ b: OpenBundle) -> Set<String> { Set(Portability.categories(b)) }
    func row(_ p: ImportPlan, _ id: String) -> PlanRow { p.rows.first { $0.id == id } ?? PlanRow(id: "missing", label: "") }

    /// Mac A as someone would leave it after months of use.
    func full() throws -> Mac {
        let a = try Mac(Self.macA), d = a.store.desk, old = Date().addingTimeInterval(-86_400)
        var p = LocalPrefs(); p.theme = "slate"; p.themeSystemMoved = true; p.textScale = 1.15; p.projection = "orthographic"; p.hiddenPanels = ["news"]; p.panelHeights = ["a": 220]; p.lastTab = "BRAIN"; p.answerModel = "org/elsewhere"; p.searchModel = "org/here"; p.hotkey = false; p.youtubeAuthMode = "file"; p.youtubeAuthFile = "/Users/someone/Downloads/cookies.txt"; a.prefs = p
        try d.put([TaskItem(id: "t1", title: "Water the plants"), TaskItem(id: "t2", title: "Notes from the walk")]); try d.put(FeedSource(id: "f1", name: "Hill news", url: "https://hill.test/rss")); try d.put(Topic(id: "rivers", name: "Rivers", weight: 9)); try d.put(Holding(id: "h1", symbol: "AAPL", quantity: 3))
        try d.put(YTTSource(scope: "channel", key: "@demo", title: "Demo", url: "https://www.youtube.com/@demo")); try d.put(BriefFeedback(id: "bf1", aspect: .sources, verdict: .down, note: "Fewer repeats")); try d.put(BriefGuidance(text: "Keep it short")); try d.put(ConnectionRule(name: "Water", type: .customLens, priority: 70, minStrength: 0.5, text: "Look for water")); var auto = Automation(id: "auto1", name: "Rain", action: .refreshNews); auto.lastNote = "Read /Users/someone/x on \(Self.macA)"; try d.put(auto); var who = DeskPrefs(); who.displayName = "sam"; try d.put(who); try record(a, "link", "/Users/someone/gone", [:], old, deleted: true)
        try d.put(Notice(title: "Passing", body: "", level: "info", link: ""))
        try d.put(Insight(title: "Open link", conclusion: "Both mention rivers", relation: Relation.allCases[0], confidence: 0.8, items: [.init(id: "10 Projects/River.md", kind: .note, title: "River")], evidence: [], origin: "rules"))
        try d.put(Insight(title: "Shut link", conclusion: Self.secretWords, relation: Relation.allCases[0], confidence: 0.9, items: [.init(id: "20 Areas/Plan.md", kind: .note, title: "Plan")], evidence: [], origin: "rules"))
        try d.put(ChatLog(id: "c1", title: "About the plan", turns: [ChatTurn(role: "assistant", text: Self.secretWords, sources: [SourceRef(n: 1, kind: "note", title: "Plan", ref: "20 Areas/Plan.md", detail: "", text: Self.secretWords)])])); try d.put(ChatLog(id: "c2", title: "About rain", turns: [ChatTurn(role: "user", text: "Will it rain?")]))
        try d.put(SavedLink(id: "l1", url: "https://gone.test", title: "Deleted words here")); try d.delete(SavedLink.self, "l1")
        try a.note("10 Projects/River.md", "---\nid: 01RIVER\ntitle: River\nupdated: 2026-12-01T10:00:00Z\n---\n\nLevels rise. ![[chart.png]]\n", age: 5000)
        try a.note("20 Areas/Plan.md", "---\ntitle: Plan\nprivacy: secret\n---\n\(Self.secretWords)\n", age: 5000)
        try a.note("30 Resources/Setup.md", "Sam wrote this. Web: https://example.com/Users/guide and ~/Documents\n", age: 5000)
        try a.store.vault.save(Data((0..<9000).map { UInt8($0 % 251) }), to: "Attachments/chart.png", expected: nil)
        try OwnArticles.write([PortableArticle(wid: 7, title: "Otter", url: "https://en.wikipedia.org/wiki/Otter", abstract: "A mammal", text: "Otters swim.")], to: a.context.ownWiki, replacing: false)
        try SafeFile.save(YTTQueueFile(), to: a.store.dataURL.appendingPathComponent(YTTQueueFile.name)); _ = old; return a
    }

    // MARK: What is in the file

    func testNothingAboutTheMacIsInTheBundle() throws {
        let a = try full(); a.unlocked = true; let u = file(); var s = ExportScope(); s.attachments = true; s.secretNotes = true; s.history = true; s.wikiArticles = true; s.desk = Set(DeskGroup.allCases)
        let r = try a.port.export(s, to: u); XCTAssertEqual(r.sha256, try Hash.file(u))
        // Read with the system's own tool, so this does not depend on Nuzeva's reader.
        let out = tempDir("unzipped"), t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); t.arguments = ["-q", u.path, "-d", out.path]; try t.run(); t.waitUntilExit(); XCTAssertEqual(t.terminationStatus, 0)
        let v = Process(); v.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); v.arguments = ["-x", "-k", u.path, tempDir("ditto").path]; try v.run(); v.waitUntilExit(); XCTAssertEqual(v.terminationStatus, 0)
        let bad = [Self.macA, Self.linked, Self.linked.lowercased(), "Test-Studio-Seven", "/Users/someone", "/Volumes/", a.paths.home.path, a.store.dataURL.path, a.store.vault.root.path, "cookies.txt", "youtubeAuthFile", Self.privateKey, Self.passHash, "481516", "10.9.8.7", "volumeUUID", "nuzeva-tests", "BEGIN PRIVATE", "MIIabc", "Deleted words here", NSUserName() + "/", "lastNote\":\"/"]
        var files = 0
        for (p, _) in tree(out) { files += 1; let d = try Data(contentsOf: out.appendingPathComponent(p)); for b in bad { XCTAssertNil(d.range(of: Data(b.utf8)), "\(b) in \(p)"); XCTAssertFalse(p.contains(b), "\(b) in the name \(p)") } }
        let raw = try Data(contentsOf: u); for b in bad { XCTAssertNil(raw.range(of: Data(b.utf8)), "\(b) in the raw file") }
        XCTAssertGreaterThan(files, 25)
        for n in ["store.json", "identity.json", "passcode.json", "pairing.json", "fleet.json", "ytt-queue.json", "sync.json", "ledger.json"] { XCTAssertFalse(tree(out).keys.contains { $0.hasSuffix(n) }, n) }
        for (p, _) in tree(out) where p.hasPrefix("desk/") { for r in try JSON.parse(Data(contentsOf: out.appendingPathComponent(p))).array { XCTAssertEqual(r["device"]?.string, "export"); XCTAssertEqual(r["rev"]?.int, 0) } }
        // Notes and attachments are the same bytes as in the vault. A web address and a folder below ~ say nothing about this Mac.
        XCTAssertEqual(tree(out.appendingPathComponent("vault")), a.vaultHash); XCTAssertTrue(r.notes.contains { $0.contains("1 record of a deleted item left out") }, "\(r.notes)")
        let j = try JSON.parse(Data(contentsOf: out.appendingPathComponent("settings/appearance.json"))); XCTAssertEqual(j["youtubeAuthMode"]?.string, "none"); XCTAssertNil(j["youtubeAuthFile"]); XCTAssertEqual(j["theme"]?.string, "slate")
        let m = try JSON.parse(Data(contentsOf: out.appendingPathComponent("manifest.json"))); XCTAssertEqual(m["app"]?["version"]?.string, Nuzeva.version); XCTAssertEqual(m["schemaVersion"]?.int, 1); XCTAssertTrue(m["createdAt"]?.string?.hasSuffix("Z") ?? false); XCTAssertEqual(m["exportedFrom"]?.object.count, 1)
    }

    func testWhatCountsAsPrivate() {
        let s = PrivacyScrubber(MachineMarks(names: ["Pat\u{2019}s MacBook Air", "Office", "MacBook Pro"], roots: ["/tmp/nz-home", "/Volumes/My Disk/Nuzeva"], forbidden: ["TOPSECRETVALUE12"], user: "pat"))
        for (t, k) in [("On Pat's MacBook Air", PrivateKind.macName), ("ping PATS-MACBOOK-AIR.local", .macName), ("Office is up", .macName), ("file:///Users/pat/a", .path), ("in /private/tmp/nz-home/x", .path), ("'/Volumes/My Disk/b'", .path), ("/Volumes/T7", .path), ("see /Users/other/b.txt", .path), ("/var/folders/ab/c", .path), ("log in as pat", .account), ("x TOPSECRETVALUE12", .link), ("token gh" + "p_" + String(repeating: "a1", count: 18), .key), ("-----BEGIN " + "PRIVATE KEY-----\nMIIabc", .key)] { XCTAssertNotNil(s.find("one\n" + t)[k], t); XCTAssertEqual(s.find("one\ntwo\n" + t)[k], 3, t) }
        for t in ["The office is shut", "A MacBook Pro", "a/Users/b", "https://example.com/Users/x", "Pat was here", "patio", "~/Documents", "the /Users folder", "10 Projects/River.md"] { XCTAssertEqual(s.find(t), [:], t) }
        XCTAssertEqual(PrivacyScrubber(MachineMarks(user: "admin")).find("the admin page"), [:])
        XCTAssertEqual(s.find(Data([0, 255] + "Office".utf8 + [0])), [.macName]); XCTAssertEqual(s.find(Data([0, 255] + "xOfficex".utf8)), []); XCTAssertEqual(s.find(Data([0, 255] + "x/Users/a".utf8)), [.path]); XCTAssertEqual(s.find(Data("In the office".utf8)), [])
    }

    /// Exports and expects a stop. Returns the error after checking that nothing at all was written and the vault is as it was.
    func stopped(_ a: Mac, _ line: UInt = #line, _ change: (inout ExportScope) -> Void = { _ in }) -> ExportBlocked? {
        var s = ExportScope(); change(&s); let u = file(), before = a.vaultHash, desk = a.live, temp = { Set(((try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("nuzeva-export-") }) }, had = temp(); var e: ExportBlocked?
        XCTAssertThrowsError(try a.port.export(s, to: u), line: line) { e = $0 as? ExportBlocked; XCTAssertNotNil(e, "\($0)", line: line) }
        XCTAssertFalse(fm.fileExists(atPath: u.path), line: line); XCTAssertEqual(try fm.contentsOfDirectory(atPath: u.deletingLastPathComponent().path), [], line: line); XCTAssertTrue(temp().subtracting(had).isEmpty, line: line); XCTAssertEqual(a.vaultHash, before, line: line); XCTAssertEqual(a.live, desk, line: line); return e
    }

    func testAMacNameOrPathInANoteStopsTheExport() throws {
        let a = try full(); try a.note("00 Inbox/Setup.md", "Fine\nI set up \(Self.macA) today\nin /Users/someone/Secret Plans\n"); try a.note("10 Projects/\(Self.linked) parts.md", "Fine\n"); try a.note("20 Areas/Disk.md", "On /Volumes/Backup/things as sam\n")
        let e = try XCTUnwrap(stopped(a)); XCTAssertEqual(e.items.map(\.text), ["00 Inbox/Setup.md: Mac name (line 2), file path (line 3)", "10 Projects/KitchenMini parts.md: Mac name (in the file name)", "20 Areas/Disk.md: account name (line 1), file path (line 1)"])
        XCTAssertEqual(e.localizedDescription, """
        Export stopped. No bundle was written. 3 items contain a Mac name, an account name, a private file path or a key.
        \u{2022} 00 Inbox/Setup.md: Mac name (line 2), file path (line 3)
        \u{2022} 10 Projects/KitchenMini parts.md: Mac name (in the file name)
        \u{2022} 20 Areas/Disk.md: account name (line 1), file path (line 1)
        Edit, rename or remove them, or untick their category, then export again.
        """)
        for s in [Self.macA, "/Users/", "someone", "/Volumes/", "Secret Plans"] { XCTAssertFalse(e.localizedDescription.contains(s), s) }
        // Without notes there is nothing to stop. With the notes put right the export runs.
        XCTAssertNoThrow(try bundle(a) { $0.notes = false }); try a.note("00 Inbox/Setup.md", "Fine\n"); try a.note("20 Areas/Disk.md", "Fine\n"); _ = try a.store.vault.moveToTrash("10 Projects/\(Self.linked) parts.md"); XCTAssertNoThrow(try bundle(a))
        // An earlier version still says it, so note history stops, and names the note.
        XCTAssertEqual(try XCTUnwrap(stopped(a) { $0.history = true }).items.map(\.name), ["Note history: 00 Inbox/Setup.md", "Note history: 20 Areas/Disk.md"])
        // A long list is cut in the message, never in the items.
        for i in 1...20 { try a.note("n\(i).md", "/Users/someone/\(i)\n") }; let many = try XCTUnwrap(stopped(a)); XCTAssertEqual(many.items.count, 20); XCTAssertTrue(many.localizedDescription.contains("and 8 more"))
    }

    func testAMacNameOrPathInAnyOtherItemStopsTheExport() throws {
        let a = try full(), d = a.store.desk
        try d.put(TaskItem(id: "bad", title: "Copy /Users/someone/list.txt")); try d.put(SavedLink(id: "bl", url: "https://x.test", title: "Printer", note: "next to \(Self.linked.lowercased())")); try d.put(ChatLog(id: "bc", title: "Disk", turns: [ChatTurn(role: "user", text: "What is in /Volumes/Backup/a?")]))
        XCTAssertEqual(Set(try XCTUnwrap(stopped(a)).items.map(\.text)), ["Tasks and events: \u{201C}Copy ~/someone/list.txt\u{201D}: file path (title)".replacingOccurrences(of: "~/someone", with: "~"), "Saved items: \u{201C}Printer\u{201D}: Mac name (note)", "Assistant chats: \u{201C}Disk\u{201D}: file path (turns)"])
        XCTAssertNoThrow(try bundle(a) { $0.desk.subtract([.tasks, .saved, .chats]) }, "a category that is not ticked does not stop the export")
        for (k, i) in [("task", "bad"), ("link", "bl"), ("chat", "bc")] { try record(a, k, i, [:], Date(), deleted: true) }; XCTAssertNoThrow(try bundle(a))
        // Attachments stop it too, by name, only when ticked.
        try a.store.vault.save(Data([0, 1, 2] + Self.macA.utf8), to: "Attachments/shot.png", expected: nil); XCTAssertNoThrow(try bundle(a)); XCTAssertEqual(try XCTUnwrap(stopped(a) { $0.attachments = true }).items.map(\.text), ["Attachments/shot.png: Mac name (inside the file)"])
        try OwnArticles.write([PortableArticle(wid: 8, title: "Shed", url: "", abstract: "", text: "Kept on \(Self.macA)")], to: a.context.ownWiki, replacing: false); XCTAssertEqual(try XCTUnwrap(stopped(a) { $0.wikiArticles = true }).items.map(\.text), ["Added Wikipedia articles: \u{201C}Shed\u{201D}: Mac name (text)"])
        // A secret note that stays on this Mac does not stop the export. One that is ticked does.
        try a.note("20 Areas/Plan.md", "---\nprivacy: secret\n---\n/Users/someone/plan\n"); XCTAssertNoThrow(try bundle(a)); a.unlocked = true; XCTAssertEqual(try XCTUnwrap(stopped(a) { $0.secretNotes = true }).items.map(\.name), ["20 Areas/Plan.md"])
        // Settings: a path is dropped, as the settings themselves never need it, and a Mac name stops.
        var p = a.prefs; p.panelHeights = [Self.linked: 3]; a.prefs = p; XCTAssertEqual(try XCTUnwrap(stopped(a)).items.map(\.text), ["Settings: Mac name (panelHeights)"])
    }

    func testKeyMaterialStopsTheExport() throws {
        let a = try full(); try a.note("00 Inbox/Pasted.md", "see \(Self.privateKey) here"); let e = try XCTUnwrap(stopped(a)); XCTAssertEqual(e.items.map(\.text), ["00 Inbox/Pasted.md: link key or passcode check (line 1)"]); XCTAssertFalse(e.localizedDescription.contains(Self.privateKey))
        try a.note("00 Inbox/Pasted.md", "one\n-----BEGIN " + "PRIVATE KEY-----\nMIIabc\n-----END " + "PRIVATE KEY-----\n\(Self.passHash)"); XCTAssertEqual(try XCTUnwrap(stopped(a)).items.map(\.text), ["00 Inbox/Pasted.md: private key or access key (line 2), link key or passcode check (line 5)"])
    }

    // MARK: From one Mac to another

    func testMergeCarriesEverythingAndLeavesTheOtherMacItself() async throws {
        let a = try full(), b = try Mac(Self.macB, starter: true); try b.note("00 Inbox/Mine.md", "Only here\n"); try b.store.desk.put(TaskItem(id: "tb", title: "B's own"))
        let own = b.own; XCTAssertEqual(own.count, 7); let x = try bundle(a) { $0.attachments = true; $0.history = true; $0.wikiArticles = true }
        // The preview writes nothing at all.
        let home = tree(b.paths.home), data = tree(b.store.dataURL), plan = try b.port.plan(x, .merge, only: all(x)); _ = try b.port.plan(x, .replace, only: all(x)); XCTAssertEqual(tree(b.paths.home), home); XCTAssertEqual(tree(b.store.dataURL), data)
        XCTAssertEqual(row(plan, "settings").update, 1); XCTAssertEqual(row(plan, "tasks").add, 2); XCTAssertEqual(row(plan, "articles").add, 1); XCTAssertEqual(row(plan, "attachments").add, 1); XCTAssertEqual(row(plan, "notes").remove, 0); XCTAssertTrue(plan.notices.contains { $0.contains("org/elsewhere") }); XCTAssertTrue(plan.notices.contains { $0.contains("1 secret note") })
        let r = try await b.port.apply(x, .merge, only: all(x)); XCTAssertEqual(r.state, .done); XCTAssertEqual(r.rows, plan.rows)
        XCTAssertEqual(b.own, own)
        let p = b.prefs; XCTAssertEqual([p.theme, p.projection, p.lastTab, p.searchModel, p.answerModel, p.youtubeAuthMode, p.youtubeAuthFile], ["slate", "orthographic", "BRAIN", "org/here", "", "none", ""]); XCTAssertEqual(p.textScale, 1.15); XCTAssertEqual(p.hiddenPanels, ["news"]); XCTAssertEqual(p.panelHeights, ["a": 220]); XCTAssertFalse(p.hotkey)
        for k in ["task/t1", "feed/f1", "topic/rivers", "holding/h1", "ytt-source/channel:@demo", "brief-feedback/bf1", "chat/c2"] { XCTAssertEqual(b.live[k], a.live[k], k) }
        XCTAssertNotNil(b.live["task/tb"]); XCTAssertEqual(b.live["brief-guidance/main"]?["text"]?.string, "Keep it short"); XCTAssertEqual(b.live.keys.filter { $0.hasPrefix("connection-rule/") }.count, 1)
        XCTAssertNil(b.live["chat/c1"]); XCTAssertEqual(b.live.filter { $0.key.hasPrefix("brain-insight/") }.values.map { $0["title"]?.string }, ["Open link"]); XCTAssertFalse(b.live.keys.contains { $0.hasPrefix("notice/") })
        XCTAssertEqual(Set(b.store.desk.everything().map(\.device)), [Self.macB])
        XCTAssertEqual(b.text("10 Projects/River.md"), a.text("10 Projects/River.md")); XCTAssertEqual(b.text("00 Inbox/Mine.md"), "Only here\n"); XCTAssertNil(b.text("20 Areas/Plan.md")); XCTAssertEqual(try b.store.vault.read("Attachments/chart.png"), try a.store.vault.read("Attachments/chart.png")); XCTAssertEqual(try OwnArticles.read(b.context.ownWiki).map(\.title), ["Otter"])
        // Dates travel too, so a second look finds nothing left to do.
        let again = try b.port.plan(x, .merge, only: all(x)); XCTAssertEqual(again.changes, 0, "\(again.rows)")
    }

    func testReplaceMakesTheTickedPartsMatch() async throws {
        let a = try full(), b = try Mac(Self.macB, starter: true); try b.note("00 Inbox/Mine.md", "Only here\n"); try b.note("20 Areas/Hidden.md", "---\nprivacy: secret\n---\nmine\n"); try b.store.desk.put(TaskItem(id: "tb", title: "B's own")); try b.store.desk.put(PriceAlert(id: "al", symbol: "X", above: true, price: 1))
        let own = b.own, x = try bundle(a), only = all(x).subtracting(["markets"]), plan = try b.port.plan(x, .replace, only: only); XCTAssertGreaterThan(plan.trashed, 0); XCTAssertEqual(row(plan, "tasks").remove, 1)
        _ = try await b.port.apply(x, .replace, only: only); XCTAssertEqual(b.own, own)
        XCTAssertEqual(b.live.keys.filter { $0.hasPrefix("task/") || $0.hasPrefix("feed/") || $0.hasPrefix("topic/") }.sorted(), ["feed/f1", "task/t1", "task/t2", "topic/rivers"])
        XCTAssertNotNil(b.live["alert/al"], "a category that was not ticked is untouched"); XCTAssertNil(b.live["holding/h1"])
        XCTAssertNil(b.text("00 Inbox/Mine.md")); XCTAssertTrue(tree(b.store.vault.trash).keys.contains { $0.hasSuffix("00 Inbox/Mine.md") }, "recoverable from the trash")
        XCTAssertEqual(b.text("20 Areas/Hidden.md"), "---\nprivacy: secret\n---\nmine\n", "secret notes the bundle left out are not treated as deleted")
        XCTAssertEqual(try b.store.vault.scan().keys.filter { $0 != "20 Areas/Hidden.md" }.sorted(), x.vaultPaths)
    }

    func testTheSameMacRecognisesItsOwnBundle() throws {
        let a = try full(), x = try bundle(a) { $0.attachments = true; $0.history = true; $0.wikiArticles = true }
        for m in ImportMode.allCases { let p = try a.port.plan(x, m, only: all(x).subtracting(["settings"])); XCTAssertEqual(p.changes, 0, "\(m) \(p.rows) \(p.notices)") }
    }

    // MARK: Rules

    func testDeskMergeRules() async throws {
        let a = try Mac(Self.macA), b = try Mac(Self.macB, starter: true), t = Date().addingTimeInterval(-10_000), at = { (s: Double) in t.addingTimeInterval(s) }
        func title(_ s: String) -> [String: JSON] { ["title": .string(s), "url": .string("https://x.test"), "note": .string(""), "at": .number(1)] }
        try record(a, "link", "newer", title("A"), at(100)); try record(b, "link", "newer", title("B"), at(0)); try record(a, "link", "older", title("A"), at(0)); try record(b, "link", "older", title("B"), at(100)); try record(a, "link", "tie", title("A"), at(50)); try record(b, "link", "tie", title("B"), at(50))
        try record(a, "link", "gone", title("A"), at(100), deleted: true); try record(b, "link", "gone", title("B"), at(0)); try record(a, "link", "oldgone", title("A"), at(0), deleted: true); try record(b, "link", "oldgone", title("B"), at(100)); try record(a, "link", "back", title("A"), at(100)); try record(b, "link", "back", title("B"), at(0), deleted: true); try record(a, "link", "stay", title("A"), at(0)); try record(b, "link", "stay", title("B"), at(100), deleted: true); try record(a, "link", "future", title("A"), Date().addingTimeInterval(9e6))
        // Starter items nobody touched on B lose to a real choice on A, also a deletion, although B's are younger.
        let feed = StarterDesk.feeds[0]; try record(a, "feed", feed.id, ["name": .string("Renamed"), "url": .string(feed.url), "enabled": .bool(false)], at(0)); try record(a, "feed", StarterDesk.feeds[1].id, [:], at(0), deleted: true); try record(a, "prefs", "main", ["displayName": .string("Sam")], at(0))
        let x = try bundle(a), p = try b.port.plan(x, .merge, only: all(x)), s = row(p, "saved"); XCTAssertEqual([s.inBundle, s.add, s.update, s.keep, s.remove], [6, 2, 1, 3, 1])
        _ = try await b.port.apply(x, .merge, only: all(x)); func now(_ k: String) -> String? { b.live["link/" + k]?["title"]?.string }
        XCTAssertEqual(["newer", "older", "tie", "gone", "oldgone", "back", "stay", "future"].map(now), ["A", "B", "B", nil, "B", "A", nil, "A"])
        XCTAssertLessThanOrEqual(b.store.desk.everything().map(\.updated).max()!, Date()); XCTAssertEqual(b.live["feed/" + feed.id]?["name"]?.string, "Renamed"); XCTAssertNil(b.live["feed/" + StarterDesk.feeds[1].id]); XCTAssertEqual(b.live["prefs/main"]?["displayName"]?.string, "Sam")
    }

    func testRunStateStaysWithTheMac() async throws {
        let a = try Mac(Self.macA), b = try Mac(Self.macB), ran = Date().addingTimeInterval(-600)
        for (id, time) in [("brief", "09:00"), ("same", "08:00")] {
            var x = Automation(id: id, name: id, action: .writeBrief, mode: "clock", time: "08:00"); x.lastRun = ran; x.lastNote = "Wrote it"; x.seen = ["q1"]; try b.store.desk.put(x); usleep(2000)
            x.time = time; x.lastRun = nil; x.lastNote = ""; x.seen = []; try a.store.desk.put(x)
        }
        var once = Automation(id: "once", name: "Call", action: .reminder, mode: "once", onceAt: ran); once.lastRun = ran; try b.store.desk.put(once); usleep(2000); once.onceAt = Date().addingTimeInterval(9000); once.lastRun = nil; try a.store.desk.put(once)
        let was = b.live, x = try bundle(a), r = try await b.port.apply(x, .merge, only: all(x)), got = { b.store.desk.get(Automation.self, $0) }
        let s = r.rows.first { $0.id == "automations" }!; XCTAssertEqual([s.inBundle, s.add, s.update, s.same], [3, 0, 2, 1])
        XCTAssertEqual(got("brief")?.time, "09:00"); XCTAssertEqual(got("brief")?.seen, ["q1"]); XCTAssertEqual(got("brief")!.lastRun!.timeIntervalSince(ran), 0, accuracy: 0.01); XCTAssertNil(got("once")?.lastRun)
        var later = got("brief")!; later.seen = ["q1", "q2"]; try b.store.desk.put(later); _ = try await b.port.undo(r.id)
        XCTAssertEqual(got("brief")?.time, "08:00"); XCTAssertEqual(got("brief")?.seen, ["q1", "q2"]); XCTAssertEqual(b.live["automation/once"], was["automation/once"]); XCTAssertEqual(b.live["automation/same"], was["automation/same"])
    }

    func testNoteConflicts() async throws {
        let a = try Mac(Self.macA), b = try Mac(Self.macB); func h(_ d: String, _ t: String) -> String { "---\nupdated: \(d)\n---\n\(t)\n" }
        try a.note("n1.md", h("2026-12-05T10:00:00Z", "A new"), age: 9000); try b.note("n1.md", h("2026-12-01T10:00:00Z", "B old"), age: 10)
        try a.note("n2.md", h("2026-12-01T10:00:00Z", "A old"), age: 10); try b.note("n2.md", h("2026-12-05T10:00:00Z", "B new"), age: 9000)
        try a.note("n3.md", "A by file date\n", age: 100); try b.note("n3.md", "B by file date\n", age: 5000)
        let same = Date().addingTimeInterval(-7000); for (m, s) in [(a, "A tie\n"), (b, "B tie\n")] { try m.note("n4.md", s); try fm.setAttributes([.modificationDate: same], ofItemAtPath: m.store.vault.url("n4.md").path) }
        try a.note("n5.md", "---\nid: SAMEID\n---\nmoved\n"); try b.note("old name.md", "---\nid: SAMEID\n---\nmoved\n")
        let x = try bundle(a), p = try b.port.plan(x, .merge, only: ["notes"]), r = row(p, "notes"); XCTAssertEqual([r.add, r.update, r.keep, r.beside, r.remove, r.same], [1, 2, 1, 1, 0, 0]); XCTAssertTrue(p.notices.contains { $0.contains("possible duplicate") })
        _ = try await b.port.apply(x, .merge, only: ["notes"]); let copy = "n4 (imported \(Clock.day())).md"
        XCTAssertEqual(["n1.md", "n2.md", "n3.md", "n4.md", copy, "n5.md", "old name.md"].map { b.text($0)?.components(separatedBy: "\n").filter { !$0.isEmpty }.last }, ["A new", "B new", "A by file date", "B tie", "A tie", "moved", "moved"])
        let kept = { (n: String) in b.store.vault.history.entries(n).compactMap { b.store.vault.history.data($0.sha) }.map { String(decoding: $0, as: UTF8.self) } }
        XCTAssertTrue(kept("n1.md").contains(h("2026-12-01T10:00:00Z", "B old"))); XCTAssertTrue(kept("n2.md").contains(h("2026-12-01T10:00:00Z", "A old")))
        let again = try b.port.plan(x, .merge, only: ["notes"]); XCTAssertEqual(again.changes, 0, "\(again.rows)")
    }

    func testSecretNotes() async throws {
        let a = try full(); XCTAssertThrowsError(try bundle(a) { $0.secretNotes = true }) { XCTAssertEqual($0.localizedDescription, "Unlock secret notes before including them.") }
        let shut = try bundle(a) { $0.history = true; $0.attachments = true }; XCTAssertEqual(shut.manifest.counts.secretNotesExcluded, 1); XCTAssertEqual(shut.manifest.counts.recordsWithheld, 2); XCTAssertFalse(shut.vaultPaths.contains("20 Areas/Plan.md"))
        for p in shut.files.keys { XCTAssertNil(try shut.data(p).range(of: Data(Self.secretWords.utf8)), p); XCTAssertNil(try shut.data(p).range(of: Data("20 Areas/Plan".utf8)), p) }
        a.unlocked = true; let open = try bundle(a) { $0.secretNotes = true }; XCTAssertTrue(open.vaultPaths.contains("20 Areas/Plan.md")); XCTAssertEqual(open.manifest.counts.recordsWithheld, 0)
        // A note that is secret on B is not replaced by an open copy, in either mode.
        let b = try Mac(Self.macB), mine = "---\nprivacy: secret\n---\nB keeps this\n"; try b.note("10 Projects/River.md", mine, age: 90_000_000)
        for m in ImportMode.allCases { _ = try await b.port.apply(open, m, only: ["notes"]); XCTAssertEqual(b.text("10 Projects/River.md"), mine) }
        XCTAssertEqual(b.text("20 Areas/Plan.md"), a.text("20 Areas/Plan.md"))
        for odd in ["---\nprivacy: Secret\n---\nx", "---\nprivacy: \"secret\"\nnever closed"] { XCTAssertTrue(NoteFacts.isSecret(odd)) }; XCTAssertFalse(NoteFacts.isSecret("privacy: secret in the text"))
    }

    func testSettingsRules() throws {
        func apply(_ f: (inout LocalPrefs) -> Void, _ mine: (inout LocalPrefs) -> Void = { _ in }, raw: [String: JSON] = [:]) throws -> (LocalPrefs, [String]) {
            var t = LocalPrefs(), m = LocalPrefs(); t.themeSystemMoved = true; f(&t); mine(&m); var j = PortableSettings.portable(try JSON.from(t)).object; for (k, v) in raw { j[k] = v }
            let (r, n) = PortableSettings.apply(.object(j), over: try JSON.from(m), tabs: ["HUD"], models: ["m1"], browsers: ["safari"]); return (try r.decode(LocalPrefs.self), n)
        }
        XCTAssertEqual(try apply { $0.theme = "huddy" }.0.theme, "huddy"); XCTAssertEqual(try apply { $0.theme = "huddy"; $0.themeSystemMoved = false }.0.theme, "system"); XCTAssertEqual(try apply({ _ in }, raw: ["theme": .string("neon"), "textScale": .number(40), "lastTab": .string("NOPE"), "hotkey": .string("yes")]).0, { var p = LocalPrefs(); p.themeSystemMoved = false; return p }())
        XCTAssertEqual(try apply { $0.youtubeAuthMode = "browser"; $0.youtubeAuthBrowser = "safari" }.0.youtubeAuthBrowser, "safari"); XCTAssertEqual(try apply { $0.youtubeAuthMode = "browser"; $0.youtubeAuthBrowser = "arc" }.0.youtubeAuthMode, "none")
        // A cookies file chosen on this Mac stays, and a path in a bundle someone edited is ignored.
        let kept = try apply({ _ in }, { $0.youtubeAuthMode = "file"; $0.youtubeAuthFile = "/tmp/mine.txt" }, raw: ["youtubeAuthFile": .string("/tmp/theirs.txt"), "answerModel": .string("/Users/x/model")]).0; XCTAssertEqual([kept.youtubeAuthMode, kept.youtubeAuthFile, kept.answerModel], ["file", "/tmp/mine.txt", ""])
        // Settings that cannot be read are never written over.
        let a = try full(), b = try Mac(Self.macB); let x = try bundle(a); b.prefsWritable = false; let p = try b.port.plan(x, .replace, only: ["settings"]); XCTAssertEqual(p.changes, 0); XCTAssertNil(p.prefs)
    }

    func testAClientIsRefused() async throws {
        let a = try full(), b = try Mac(Self.macB), x = try bundle(a); b.role = "client"; let before = tree(b.store.dataURL)
        XCTAssertThrowsError(try b.port.plan(x, .merge, only: all(x))) { XCTAssertEqual($0.localizedDescription, "This Mac follows the Primary. Import on the Primary, or unlink this Mac first.") }
        do { _ = try await b.port.apply(x, .merge, only: all(x)); XCTFail("a client imported") } catch { XCTAssertTrue(error.localizedDescription.contains("follows the Primary")) }
        XCTAssertEqual(tree(b.store.dataURL), before); XCTAssertNoThrow(try bundle(b), "a client can still export")
    }

    // MARK: Undo

    func testUndoRestoresEverythingAfterMergeAndReplace() async throws {
        let a = try full()
        for mode in ImportMode.allCases {
            let b = try Mac(Self.macB, starter: true); try b.note("10 Projects/River.md", "---\nupdated: 2025-01-01T00:00:00Z\n---\nB's river\n", age: 99_000); try b.note("00 Inbox/Mine.md", "Only here\n", age: 500); try b.store.desk.put(TaskItem(id: "t1", title: "B's plants")); try b.store.desk.put(TaskItem(id: "tb", title: "B's own")); try b.store.vault.save(Data([9, 9, 9]), to: "Attachments/chart.png", expected: nil); try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-90_000)], ofItemAtPath: b.store.vault.url("Attachments/chart.png").path)
            try OwnArticles.write([PortableArticle(wid: 1, title: "Heron", url: "", abstract: "", text: "A bird")], to: b.context.ownWiki, replacing: false); try b.store.setKeepAttachments(false)
            let vault = b.vaultHash, desk = b.live, ui = try Data(contentsOf: b.paths.file("ui.json")), own = b.own, dates = try VaultListing(b.store.vault).items.map(\.modified.timeIntervalSince1970), x = try bundle(a) { $0.attachments = true; $0.history = true; $0.wikiArticles = true }
            let r = try await b.port.apply(x, mode, only: all(x)); XCTAssertNotEqual(b.vaultHash, vault); XCTAssertNotEqual(b.live, desk); XCTAssertNotEqual(try Data(contentsOf: b.paths.file("ui.json")), ui); XCTAssertTrue(b.store.config.keepAttachments)
            XCTAssertEqual(b.port.backups().map(\.id), [r.id]); XCTAssertEqual(Snapshots(dataFolder: b.store.dataURL).list().map(\.reason), ["before import"])
            // Something new made after the import is not part of it.
            try b.store.desk.put(TaskItem(id: "later", title: "After"))
            _ = try await b.port.undo(r.id); try b.store.desk.delete(TaskItem.self, "later")
            XCTAssertEqual(b.vaultHash, vault, "\(mode)"); XCTAssertEqual(b.live, desk, "\(mode)"); XCTAssertEqual(try Data(contentsOf: b.paths.file("ui.json")), ui); XCTAssertEqual(b.own, own); XCTAssertEqual(try OwnArticles.read(b.context.ownWiki).map(\.title), ["Heron"]); XCTAssertFalse(b.store.config.keepAttachments)
            for (x, y) in zip(try VaultListing(b.store.vault).items.map(\.modified.timeIntervalSince1970), dates) { XCTAssertEqual(x, y, accuracy: 0.01) }
            XCTAssertEqual(b.port.backups().first?.state, .undone); do { _ = try await b.port.undo(r.id); XCTFail("undone twice") } catch {}
            // The same bundle can be imported again after an undo and does the same work.
            let p = try b.port.plan(x, mode, only: all(x)); XCTAssertEqual(p.rows.filter { $0.id != "history" }, r.rows.filter { $0.id != "history" }, "\(mode)")
            let s = try await b.port.apply(x, mode, only: all(x)); XCTAssertEqual(b.text("10 Projects/River.md"), a.text("10 Projects/River.md")); try b.port.forget(s.id); XCTAssertEqual(b.port.backups().map(\.id), [r.id])
        }
    }

    func testAnImportThatFailsPutsEverythingBack() async throws {
        let a = try full(), b = try Mac(Self.macB, starter: true); try b.note("10 Projects/River.md", "B's river\n", age: 99_000); let vault = b.vaultHash, desk = b.live, x = try bundle(a), c = b.context
        let broken = ImportApplier(c: c) { _ in throw NuzevaError("disk trouble") }
        do { _ = try await broken.apply(x, .replace, only: all(x), now: Date()) { _ in }; XCTFail("no error") } catch { XCTAssertTrue(error.localizedDescription.contains("did not finish either"), error.localizedDescription) }
        // The settings file is still in trouble here, so the import stays open for Undo at the next start, which then works.
        let open = try XCTUnwrap(b.port.backups().first); XCTAssertEqual(open.state, .applying); _ = try await b.port.undo(open.id); XCTAssertEqual(b.vaultHash, vault); XCTAssertEqual(b.live, desk)
        let half = ImportApplier(c: c) { _ in }
        do { _ = try await half.apply(x, .replace, only: all(x), now: Date(), stopAfter: 2) { _ in }; XCTFail("no error") } catch { XCTAssertTrue(error.localizedDescription.contains("Everything was put back"), error.localizedDescription) }
        XCTAssertEqual(b.vaultHash, vault); XCTAssertEqual(b.live, desk); XCTAssertEqual(b.port.backups().map(\.state), [.undone, .undone])
        // A damaged backup is never used.
        let r = try await b.port.apply(x, .merge, only: all(x)); let f = b.store.dataURL.appendingPathComponent("snapshots/\(r.id)/vault/10 Projects/River.md"); try Data("changed".utf8).write(to: f); let after = b.vaultHash
        do { _ = try await b.port.undo(r.id); XCTFail("used a damaged backup") } catch { XCTAssertTrue(error.localizedDescription.contains("damaged")) }; XCTAssertEqual(b.vaultHash, after)
    }

    // MARK: Files that lie

    /// Writes a bundle by hand. Hashes are right unless the test changes them.
    func craft(_ files: [String: Data], schema: Int = 1, format: String = "nuzeva-bundle", list: [String]? = nil, change: (inout [String: JSON]) -> Void = { _ in }) throws -> URL {
        let l = (list ?? Array(files.keys)).sorted().map { Manifest.File(path: $0, bytes: Int64(files[$0]?.count ?? 0), sha256: Hash.sha256(files[$0] ?? Data()), updated: nil, modified: nil) }
        let m = Manifest(format: format, schemaVersion: schema, app: .init(name: "Nuzeva", version: "9", build: "9"), createdAt: "2026-12-26T00:00:00Z", exportedFrom: .init(role: "standalone"), scope: .init(settings: false, deskKinds: [], notes: true, secretNotes: false, attachments: false, noteHistory: false, wikiOwnArticles: false, tombstones: true), counts: .init(), files: l, contentSHA256: Manifest.content(l), excluded: [])
        var j = try JSON.from(m).object; change(&j); let u = file(), z = try ZipWriter(u); try z.add("manifest.json", data: try Coding.encoder.encode(JSON.object(j))); for (n, d) in files.sorted(by: { $0.key < $1.key }) { try z.add(n, data: d) }; try z.finish(); return u
    }
    func refused(_ u: URL, _ why: String, limits: BundleLimits = BundleLimits(), line: UInt = #line) { XCTAssertThrowsError(try OpenBundle(u, limits: limits), line: line) { XCTAssertTrue($0.localizedDescription.contains(why), $0.localizedDescription, line: line) } }

    func testDamagedAndHostileBundlesAreRefused() throws {
        let note = Data("hello\n".utf8), temp = { (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path))?.filter { $0.hasPrefix("nuzeva-import-") }.count ?? 0 }, before = temp()
        XCTAssertNoThrow(try OpenBundle(craft(["vault/a.md": note])))
        for n in ["../evil.md", "vault/../../evil.md", "/etc/evil", "vault/.git/config", "vault/a\\..\\b.md", "~/x", "vault//a.md", "vault/./a.md", "vault/a\u{0}b.md"] { refused(try craft([n: note]), "not allowed") }
        refused(try craft(["vault/a.md": note, "vault/A.md": note]), "not allowed")
        let junk = file(); try Data("not a zip at all, only words".utf8).write(to: junk); refused(junk, "not a Nuzeva bundle"); refused(URL(fileURLWithPath: "/nonexistent.nuzevabundle"), "not a Nuzeva bundle"); refused(try craft(["vault/a.md": note], format: "other"), "not a Nuzeva bundle"); let bare = file(), z = try ZipWriter(bare); try z.add("a.md", data: note); try z.finish(); refused(bare, "not a Nuzeva bundle")
        refused(try craft(["vault/a.md": note], schema: 2), "newer Nuzeva"); refused(try craft(["vault/a.md": note], schema: 0), "damaged"); refused(try craft(["vault/a.md": note]) { $0["files"] = .string("no") }, "damaged"); refused(try craft(["vault/a.md": note]) { $0["contentSHA256"] = .string("00") }, "damaged"); refused(try craft(["vault/a.md": note]) { $0["schemaVersion"] = .string("1") }, "damaged")
        refused(try craft(["vault/a.md": note, "vault/b.md": note], list: ["vault/a.md"]), "damaged"); refused(try craft(["vault/a.md": note], list: ["vault/a.md", "vault/b.md"]), "damaged")
        // A changed byte, a cut file, a symbolic link, a size that lies, and a file that unpacks into far more than it says.
        let ok = try Data(contentsOf: try craft(["vault/a.md": note])); func edited(_ f: (inout Data) -> Void) throws -> URL { var d = ok; f(&d); let u = file(); try d.write(to: u); return u }
        let body = ok.range(of: note)!.lowerBound, central = ok.range(of: Data([0x50, 0x4B, 1, 2]), options: .backwards)!.lowerBound
        refused(try edited { $0[body] ^= 1 }, "damaged"); refused(try edited { $0.removeLast(30) }, "damaged"); refused(try edited { $0[central + 41] = 0xA1 }, "not allowed"); refused(try edited { $0[central + 24] = 200 }, "damaged"); refused(try edited { $0[central + 8] |= 1 }, "damaged")
        let zeros = try craft(["vault/z.md": Data(count: 3_000_000)]); var small = BundleLimits(); small.totalBytes = 1_000_000; refused(zeros, "too large", limits: small); small = BundleLimits(); small.entries = 1; refused(zeros, "too large", limits: small); small = BundleLimits(); small.packedEntry = 1000; refused(zeros, "too large", limits: small)
        var lie = try Data(contentsOf: zeros); let c = lie.range(of: Data([0x50, 0x4B, 1, 2]), options: .backwards)!.lowerBound; lie[c + 24] = 10; lie[c + 25] = 0; lie[c + 26] = 0; let l = file(); try lie.write(to: l); refused(l, "damaged")
        XCTAssertEqual(temp(), before, "nothing is left in the temporary folder")
        // Desk files that are not what they say.
        let b = try Mac(Self.macB); for bad in ["{}", "[{\"id\":\"x\",\"kind\":\"task\",\"body\":{},\"updated\":1,\"device\":\"d\",\"deleted\":false,\"rev\":0}]"] { XCTAssertThrowsError(try b.port.plan(OpenBundle(craft(["desk/link.json": Data(bad.utf8)])), .merge, only: ["saved"])) }
        // A kind from a later version is skipped and named.
        let odd = try OpenBundle(craft(["desk/hologram.json": Data("[]".utf8), "future/x.bin": note])); XCTAssertEqual(Portability.categories(odd), ["notes"]); XCTAssertTrue(try b.port.plan(odd, .merge, only: ["notes"]).notices.contains { $0.contains("2 kinds") })
    }

    func testALinkedFolderIsNeverWrittenThrough() throws {
        let b = try Mac(Self.macB), out = tempDir("outside"); try fm.createSymbolicLink(at: b.store.vault.url("Linked"), withDestinationURL: out); let x = try OpenBundle(craft(["vault/Linked/a.md": Data("hi".utf8)]))
        XCTAssertThrowsError(try b.port.plan(x, .merge, only: ["notes"])) { XCTAssertTrue($0.localizedDescription.contains("linked folder")) }; XCTAssertEqual(tree(out), [:])
    }
    func testAHandMadeBundleCannotBringPathsIntoTheDesk() async throws {
        let b = try Mac(Self.macB), r = "[{\"id\":\"k\",\"kind\":\"link\",\"body\":{\"id\":\"k\",\"url\":\"file:///Users/other/x\",\"title\":\"t\",\"note\":\"\",\"at\":1},\"updated\":1,\"device\":\"Their Mac\",\"deleted\":false,\"rev\":7}]"
        let x = try OpenBundle(craft(["desk/link.json": Data(r.utf8)])); _ = try await b.port.apply(x, .merge, only: ["saved"]); XCTAssertEqual(b.live["link/k"]?["url"]?.string, "~/x"); XCTAssertEqual(b.store.desk.everything().map(\.device), [Self.macB])
    }
}

/// The same through the running engine: settings, search index and a linked Mac.
@MainActor final class PortabilityEngineTests: XCTestCase {
    var live: [Engine] = []
    override func tearDown() async throws { live.forEach { $0.stop() }; live = [] }
    func engine(_ n: String, starter: Bool = true) async throws -> Engine {
        let h = tempDir("e"), p = AppPaths(home: h.appendingPathComponent("home")), e = Engine(paths: p, headless: true, name: n, http: StubHTTP()); live.append(e)
        try await e.use(try DataStore.create(paths: p, dataFolder: h.appendingPathComponent("Nuzeva"), device: n, starter: starter), port: 0, browse: false, loops: false); await until("index") { !e.indexing }; return e
    }
    func until(_ w: String, _ s: Double = 20, _ f: @escaping @MainActor () -> Bool) async { let end = Date().addingTimeInterval(s); while Date() < end { if f() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }; XCTFail("timed out: \(w)") }

    func testImportAndUndoReachALinkedMac() async throws {
        let a = try await engine("Test Alpha One"), p = try await engine("Test Primary Two"), c = try await engine("Test Client Three", starter: false)
        for i in 1...30 { _ = try a.newNote("Import note \(i)", body: "Words \(i) from the first Mac\n") }; a.put(TaskItem(id: "imp", title: "Imported task")); a.local.theme = "light"; a.local.youtubeAuthMode = "file"; a.local.youtubeAuthFile = "/Users/someone/cookies.txt"
        let u = tempDir("b").appendingPathComponent("a.nuzevabundle"); _ = try a.portabilityService().export(ExportScope(), to: u); let b = try OpenBundle(u), only = Set(Portability.categories(b))
        p.showCode(); try await c.join(nil, address: "127.0.0.1", port: try XCTUnwrap(p.link).port, code: try XCTUnwrap(p.pairCode).digits); await until("joined") { !c.indexing && c.index.notes.count == p.index.notes.count }
        do { _ = try await c.importBundle(b, .merge, only: only); XCTFail("a client imported") } catch { XCTAssertTrue(error.localizedDescription.contains("follows the Primary")) }; XCTAssertThrowsError(try c.portabilityService().plan(b, .merge, only: only))
        let notes = Set(p.index.notes.keys), tasks = p.tasks, look = p.local, id = p.link?.me.id
        let r = try await p.importBundle(b, .merge, only: only); XCTAssertEqual(p.local.theme, "light"); XCTAssertEqual(p.local.youtubeAuthFile, ""); await until("indexed") { !p.indexing && p.index.notes.count == notes.count + 30 }; XCTAssertTrue(p.tasks.contains { $0.id == "imp" })
        await c.link?.syncNow(); await until("the client has it") { c.tasks.contains { $0.id == "imp" } && c.store?.vault.exists("00 Inbox/Import note 30.md") == true }; XCTAssertEqual(c.local.theme, LocalPrefs().theme)
        XCTAssertEqual(p.link?.me.id, id); XCTAssertEqual(p.fleet?.devices.count, 2)
        // More than half the vault goes at once. The person asked for it, so the client follows without being held back.
        try await p.undoImport(r.id); XCTAssertEqual(p.local, look); XCTAssertEqual(p.tasks, tasks); await until("index is back") { !p.indexing && Set(p.index.notes.keys) == notes }; XCTAssertEqual(p.link?.ledger.held.count, 0)
        await c.link?.syncNow(); await until("the client follows") { !c.tasks.contains { $0.id == "imp" } && c.store?.vault.exists("00 Inbox/Import note 30.md") == false }
    }

    func testUnreadableSettingsStayUntouched() async throws {
        let h = tempDir("bad"), p = AppPaths(home: h.appendingPathComponent("home")), a = try await engine("Test Alpha One"); a.local.theme = "dark"; let u = h.appendingPathComponent("a.nuzevabundle"); _ = try a.portabilityService().export(ExportScope(), to: u)
        put("{ not json", p.file("ui.json")); let e = Engine(paths: p, headless: true, name: "Test Beta Two", http: StubHTTP()); live.append(e); try await e.use(try DataStore.create(paths: p, dataFolder: h.appendingPathComponent("Nuzeva"), device: "Test Beta Two"), port: 0, browse: false, loops: false)
        let b = try OpenBundle(u), r = try await e.importBundle(b, .replace, only: Set(Portability.categories(b))); XCTAssertTrue(r.notices.contains { $0.contains("could not be read") }); XCTAssertEqual(try String(contentsOf: p.file("ui.json"), encoding: .utf8), "{ not json"); try await e.undoImport(r.id); XCTAssertEqual(try String(contentsOf: p.file("ui.json"), encoding: .utf8), "{ not json")
    }

    // MARK: The buttons in Settings, Data & Backup

    /// The vault and ui.json exactly as they are on disk.
    func disk(_ e: Engine) throws -> [String: String] { var t = tree(try XCTUnwrap(e.store).vault.root); t["ui.json"] = try Hash.file(e.paths.file("ui.json")); return t }
    /// A Mac to export from and a Mac to import on, and the bundle made with the Export buttons.
    func pair() async throws -> (from: Engine, to: Engine, bundle: URL) {
        let a = try await engine("Test Alpha One"), b = try await engine("Test Beta Two"); a.local.theme = "light"; b.local.theme = "dark"; b.local.textScale = 1.15
        _ = try a.newNote("From A", body: "Words\n"); a.put(TaskItem(id: "imp", title: "Imported task")); _ = try b.newNote("Only on B", body: "Kept\n"); b.put(TaskItem(id: "own", title: "B's own")); await until("indexed") { !a.indexing && !b.indexing }
        let u = tempDir("b").appendingPathComponent("a.nuzevabundle"), m = a.portability; m.askWhereToSave = { u }; m.startExport(); m.chooseAndExport(); await until("exported") { m.exported != nil }; return (a, b, u)
    }

    func testExportButtons() async throws {
        let e = try await engine("Test Alpha One"), m = e.portability, u = tempDir("b").appendingPathComponent("x.nuzevabundle"); let n = try e.newNote("Plain", body: "Words\n"); e.local.theme = "light"; let before = try disk(e)
        m.startExport(); XCTAssertTrue(m.exporting); await until("counted") { m.summary != nil }; XCTAssertEqual(m.summary?.notes, tree(e.store!.vault.root).count)
        // Cancel in the save panel.
        m.askWhereToSave = { nil }; m.chooseAndExport(); XCTAssertNil(m.busy); XCTAssertNil(m.exported); XCTAssertNil(m.last)
        m.askWhereToSave = { u }; m.chooseAndExport(); XCTAssertNotNil(m.busy); XCTAssertEqual(m.working, "Exporting"); await until("exported") { m.exported != nil }
        XCTAssertNil(m.busy); XCTAssertEqual(m.problem, ""); XCTAssertEqual(m.exported?.url, u); XCTAssertEqual(m.last?.name, "x.nuzevabundle"); XCTAssertNoThrow(try OpenBundle(u)); XCTAssertEqual(try disk(e), before)
        // A note that names this Mac: the sheet lists it, says nothing was written, and the last export stays what it was.
        let sha = try Hash.file(u), last = m.last, v = e.store!.vault, w = u.deletingLastPathComponent().appendingPathComponent("y.nuzevabundle"); try v.save(Data("Made on Test Alpha One\n".utf8), to: n, expected: v.shaOnDisk(n))
        m.startExport(); XCTAssertNil(m.exported); m.askWhereToSave = { w }; m.chooseAndExport(); await until("stopped") { m.busy == nil }
        XCTAssertEqual(m.blocked.map(\.text), ["\(n): Mac name (line 1)"]); XCTAssertTrue(m.problem.hasPrefix("Export stopped. No bundle was written. 1 item contains")); XCTAssertNil(m.exported); XCTAssertTrue(m.exporting); XCTAssertEqual(m.last, last); XCTAssertEqual(try fm.contentsOfDirectory(atPath: w.deletingLastPathComponent().path), ["x.nuzevabundle"])
        // Stopping never costs an older bundle with the same name.
        m.askWhereToSave = { u }; m.chooseAndExport(); await until("stopped again") { m.busy == nil }; XCTAssertEqual(try Hash.file(u), sha)
        try v.save(Data("Made here\n".utf8), to: n, expected: v.shaOnDisk(n)); m.askWhereToSave = { w }; m.chooseAndExport(); await until("exported") { m.exported != nil }; XCTAssertEqual(m.blocked, []); XCTAssertEqual(m.problem, ""); XCTAssertNoThrow(try OpenBundle(w))
    }

    func testImportButtonsMergeAndUndo() async throws {
        let (a, b, u) = try await pair(), m = b.portability, before = try disk(b), tasks = b.tasks, look = b.local
        m.askWhatToOpen = { nil }; m.chooseAndOpen(); XCTAssertNil(m.busy); XCTAssertNil(m.bundle)
        m.askWhatToOpen = { u }; m.chooseAndOpen(); XCTAssertEqual(m.working, "Checking the bundle"); await until("preview") { m.plan != nil }
        XCTAssertEqual(m.mode, .merge); XCTAssertEqual(m.picks, Set(Portability.categories(m.bundle!))); XCTAssertEqual(m.plan?.rows.first { $0.id == "tasks" }?.add, 1); XCTAssertEqual(try disk(b), before, "the preview writes nothing"); XCTAssertNil(m.newest)
        // Unticking a row and ticking it again plans again.
        m.picks.remove("tasks"); await until("without tasks") { m.plan?.rows.contains { $0.id == "tasks" } == false }; m.picks.insert("tasks"); await until("with tasks") { m.plan?.rows.contains { $0.id == "tasks" } == true }
        m.confirm(); XCTAssertFalse(m.sure); XCTAssertNotNil(m.busy); XCTAssertEqual(m.working, "Importing"); await until("imported") { m.busy == nil && m.newest?.state == .done }
        XCTAssertNil(m.bundle, "the sheet closes"); XCTAssertNil(m.plan); XCTAssertEqual(m.problem, ""); XCTAssertEqual(b.toast?.text, m.newest?.text); XCTAssertEqual(b.toast?.bad, false)
        var want = before; want["00 Inbox/From A.md"] = try disk(a)["00 Inbox/From A.md"]; var got = try disk(b); XCTAssertNotEqual(got["ui.json"], before["ui.json"]); got["ui.json"] = before["ui.json"]; XCTAssertEqual(got, want); XCTAssertEqual(b.local.theme, "light"); XCTAssertEqual(Set(b.tasks.map(\.id)), ["imp", "own"])
        let id = try XCTUnwrap(m.newest); m.undo(id); XCTAssertEqual(m.working, "Undoing the import"); m.undo(id); await until("undone") { m.busy == nil && m.newest?.state == .undone }
        XCTAssertEqual(try disk(b), before); XCTAssertEqual(b.tasks, tasks); XCTAssertEqual(b.local, look); XCTAssertEqual(b.toast?.bad, false); XCTAssertTrue(b.toast?.text.hasPrefix("The import was undone") ?? false); XCTAssertEqual(m.backups.count, 1)
        // It cannot be undone twice.
        m.undo(id); await until("refused") { m.busy == nil && b.toast?.bad == true }; XCTAssertEqual(b.toast?.text, "This import was already undone."); XCTAssertEqual(try disk(b), before)
        m.forget(id); await until("deleted") { m.backups.isEmpty }
    }

    func testImportButtonsReplaceAndUndo() async throws {
        let (a, b, u) = try await pair(), m = b.portability, before = try disk(b), tasks = b.tasks, look = b.local
        m.askWhatToOpen = { u }; m.chooseAndOpen(); await until("preview") { m.plan != nil }; m.mode = .replace; await until("replace preview") { m.plan?.mode == .replace }; XCTAssertEqual(m.plan?.trashed, 1)
        // Replace asks first, and nothing happens until the answer. Cancel closes the sheet.
        m.confirm(); XCTAssertTrue(m.sure); XCTAssertNil(m.busy); XCTAssertEqual(try disk(b), before); m.close(); XCTAssertNil(m.bundle); XCTAssertFalse(m.sure); XCTAssertEqual(try disk(b), before)
        m.chooseAndOpen(); await until("preview") { m.plan != nil }; XCTAssertEqual(m.mode, .merge); m.mode = .replace; await until("replace preview") { m.plan?.mode == .replace }; m.confirm(); XCTAssertTrue(m.sure)
        m.apply(); await until("replaced") { m.busy == nil && m.newest?.state == .done }; XCTAssertEqual(m.newest?.mode, .replace); XCTAssertNil(m.bundle); XCTAssertFalse(m.sure)
        XCTAssertEqual(tree(b.store!.vault.root), tree(a.store!.vault.root)); XCTAssertEqual(b.tasks.map(\.id), ["imp"]); XCTAssertEqual(b.local.theme, "light"); XCTAssertEqual(b.local.textScale, a.local.textScale)
        m.undo(try XCTUnwrap(m.newest)); await until("undone") { m.busy == nil && m.newest?.state == .undone }; XCTAssertEqual(try disk(b), before); XCTAssertEqual(b.tasks, tasks); XCTAssertEqual(b.local, look)
    }

    func testImportButtonsShowErrors() async throws {
        let (_, b, u) = try await pair(), m = b.portability, before = try disk(b), broken = u.deletingLastPathComponent().appendingPathComponent("broken.nuzevabundle"); put("not a bundle", broken)
        m.askWhatToOpen = { broken }; m.chooseAndOpen(); await until("refused") { m.busy == nil && b.toast?.bad == true }; XCTAssertEqual(b.toast?.text, "This file is not a Nuzeva bundle."); XCTAssertNil(m.bundle)
        // The vault goes away after the preview: the sheet stays open with the reason, and nothing changed.
        m.askWhatToOpen = { u }; m.chooseAndOpen(); await until("preview") { m.plan != nil }; let v = b.store!.vault.root, away = v.deletingLastPathComponent().appendingPathComponent("away"); try fm.moveItem(at: v, to: away)
        m.confirm(); await until("failed") { m.busy == nil }; XCTAssertFalse(m.problem.isEmpty); XCTAssertNotNil(m.bundle); XCTAssertNil(m.newest); if fm.fileExists(atPath: v.path) { try fm.removeItem(at: v) }; try fm.moveItem(at: away, to: v); XCTAssertEqual(try disk(b), before)
    }

    /// Presses a real button in a real window, the way VoiceOver does. Returns false when there is none, or it is off.
    func press(_ title: String, in w: NSWindow) -> Bool {
        w.contentView?.layoutSubtreeIfNeeded(); var seen = Set<ObjectIdentifier>()
        // SwiftUI's nodes answer these messages without declaring the protocol.
        func ask(_ o: NSObject, _ s: String) -> Any? { let s = NSSelectorFromString(s); return o.responds(to: s) ? o.perform(s)?.takeUnretainedValue() : nil }
        func find(_ x: Any) -> NSObject? {
            guard let o = x as? NSObject, seen.insert(ObjectIdentifier(o)).inserted else { return nil }
            if ask(o, "accessibilityRole") as? String == "AXButton", [ask(o, "accessibilityLabel"), ask(o, "accessibilityTitle")].contains(where: { $0 as? String == title }) { return o }
            for c in ask(o, "accessibilityChildren") as? [Any] ?? [] { if let f = find(c) { return f } }; return nil
        }
        guard let b = w.contentView.flatMap(find) else { return false }
        typealias Yes = @convention(c) (NSObject, Selector) -> Bool; func yes(_ s: String) -> Bool { let s = NSSelectorFromString(s); return b.responds(to: s) && unsafeBitCast(b.method(for: s), to: Yes.self)(b, s) }
        return yes("isAccessibilityEnabled") && yes("accessibilityPerformPress")
    }
    func window(_ v: some View, _ e: Engine) -> NSWindow {
        let on = NSSelectorFromString("accessibilitySetValue:forAttribute:"), app = NSApplication.shared
        // SwiftUI builds the tree VoiceOver uses only once something says it is there.
        if app.responds(to: on) { _ = app.perform(on, with: true, with: "AXEnhancedUserInterface") }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 900), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: v.environmentObject(e).environmentObject(Nav())); w.contentView?.layoutSubtreeIfNeeded(); return w
    }

    func testTheRealButtonsAreWired() async throws {
        let (_, b, u) = try await pair(), m = b.portability, panel = window(DataBackupPanel(m: m), b), before = try disk(b); defer { panel.close() }
        m.askWhatToOpen = { u }; await until("the Import button") { self.press("Import\u{2026}", in: panel) }; await until("preview") { m.plan != nil }
        let sheet = window(ImportSheet(m: m), b); defer { sheet.close() }
        await until("the sheet's Import button") { self.press("Import", in: sheet) }; await until("imported") { m.busy == nil && m.newest?.state == .done }; XCTAssertNotEqual(try disk(b), before)
        await until("the Undo Import button") { self.press("Undo Import", in: panel) }; await until("undone") { m.busy == nil && m.newest?.state == .undone }; XCTAssertEqual(try disk(b), before); XCTAssertFalse(press("Undo Import", in: panel))
        let w = u.deletingLastPathComponent().appendingPathComponent("b.nuzevabundle"); m.askWhereToSave = { w }; await until("the Export button") { self.press("Export\u{2026}", in: panel) }; XCTAssertTrue(m.exporting)
        let form = window(ExportSheet(m: m), b); defer { form.close() }; await until("the sheet's Export button") { self.press("Export\u{2026}", in: form) }; await until("exported") { m.exported != nil }; XCTAssertNoThrow(try OpenBundle(w))
        await until("the Done button") { self.press("Done", in: form) }; XCTAssertFalse(m.exporting)
        // Replace, from the mode switch to Undo.
        await until("the Import button") { self.press("Import\u{2026}", in: panel) }; await until("preview") { m.plan != nil }; await until("the mode switch") { self.press("Replace", in: sheet) }; await until("replace preview") { m.plan?.mode == .replace }
        await until("the Replace button") { self.press("Replace\u{2026}", in: sheet) }; XCTAssertTrue(m.sure); XCTAssertEqual(try disk(b), before); m.apply(); await until("replaced") { m.busy == nil && m.newest?.state == .done }; XCTAssertNotEqual(try disk(b), before)
        await until("the Undo Import button") { self.press("Undo Import", in: panel) }; await until("undone") { m.busy == nil && m.newest?.state == .undone }; XCTAssertEqual(try disk(b), before)
        // A stopped export shows its list, and Cancel closes the sheet.
        _ = try b.newNote("Named", body: "On Test Beta Two\n"); await until("the Export button") { self.press("Export\u{2026}", in: panel) }; m.askWhereToSave = { w.deletingLastPathComponent().appendingPathComponent("c.nuzevabundle") }; await until("the sheet's Export button") { self.press("Export\u{2026}", in: form) }; await until("stopped") { !m.blocked.isEmpty && m.busy == nil }
        let held = NSPasteboard.general.string(forType: .string); defer { if let held { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(held, forType: .string) } }
        await until("the Copy list button") { self.press("Copy list", in: form) }; XCTAssertEqual(NSPasteboard.general.string(forType: .string), m.blocked[0].text); XCTAssertTrue(m.blocked[0].text.hasPrefix("00 Inbox/Named.md: Mac name (line ")); await until("the Cancel button") { self.press("Cancel", in: form) }; XCTAssertFalse(m.exporting); XCTAssertFalse(fm.fileExists(atPath: w.deletingLastPathComponent().appendingPathComponent("c.nuzevabundle").path))
    }
}
