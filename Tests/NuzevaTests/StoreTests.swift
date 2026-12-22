import XCTest
import NuzevaAdopt

final class StoreTests: XCTestCase {
    func testSafePaths() {
        for bad in ["../x.md", "/etc/passwd", "a/../../b", "", "a/./b", "a//b"] { XCTAssertFalse(VaultRules.safe(bad), bad) }
        XCTAssertTrue(VaultRules.safe("10 Projects/Näme.md"))
        XCTAssertFalse(VaultRules.fileName("a/b:c").contains("/"))
    }
    func testSaveKeepsBothAndVersions() throws {
        let s = try makeStore(), p = "00 Inbox/A.md"
        guard case .saved(let one) = try s.save("one", to: p, expected: nil) else { return XCTFail() }
        guard case .saved(let two) = try s.save("two", to: p, expected: one) else { return XCTFail() }
        XCTAssertEqual(try s.vault.text(p), "two")
        // Someone else changed it: my text goes beside theirs.
        try Data("three".utf8).write(to: s.vault.url(p))
        guard case .keptBoth(let copy) = try s.save("mine", to: p, expected: two) else { return XCTFail("should keep both") }
        XCTAssertEqual(try s.vault.text(p), "three"); XCTAssertEqual(try s.vault.text(copy), "mine")
        let v = s.vault.history.entries(p); XCTAssertFalse(v.isEmpty); XCTAssertTrue(v.contains { s.vault.history.data($0.sha) == Data("one".utf8) })
    }
    func testDeleteGoesToTrashAndRename() throws {
        let s = try makeStore(); _ = try s.save("x", to: "00 Inbox/B.md", expected: nil)
        let t = try XCTUnwrap(s.vault.moveToTrash("00 Inbox/B.md")); XCTAssertEqual(try String(contentsOf: t, encoding: .utf8), "x"); XCTAssertFalse(s.vault.exists("00 Inbox/B.md"))
        _ = try s.save("y", to: "00 Inbox/C.md", expected: nil); _ = try s.save("z", to: "00 Inbox/D.md", expected: nil)
        XCTAssertThrowsError(try s.vault.rename("00 Inbox/C.md", to: "00 Inbox/D.md")); try s.vault.rename("00 Inbox/C.md", to: "10 Projects/C.md"); XCTAssertEqual(try s.vault.text("10 Projects/C.md"), "y")
    }
    func testDeskPersistsMergesAndTombstones() throws {
        let a = DeskStore(folder: tempDir().appendingPathComponent("desk"), device: "a"), b = DeskStore(folder: tempDir().appendingPathComponent("desk"), device: "b")
        try a.put(TaskItem(id: "1", title: "first")); _ = try b.merge(a.everything()); XCTAssertEqual(b.get(TaskItem.self, "1")?.title, "first")
        Thread.sleep(forTimeInterval: 0.02); try b.put(TaskItem(id: "1", title: "second")); try b.put(TaskItem(id: "2", title: "other")); _ = try a.merge(b.everything())
        XCTAssertEqual(a.get(TaskItem.self, "1")?.title, "second"); XCTAssertEqual(a.digest(), b.digest())
        Thread.sleep(forTimeInterval: 0.02); try a.delete(TaskItem.self, "1"); _ = try b.merge(a.everything()); XCTAssertEqual(b.all(TaskItem.self).map(\.id), ["2"]); XCTAssertEqual(a.digest(), b.digest())
        XCTAssertEqual(DeskStore(folder: a.folder, device: "a").all(TaskItem.self).map(\.id), ["2"])
    }
    func testRelaunchAndMove() throws {
        let s = try makeStore(); _ = try s.save("keep me", to: "00 Inbox/K.md", expected: nil); try s.desk.put(TaskItem(id: "t", title: "T"))
        let again = try DataStore(paths: s.paths, device: "Mac"); XCTAssertTrue(again.isReady); XCTAssertEqual(try again.vault.text("00 Inbox/K.md"), "keep me"); XCTAssertNotNil(again.desk.get(TaskItem.self, "t"))
        let dest = tempDir("dest"); let old = again.dataURL; try again.move(to: dest)
        XCTAssertTrue(again.dataURL.path.hasPrefix(dest.path)); XCTAssertEqual(try again.vault.text("00 Inbox/K.md"), "keep me"); XCTAssertTrue(fm.fileExists(atPath: old.path), "the old folder is kept")
        let third = try DataStore(paths: s.paths, device: "Mac"); XCTAssertEqual(third.dataURL.path, again.dataURL.path); XCTAssertNotNil(third.desk.get(TaskItem.self, "t"))
    }
    func testSnapshotRestore() throws {
        let s = try makeStore(); _ = try s.save("good", to: "00 Inbox/S.md", expected: nil); try s.desk.put(TaskItem(id: "t", title: "good"))
        let snaps = Snapshots(dataFolder: s.dataURL), shot = try snaps.take(vault: s.vault, desk: s.desk.folder, reason: "test"); XCTAssertTrue(shot.verified)
        try Data("bad".utf8).write(to: s.vault.url("00 Inbox/S.md")); try s.desk.put(TaskItem(id: "t", title: "bad"))
        XCTAssertGreaterThan(try snaps.restore(shot, vault: s.vault, desk: s.desk), 0)
        XCTAssertEqual(try s.vault.text("00 Inbox/S.md"), "good"); XCTAssertEqual(s.desk.get(TaskItem.self, "t")?.title, "good")
    }
    /// A real mounted disk image stands in for an external drive that is pulled out.
    func testDriveUnpluggedIsReadOnlyThenReturns() throws {
        let d = tempDir("img"), img = d.appendingPathComponent("drive.dmg"), name = "NZT\(Int.random(in: 1000...9999))"
        func run(_ a: [String]) -> Int32 { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; p.standardOutput = Pipe(); p.standardError = Pipe(); try! p.run(); p.waitUntilExit(); return p.terminationStatus }
        XCTAssertEqual(run(["create", "-size", "30m", "-fs", "APFS", "-volname", name, img.path]), 0); XCTAssertEqual(run(["attach", "-nobrowse", img.path]), 0)
        let vol = URL(fileURLWithPath: "/Volumes/\(name)"); defer { _ = run(["detach", "-force", vol.path]) }
        let s = try DataStore.create(paths: AppPaths(home: d.appendingPathComponent("home")), dataFolder: vol.appendingPathComponent("Nuzeva"), device: "Mac")
        _ = try s.save("on the drive", to: "00 Inbox/E.md", expected: nil); try s.desk.put(TaskItem(id: "t", title: "T")); s.refreshMirror(try s.vault.scan())
        XCTAssertEqual(run(["detach", "-force", vol.path]), 0)
        _ = s.checkDrive(); guard case .readOnly = s.state else { return XCTFail("should be read-only") }
        XCTAssertEqual(try s.vault.text("00 Inbox/E.md"), "on the drive"); XCTAssertNotNil(s.desk.get(TaskItem.self, "t")); XCTAssertThrowsError(try s.save("no", to: "00 Inbox/E.md", expected: nil)); XCTAssertThrowsError(try s.desk.put(TaskItem(title: "no")))
        XCTAssertFalse(fm.fileExists(atPath: vol.path), "nothing may be created where the drive was")
        let relaunched = try DataStore(paths: s.paths, device: "Mac"); XCTAssertFalse(relaunched.isReady); XCTAssertEqual(try relaunched.vault.text("00 Inbox/E.md"), "on the drive")
        XCTAssertEqual(run(["attach", "-nobrowse", img.path]), 0); _ = s.checkDrive(); XCTAssertTrue(s.isReady); XCTAssertEqual(try s.vault.text("00 Inbox/E.md"), "on the drive"); _ = try s.save("again", to: "00 Inbox/F.md", expected: nil)
    }

    func testAdoptionLosesNothing() throws {
        let v = sampleVault(), hub = tempDir("hub").appendingPathComponent("instance.json"); put(hubJSON, hub)
        let before = treeHash(v), hubBefore = try Hash.file(hub), src = AdoptSources(nuzehub: hub, vault: v)
        let dry = Adopter.dryRun(src); XCTAssertEqual(dry.problems, []); XCTAssertEqual(treeHash(v), before, "a dry run writes nothing"); XCTAssertEqual(dry.notes, 5); XCTAssertEqual(dry.transcripts, 1); XCTAssertEqual(dry.secret, 1); XCTAssertTrue(dry.gitSync)
        let h = tempDir("adopt"), (s, r) = try Adopter.adopt(src, paths: AppPaths(home: h.appendingPathComponent("home")), dataFolder: h.appendingPathComponent("Nuzeva"), device: "Mac", expecting: dry)
        XCTAssertTrue(r.finished); XCTAssertEqual(try Hash.file(hub), hubBefore)
        let after = treeHash(v); for (k, x) in before { XCTAssertEqual(after[k], x, k) }
        XCTAssertEqual(Set(after.keys).subtracting(before.keys).count, 1, "only the note that lived in NuzeHub is added")
        let d = s.desk
        XCTAssertEqual(d.get(TaskItem.self, "k1")?.recurrence, "monthly"); XCTAssertEqual(d.get(EventItem.self, "e1")?.title, "Dentist"); XCTAssertEqual(d.get(PriceAlert.self, "a1")?.above, false); XCTAssertEqual(d.all(FeedSource.self).map(\.name), ["BBC"]); XCTAssertEqual(d.all(WatchSymbol.self).count, 2)
        XCTAssertEqual(Set(d.all(SavedStory.self).map(\.id)), ["c1", "q1"]); XCTAssertEqual(d.all(HistoryEntry.self).count, 2); XCTAssertEqual(d.all(Notice.self).count, 1); XCTAssertEqual(d.all(MapPin.self).count, 1); XCTAssertEqual(d.all(ChatLog.self).count, 1); XCTAssertEqual(d.get(DeskPrefs.self, "main")?.blockWords, ["celebrity"])
        XCTAssertTrue(d.all(SavedLink.self).contains { $0.note == "10 AAPL" })
        let raw = try fm.contentsOfDirectory(atPath: s.dataURL.appendingPathComponent("imports").path), text = try String(contentsOf: s.dataURL.appendingPathComponent("imports/\(raw[0])"), encoding: .utf8)
        XCTAssertTrue(text.contains("mapArchive")); XCTAssertFalse(text.contains("sk-not-a-real-key"))
        for f in fm.enumerator(at: s.dataURL, includingPropertiesForKeys: nil)! { if let u = f as? URL, let t = try? String(contentsOf: u, encoding: .utf8) { XCTAssertFalse(t.contains("sk-not-a-real-key"), u.path) } }
        XCTAssertEqual(Snapshots(dataFolder: s.dataURL).list().count, 1)
    }
    func testAdoptionStopsWhenVaultChanged() throws {
        let v = sampleVault(), dry = Adopter.dryRun(AdoptSources(vault: v)); put("new", v.appendingPathComponent("00 Inbox/new.md")); let h = tempDir()
        XCTAssertThrowsError(try Adopter.adopt(AdoptSources(vault: v), paths: AppPaths(home: h.appendingPathComponent("home")), dataFolder: h.appendingPathComponent("N"), device: "Mac", expecting: dry))
        XCTAssertThrowsError(try Adopter.adopt(AdoptSources(vault: v), paths: AppPaths(home: h.appendingPathComponent("home2")), dataFolder: v.appendingPathComponent("inside"), device: "Mac"))
    }
}

final class BrainTests: XCTestCase {
    func index(_ v: URL) throws -> (Vault, BrainIndex) { let vault = Vault(root: v, support: tempDir("sup"), device: "Mac"); return (vault, BrainIndex(vault: vault, files: try vault.scan())) }
    func testLinksTagsTasksPrivacy() throws {
        let (v, x) = try index(sampleVault()); XCTAssertEqual(x.notes.count, 5)
        let t = "10 Projects/Thwaites notes.md", sea = "30 Resources/Sea level.md", odd = x.notes.keys.first { $0.hasPrefix("00 Inbox/") }!
        XCTAssertEqual(x.resolve("Sea level"), sea); XCTAssertEqual(x.resolve("Ocean height"), sea, "aliases"); XCTAssertEqual(Set(x.incoming[sea] ?? []), [t, odd]); XCTAssertEqual(x.missing.count, 1); XCTAssertEqual(x.attachment("chart.png"), "Attachments/chart.png")
        XCTAssertEqual(x.notes[t]?.tasks.count, 2); XCTAssertTrue(x.notes[t]!.tags.contains("antarctica")); XCTAssertEqual(x.notes[sea]?.tags, ["climate"]); XCTAssertEqual(x.visible(unlocked: false).count, 4); XCTAssertEqual(x.visible(unlocked: true).count, 5)
        let src = try v.text(t), new = try XCTUnwrap(NoteEdit.toggle(x.notes[t]!.tasks[0], in: src)); XCTAssertEqual(new.replacingOccurrences(of: "- [x] Read the paper", with: "- [ ] Read the paper"), src, "only the box changes")
        XCTAssertNil(NoteEdit.toggle(NoteTask(note: t, line: 0, text: "nope", done: false), in: src))
    }
    func testFrontMatterRoundTrip() { for s in ["---\ntitle: A\n---\n\nbody\n", "no header\n"] { XCTAssertEqual(FrontMatter(s).text.trimmed, s.trimmed) } }
    func testMarkdown() {
        let b = Markdown.parse("# Title\n\nSome **bold** [[Page|words]].\n\n- one\n- [ ] two\n\n> quote\n\n\u{60}\u{60}\u{60}\ncode [[no]]\n\u{60}\u{60}\u{60}\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"); XCTAssertGreaterThanOrEqual(b.count, 6); XCTAssertFalse(Markdown.withoutCode("\u{60}\u{60}\u{60}\n[[no]]\n\u{60}\u{60}\u{60}\n").contains("[[no]]"))
    }
    func testSearchWordsAndMeaning() throws {
        let (_, x) = try index(sampleVault()), s = try SearchIndex(tempDir().appendingPathComponent("s.sqlite")); try s.update(x)
        XCTAssertEqual(s.words("paper").first?.path, "10 Projects/Thwaites notes.md"); _ = s.words("\" OR ( * x"); _ = s.words("\"\"")
        let secret = s.words("xylophone").filter { x.notes[$0.path]?.privacy != .secret }; XCTAssertTrue(secret.isEmpty)
        let need = s.needingVectors(x, model: "m"); XCTAssertFalse(need.contains { $0.privacy == .secret })
        try s.store(need.enumerated().map { i, n in (n, (0..<8).map { $0 == i ? 1 : 0 }) }, model: "m"); s.loadVectors(model: "m"); XCTAssertEqual(s.nearest((0..<8).map { $0 == 1 ? 1 : 0 }, limit: 1).first?.path, need[1].path); XCTAssertEqual(s.needingVectors(x, model: "m").count, 0)
    }
}
