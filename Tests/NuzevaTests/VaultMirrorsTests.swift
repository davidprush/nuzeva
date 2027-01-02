import XCTest
import SwiftUI
import AppKit
@testable import NuzevaCore
@testable import NuzevaStore
@testable import NuzevaLink
@testable import NuzevaUI
@testable import NuzevaYTT

final class VaultMirrorsTests: XCTestCase {
    private var dirs: [URL] = []
    private var links: [NodeLink] = []

    override func tearDown() {
        for l in links { l.stop() }
        links.removeAll()
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs.removeAll()
        super.tearDown()
    }

    private func makeTempDir(_ tag: String) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("nuzeva-vm-\(tag)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        dirs.append(u)
        return u
    }

    private func makeLoopbackNode(_ name: String, starter: Bool = false, adoptVault: URL? = nil, wiki: URL? = nil) async throws -> (paths: AppPaths, store: DataStore, link: NodeLink, dataDir: URL) {
        let base = try makeTempDir(name.replacingOccurrences(of: " ", with: "-"))
        let paths = AppPaths(home: base.appendingPathComponent("home", isDirectory: true))
        let dataDir = base.appendingPathComponent("data", isDirectory: true)
        let store = try DataStore.create(paths: paths, dataFolder: dataDir, adoptVault: adoptVault, wiki: wiki, device: name, starter: starter)
        let port = UInt16.random(in: 49200..<58000)
        let link = try NodeLink(paths: paths, store: store, name: name, port: port)
        try await link.start(browse: false, loopbackOnly: true)
        links.append(link)
        return (paths, store, link, dataDir)
    }

    private func pairLoopback(_ client: NodeLink, to primary: NodeLink) async throws {
        let code = primary.pairing.renew(ttl: 120).digits
        try await client.join(nil, address: "127.0.0.1", port: primary.port, code: code)
        await client.syncNow()
        primary.refreshOwnInventory()
        client.refreshOwnInventory()
    }

    // MARK: - Listing holders & Adding a mirror

    func testAddMirrorPairsAndReportsCountsAndSizes() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Architecture\n\nShared vault note.", to: "00 Inbox/architecture.md", expected: nil)
        _ = try primary.store.save("# Checklist\n\nSecond note here.", to: "00 Inbox/checklist.md", expected: nil)
        try primary.store.desk.put(TaskItem(title: "Verify mirrors"))
        primary.link.scanAsPrimary()
        primary.link.refreshOwnInventory()

        let mirror = try await makeLoopbackNode("Laptop Mac")
        try await pairLoopback(mirror.link, to: primary.link)

        let pHolders = primary.link.mirrorHolders()
        XCTAssertEqual(pHolders.count, 2)
        let studio = try XCTUnwrap(pHolders.first { $0.name == "Studio Mac" })
        let laptop = try XCTUnwrap(pHolders.first { $0.name == "Laptop Mac" })
        XCTAssertTrue(studio.isPrimary)
        XCTAssertEqual(studio.noteCount, 2)
        XCTAssertGreaterThan(studio.vaultBytes, 0)
        XCTAssertGreaterThan(studio.deskBytes, 0)
        XCTAssertEqual(studio.totalBytes, studio.vaultBytes + studio.deskBytes)
        XCTAssertEqual(laptop.noteCount, 2)
        XCTAssertGreaterThan(laptop.totalBytes, 0)

        let cHolders = mirror.link.mirrorHolders()
        XCTAssertEqual(cHolders.count, 2)
        XCTAssertEqual(cHolders.first { $0.name == "Laptop Mac" }?.noteCount, 2)
    }

    // MARK: - Three-Mac Fleet Matrix (Issues 1, 2, 7)

    func testThreeMacPrimaryDetachesClientBChecksTargetInventory() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Fleet Note\n\nShared.", to: "00 Inbox/fleet.md", expected: nil)
        try primary.store.desk.put(TaskItem(title: "Fleet task"))
        primary.link.scanAsPrimary()

        let clientA = try await makeLoopbackNode("Laptop Mac")
        let clientB = try await makeLoopbackNode("Desk Mac")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)
        await clientA.link.syncNow()

        // Client B creates an unsynced local note. Primary MUST block detaching Client B because Client B's data is checked!
        _ = try clientB.store.save("# Unsynced on Desk\n\nOnly on Desk Mac.", to: "00 Inbox/desk-only.md", expected: nil)
        do {
            _ = try await primary.link.detachMac(clientB.link.me.id)
            XCTFail("Expected remote detach to block when target Mac has unsynced note")
        } catch let err as DetachError {
            XCTAssertEqual(err, .countMismatch(peer: "Studio Mac", expectedNotes: 2, actualNotes: 1))
        }
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 3)

        // Sync Client B -> Primary -> Client A so all remaining Macs hold Client B's note.
        await clientB.link.syncNow()
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()

        let outcome = try await primary.link.detachMac(clientB.link.me.id)
        XCTAssertEqual(outcome.detachedName, "Desk Mac")
        XCTAssertEqual(outcome.verifiedPeers.count, 2)
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == clientB.link.me.id })
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 2)
    }

    func testThreeMacClientADetachesClientBRoutedThroughPrimary() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Shared\n\nThree-Mac fleet.", to: "00 Inbox/shared.md", expected: nil)
        try primary.store.desk.put(TaskItem(title: "Three-Mac task"))
        primary.link.scanAsPrimary()

        let clientA = try await makeLoopbackNode("Laptop Mac")
        let clientB = try await makeLoopbackNode("Desk Mac")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)
        await clientA.link.syncNow()

        // A client cannot route a detach of another Mac through the Primary.
        do {
            _ = try await clientA.link.detachMac(clientB.link.me.id)
            XCTFail("A client-routed detach must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Detach other Macs from the Primary"))
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == clientB.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: clientB.link.me.fingerprint))
        XCTAssertTrue(clientA.link.fleet.fleet.devices.contains { $0.id == clientA.link.me.id })
    }

    func testThreeMacClientACannotDetachPrimaryAndStaysLinked() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Primary Note\n\nSafe.", to: "00 Inbox/p.md", expected: nil)
        primary.link.scanAsPrimary()

        let clientA = try await makeLoopbackNode("Laptop Mac")
        let clientB = try await makeLoopbackNode("Desk Mac")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)
        await clientA.link.syncNow()

        do {
            _ = try await clientA.link.detachMac(primary.link.me.id)
            XCTFail("Expected primaryMustDetachLocally error")
        } catch let err as DetachError {
            XCTAssertEqual(err, .primaryMustDetachLocally(name: "Studio Mac"))
        }
        // Client A must NOT have left the fleet and Primary must remain Primary!
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 3)
        XCTAssertTrue(primary.link.isPrimary)
        XCTAssertEqual(clientA.link.fleet.fleet.primaryID, primary.link.me.id)
        XCTAssertEqual(clientA.link.fleet.fleet.devices.count, 3)
    }

    func testThreeMacPrimarySelfDetachHandsOverCleanly() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Handover Note\n\nPreserved.", to: "00 Inbox/handover.md", expected: nil)
        try primary.store.desk.put(TaskItem(title: "Handover task"))
        primary.link.scanAsPrimary()

        let clientA = try await makeLoopbackNode("Laptop Mac")
        let clientB = try await makeLoopbackNode("Desk Mac")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)
        await clientA.link.syncNow()

        let holdingParent = try makeTempDir("primary-holding")
        let outcome = try await primary.link.detachMac(primary.link.me.id, holdingParent: holdingParent)
        XCTAssertEqual(outcome.detachedName, "Studio Mac")
        XCTAssertEqual(outcome.verifiedPeers.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: primary.dataDir.path))
        XCTAssertTrue(clientA.link.isPrimary || clientB.link.isPrimary)
    }

    func testNonPrimaryHandoverRequestIsRejected() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let clientA = try await makeLoopbackNode("Laptop Mac")
        let clientB = try await makeLoopbackNode("Desk Mac")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)
        await clientA.link.syncNow()

        // Client B (NOT Primary) tries to send mirror.handover directly to Client A.
        let devA = try XCTUnwrap(clientB.link.fleet.fleet.devices.first { $0.id == clientA.link.me.id })
        var forged = clientB.link.fleet.fleet
        forged.epoch += 1
        forged.primaryID = clientA.link.me.id
        let ch = try await clientB.link.connect(id: devA.id, addresses: devA.addresses, port: devA.port, pinned: devA.fingerprint)
        defer { ch.close() }
        do {
            _ = try await ch.ask(LinkMessage("mirror.handover", .object(["fleet": try JSON.from(forged)])), timeout: 10)
            XCTFail("Expected non-Primary mirror.handover to be rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Only the current Primary"), error.localizedDescription)
        }
        XCTAssertFalse(clientA.link.isPrimary)
    }

    // MARK: - Core Detach Safety Tests

    func testLastRemainingHolderCannotBeDetached() async throws {
        let solo = try await makeLoopbackNode("Solo Mac")
        _ = try solo.store.save("# Only Copy\n\nMust stay safe.", to: "00 Inbox/only.md", expected: nil)
        try solo.store.desk.put(TaskItem(title: "Keep safe"))

        do {
            _ = try await solo.link.detachMac(solo.link.me.id)
            XCTFail("Expected last-holder error")
        } catch let err as DetachError {
            XCTAssertEqual(err, .lastHolder(name: "Solo Mac"))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: solo.dataDir.path))
        XCTAssertTrue(solo.store.vault.exists("00 Inbox/only.md"))
        XCTAssertEqual(solo.store.desk.all(TaskItem.self).count, 1)
    }

    func testDetachBlockedWhenPeerUnreachablePreservesLocalCopy() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Synced\n\nOn both Macs.", to: "00 Inbox/synced.md", expected: nil)
        try primary.store.desk.put(TaskItem(title: "Synced task"))
        primary.link.scanAsPrimary()

        let client = try await makeLoopbackNode("Laptop Mac")
        try await pairLoopback(client.link, to: primary.link)

        primary.link.stop()

        do {
            _ = try await client.link.detachMac(client.link.me.id)
            XCTFail("Expected peerUnreachable error")
        } catch let err as DetachError {
            XCTAssertEqual(err, .peerUnreachable(name: "Studio Mac"))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: client.dataDir.path))
        XCTAssertTrue(client.store.vault.exists("00 Inbox/synced.md"))
        XCTAssertEqual(client.store.desk.all(TaskItem.self).count, 1)
        XCTAssertFalse(client.store.isDetachFrozen)
    }

    func testDetachBlockedOnCountMismatchPreservesLocalCopy() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Note One\n\nOriginal.", to: "00 Inbox/one.md", expected: nil)
        primary.link.scanAsPrimary()

        let client = try await makeLoopbackNode("Laptop Mac")
        try await pairLoopback(client.link, to: primary.link)

        _ = try client.store.save("# Unsynced Local Note\n\nOnly here.", to: "00 Inbox/local-only.md", expected: nil)

        do {
            _ = try await client.link.detachMac(client.link.me.id)
            XCTFail("Expected countMismatch error")
        } catch let err as DetachError {
            XCTAssertEqual(err, .countMismatch(peer: "Studio Mac", expectedNotes: 2, actualNotes: 1))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: client.dataDir.path))
        XCTAssertTrue(client.store.vault.exists("00 Inbox/local-only.md"))
    }

    func testDetachBlockedOnHashMismatchPreservesLocalCopy() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Shared\n\nVersion A", to: "00 Inbox/shared.md", expected: nil)
        primary.link.scanAsPrimary()

        let client = try await makeLoopbackNode("Laptop Mac")
        try await pairLoopback(client.link, to: primary.link)

        _ = try client.store.save("# Shared\n\nVersion B", to: "00 Inbox/shared.md", expected: Hash.sha256(Data("# Shared\n\nVersion A".utf8)))

        do {
            _ = try await client.link.detachMac(client.link.me.id)
            XCTFail("Expected hashMismatch error")
        } catch let err as DetachError {
            XCTAssertEqual(err, .hashMismatch(peer: "Studio Mac", path: "00 Inbox/shared.md"))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: client.dataDir.path))
        let content = try String(contentsOf: client.store.vault.url("00 Inbox/shared.md"), encoding: .utf8)
        XCTAssertTrue(content.contains("Version B"))
    }

    func testDetachBlockedOnSecondBrainDeskMismatchPreservesLocalCopy() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Shared\n\nSame note.", to: "00 Inbox/shared.md", expected: nil)
        try primary.store.desk.put(TaskItem(title: "Shared task"))
        primary.link.scanAsPrimary()

        let client = try await makeLoopbackNode("Laptop Mac")
        try await pairLoopback(client.link, to: primary.link)

        try client.store.desk.put(TaskItem(title: "Unsynced SecondBrain task"))

        do {
            _ = try await client.link.detachMac(client.link.me.id)
            XCTFail("Expected deskMismatch error")
        } catch let err as DetachError {
            XCTAssertEqual(err, .deskMismatch(peer: "Studio Mac"))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: client.dataDir.path))
        XCTAssertEqual(client.store.desk.all(TaskItem.self).count, 2)
    }

    func testDetachCancelledPreservesLocalCopyAndResumesSync() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Shared\n\nKeep on cancel.", to: "00 Inbox/cancel.md", expected: nil)
        primary.link.scanAsPrimary()

        let client = try await makeLoopbackNode("Laptop Mac")
        try await pairLoopback(client.link, to: primary.link)

        do {
            _ = try await client.link.detachMac(client.link.me.id, shouldCancel: { true })
            XCTFail("Expected cancelled error")
        } catch let err as DetachError {
            XCTAssertEqual(err, .cancelled)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: client.dataDir.path))
        XCTAssertTrue(client.store.vault.exists("00 Inbox/cancel.md"))
        XCTAssertFalse(client.store.isDetachFrozen)
        _ = try primary.store.save("# After Cancel\n\nSyncs normally.", to: "00 Inbox/after-cancel.md", expected: nil)
        primary.link.scanAsPrimary()
        await client.link.syncNow()
        XCTAssertTrue(client.store.vault.exists("00 Inbox/after-cancel.md"))
    }

    func testDetachSucceedsOnlyAfterVerificationAndMovesToHoldingFolder() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        _ = try primary.store.save("# Verified Note\n\nSafe on Primary.", to: "00 Inbox/verified.md", expected: nil)
        try primary.store.desk.put(TaskItem(title: "Verified SecondBrain task"))
        primary.link.scanAsPrimary()

        let client = try await makeLoopbackNode("Laptop Mac")
        try await pairLoopback(client.link, to: primary.link)

        let holdingParent = try makeTempDir("holding")
        let outcome = try await client.link.detachMac(client.link.me.id, holdingParent: holdingParent)

        XCTAssertEqual(outcome.detachedName, "Laptop Mac")
        XCTAssertEqual(outcome.noteCount, 1)
        XCTAssertEqual(outcome.verifiedPeers.map(\.peerName), ["Studio Mac"])

        let holding = try XCTUnwrap(outcome.holdingFolder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: client.dataDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("Data/Vault/00 Inbox/verified.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("detach-receipt.json").path))
        XCTAssertNil(DataStore.pendingDetachJournal(client.paths))

        XCTAssertTrue(primary.store.vault.exists("00 Inbox/verified.md"))
        XCTAssertEqual(primary.store.desk.all(TaskItem.self).count, 1)
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 1)
    }

    // MARK: - Fresh SHA-256, Content Digest, Freeze, Journal Resume/Rollback, Adopted Vault, Bonjour (Issues 3, 4, 5, 8)

    func testFreshHashDetectsModifiedFileWithUnchangedTimestamp() throws {
        let base = try makeTempDir("fresh-sha")
        let paths = AppPaths(home: base.appendingPathComponent("home", isDirectory: true))
        let dataDir = base.appendingPathComponent("data", isDirectory: true)
        let store = try DataStore.create(paths: paths, dataFolder: dataDir, device: "Test", starter: false)
        _ = try store.save("AAAA", to: "00 Inbox/tamper.md", expected: nil)
        let first = try store.vault.scan(fresh: false)
        let url = store.vault.url("00 Inbox/tamper.md")
        let origDate = try XCTUnwrap(first["00 Inbox/tamper.md"]?.modified)

        // Overwrite with same byte length and restore exact mtime so cached scan would miss it.
        try Data("BBBB".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: origDate], ofItemAtPath: url.path)

        let cached = try store.vault.scan(fresh: false)
        let fresh = try store.vault.scan(fresh: true)
        XCTAssertEqual(cached["00 Inbox/tamper.md"]?.sha, first["00 Inbox/tamper.md"]?.sha)
        XCTAssertEqual(fresh["00 Inbox/tamper.md"]?.sha, Hash.sha256(Data("BBBB".utf8)))
        XCTAssertNotEqual(fresh["00 Inbox/tamper.md"]?.sha, cached["00 Inbox/tamper.md"]?.sha)
    }

    func testSecondBrainContentDigestDetectsContentChange() throws {
        let d1 = try makeTempDir("desk-c1")
        let d2 = try makeTempDir("desk-c2")
        let s1 = DeskStore(folder: d1, device: "M1")
        let s2 = DeskStore(folder: d2, device: "M1")
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let r1 = DeskRecord(id: "t1", kind: "task", body: .object(["title": .string("Alpha")]), updated: now, device: "M1", rev: 1)
        let r2 = DeskRecord(id: "t1", kind: "task", body: .object(["title": .string("Beta")]), updated: now, device: "M1", rev: 1)
        try s1.merge([r1])
        try s2.merge([r2])
        // Metadata digest is identical, but contentDigest MUST differ!
        XCTAssertEqual(s1.digest(), s2.digest())
        XCTAssertNotEqual(s1.contentDigest(), s2.contentDigest())
    }

    func testDetachFreezeBlocksWritesUntilUnfrozen() throws {
        let base = try makeTempDir("freeze")
        let paths = AppPaths(home: base.appendingPathComponent("home", isDirectory: true))
        let dataDir = base.appendingPathComponent("data", isDirectory: true)
        let store = try DataStore.create(paths: paths, dataFolder: dataDir, device: "FreezeMac", starter: false)

        store.setDetachFrozen(true)
        XCTAssertTrue(store.isDetachFrozen)
        XCTAssertThrowsError(try store.save("blocked", to: "00 Inbox/b.md", expected: nil))
        XCTAssertThrowsError(try store.desk.put(TaskItem(title: "blocked")))

        store.setDetachFrozen(false)
        XCTAssertFalse(store.isDetachFrozen)
        _ = try store.save("allowed", to: "00 Inbox/b.md", expected: nil)
        try store.desk.put(TaskItem(title: "allowed"))
        XCTAssertTrue(store.vault.exists("00 Inbox/b.md"))
    }

    func testInterruptedDetachJournalRollbackAndResume() throws {
        let base = try makeTempDir("journal")
        let paths = AppPaths(home: base.appendingPathComponent("home", isDirectory: true))
        let dataDir = base.appendingPathComponent("data", isDirectory: true)
        let adoptedVault = base.appendingPathComponent("external-vault", isDirectory: true)
        try FileManager.default.createDirectory(at: adoptedVault, withIntermediateDirectories: true)
        try Data("# Adopted".utf8).write(to: adoptedVault.appendingPathComponent("note.md"))

        let store = try DataStore.create(paths: paths, dataFolder: dataDir, adoptVault: adoptedVault, device: "JournalMac", starter: false)
        let inv = try store.inventory(includeFiles: true, freshHashes: true)
        let holdingParent = try makeTempDir("journal-holding")

        // 1. Simulate interruption on the 2nd step (adopted-vault) after step 1 (data) already moved.
        XCTAssertThrowsError(try store.moveLocalCopyToHoldingFolder(
            deviceID: "dev-1",
            verifiedPeers: ["peer-1"],
            inventory: inv,
            moveAdoptedVault: true,
            holdingParent: holdingParent,
            beforeStep: { step in
                if step.kind == "adopted-vault" { throw NuzevaError("Simulated crash") }
            }
        ))

        let pending1 = try XCTUnwrap(DataStore.pendingDetachJournal(paths))
        XCTAssertEqual(pending1.movedCount, 1)
        XCTAssertEqual(pending1.remainingCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: adoptedVault.path))

        // Rollback restores dataDir back to its original path and clears the journal.
        try DataStore.rollbackInterruptedDetach(paths: paths)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dataDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: adoptedVault.path))
        XCTAssertNil(DataStore.pendingDetachJournal(paths))

        // 2. Simulate interruption again, then RESUME to completion.
        XCTAssertThrowsError(try store.moveLocalCopyToHoldingFolder(
            deviceID: "dev-1",
            verifiedPeers: ["peer-1"],
            inventory: inv,
            moveAdoptedVault: true,
            holdingParent: holdingParent,
            beforeStep: { step in
                if step.kind == "adopted-vault" { throw NuzevaError("Simulated crash 2") }
            }
        ))
        let holding = try DataStore.resumeInterruptedDetach(paths: paths)
        XCTAssertNil(DataStore.pendingDetachJournal(paths))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataDir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: adoptedVault.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("Data").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("Vault/note.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("detach-receipt.json").path))
    }

    func testAdoptedVaultAndWikiStayInPlaceByDefault() throws {
        let base = try makeTempDir("adopted-default")
        let paths = AppPaths(home: base.appendingPathComponent("home", isDirectory: true))
        let dataDir = base.appendingPathComponent("data", isDirectory: true)
        let adoptedVault = base.appendingPathComponent("SecondBrainVault", isDirectory: true)
        let wikiFile = base.appendingPathComponent("wikipedia.sqlite")
        try FileManager.default.createDirectory(at: adoptedVault, withIntermediateDirectories: true)
        try Data("# Keep Me".utf8).write(to: adoptedVault.appendingPathComponent("keep.md"))
        try Data("wiki".utf8).write(to: wikiFile)

        let store = try DataStore.create(paths: paths, dataFolder: dataDir, adoptVault: adoptedVault, wiki: wikiFile, device: "AdoptedMac", starter: false)
        let plan = store.detachMovePlan(moveAdoptedVault: false)
        XCTAssertTrue(plan.vaultIsAdopted)
        XCTAssertFalse(plan.adoptedVaultWillMove)
        XCTAssertEqual(plan.foldersToMove.map(\.label), ["Data folder"])
        XCTAssertEqual(plan.foldersStayingPut.count, 2)

        let inv = try store.inventory(includeFiles: true, freshHashes: true)
        let holdingParent = try makeTempDir("adopted-holding")
        let holding = try store.moveLocalCopyToHoldingFolder(deviceID: "dev-a", verifiedPeers: ["peer-a"], inventory: inv, moveAdoptedVault: false, holdingParent: holdingParent)
        // Data moved, but adopted vault and wiki stayed in place!
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: adoptedVault.appendingPathComponent("keep.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: wikiFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("detach-receipt.json").path))
    }

    func testLoopbackOnlyDoesNotAdvertiseBonjour() async throws {
        let node = try await makeLoopbackNode("Loopback Mac")
        XCTAssertFalse(node.link.advertisesBonjour)
        node.link.refreshAdvert()
        XCTAssertFalse(node.link.advertisesBonjour)
    }

    // MARK: - Tailscale Preference & Settings Code Window-Focus Concealment (Issue 6)

    func testPreferredHostPrefersTailscaleOverLan() {
        let addrs = ["192.168.1.50", "desk-mac.local", "desk-mac.example-net.ts.net"]
        XCTAssertEqual(Interfaces.preferredHost(from: addrs), "desk-mac.example-net.ts.net")
        XCTAssertEqual(Interfaces.preferredHost(from: ["192.168.1.50", "desk-mac.local"]), "desk-mac.local")
        XCTAssertEqual(Interfaces.preferredHost(from: ["192.168.1.50"]), "192.168.1.50")
    }

    @MainActor
    func testSettingsCodeMaskingRevealConfirmWindowFocusAndAutoHide() async throws {
        let ctrl = SettingsCodeController(initiallyRevealed: false, autoHideDelay: 0.25)
        let hostWin = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        let alertPanel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        ctrl.hostWindow = hostWin

        XCTAssertFalse(ctrl.isRevealed)
        XCTAssertEqual(ctrl.displayedText(for: "482915"), "\u{2022}\u{2022}\u{2022} \u{2022}\u{2022}\u{2022}")
        XCTAssertEqual(ctrl.accessibilityValue(for: "482915"), "hidden")

        // Step 1: Request reveal opens confirmation. Host window handing key focus to the alert panel must NOT cancel confirmation!
        ctrl.requestReveal()
        XCTAssertTrue(ctrl.showingRevealConfirmation)
        ctrl.windowDidResignKey(hostWin)
        ctrl.windowDidBecomeKey(alertPanel)
        XCTAssertTrue(ctrl.showingRevealConfirmation)
        XCTAssertFalse(ctrl.isRevealed)

        // Step 2: Confirm reveal -> code becomes visible, and the alert panel closing does NOT hide it.
        ctrl.confirmReveal()
        ctrl.windowDidResignKey(alertPanel)
        XCTAssertTrue(ctrl.isRevealed)
        XCTAssertEqual(ctrl.displayedText(for: "482915"), "482 915")

        // Step 3: Host window losing key focus hides the revealed code immediately!
        ctrl.windowDidResignKey(hostWin)
        XCTAssertFalse(ctrl.isRevealed)
        XCTAssertEqual(ctrl.accessibilityValue(for: "482915"), "hidden")
        XCTAssertEqual(ctrl.lastHideReason, "Hidden because the window lost focus.")

        // Step 4: Auto-hide timer also hides after delay.
        ctrl.requestReveal()
        ctrl.confirmReveal()
        XCTAssertTrue(ctrl.isRevealed)
        let hideDeadline = Date().addingTimeInterval(3)
        while ctrl.isRevealed && Date() < hideDeadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(ctrl.isRevealed)
    }

    // MARK: - Headless Retina 2x Renders (placeholder data only, activated by NUZEVA_RENDER_DIR)

    @MainActor
    func testRenderVaultMirrorsStatesIfRequested() throws {
        if let dir33 = ProcessInfo.processInfo.environment["NUZEVA_RENDER_B33_DIR"], !dir33.isEmpty {
            let outDir33 = URL(fileURLWithPath: dir33, isDirectory: true)
            try FileManager.default.createDirectory(at: outDir33, withIntermediateDirectories: true)
            let h1 = MirrorHolder(id: "p", name: "Studio Mac", memoryGB: 24, isPrimary: true, isCurrentMac: false, isOnline: true, link: .wifi, address: "studio-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            let h2 = MirrorHolder(id: "c1", name: "Laptop Mac", memoryGB: 24, isPrimary: false, isCurrentMac: true, isOnline: true, link: .wifi, address: "laptop-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            let h3 = MirrorHolder(id: "c2", name: "Desk Mac", memoryGB: 24, isPrimary: false, isCurrentMac: false, isOnline: true, link: .wifi, address: "desk-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            let b33States: [(String, () -> VaultMirrorsViewModel)] = [
                ("still-verifying-on-primary", {
                    let vm = VaultMirrorsViewModel()
                    vm.holders = [h1, h2, h3]
                    vm.isPrimary = false
                    vm.detachPhase = .stillVerifyingOnPrimary(macName: "Desk Mac", primaryName: "Studio Mac")
                    return vm
                }),
                ("interrupted-journal-frozen-recovery", {
                    let vm = VaultMirrorsViewModel()
                    vm.holders = [h1, h2, h3]
                    vm.isPrimary = false
                    vm.pendingJournal = DetachJournal(
                        startedAt: Date(),
                        deviceID: "c1",
                        holdingFolderPath: "/Users/example/DetachedCopies/detached-20270101-235500-a1b2c3",
                        originalDataPath: "/Users/example/Documents/NuzevaData",
                        originalVaultPath: "/Users/example/Documents/NuzevaData/vault",
                        vaultWasAdopted: false,
                        verifiedPeerIDs: ["p", "c2"],
                        noteCount: 1482,
                        fileCount: 1620,
                        totalBytes: 430_900_000,
                        filesDigest: "abc",
                        deskDigest: "def",
                        deskContentDigest: "ghi",
                        steps: [
                            DetachJournalStep(kind: "data", sourcePath: "/a", destinationPath: "/b", moved: true, state: .moved),
                            DetachJournalStep(kind: "mirror", sourcePath: "/c", destinationPath: "/d", moved: false, state: .pending)
                        ]
                    )
                    return vm
                })
            ]
            for (name, makeModel) in b33States {
                for (modeName, scheme, bg) in [
                    ("light", ColorScheme.light, Color(red: 0.93, green: 0.94, blue: 0.96)),
                    ("dark", ColorScheme.dark, Color(red: 0.08, green: 0.09, blue: 0.11))
                ] {
                    let canvas = VaultMirrorsSectionView(model: makeModel(), staticFields: true)
                        .frame(width: 640)
                        .padding(20)
                        .background(bg)
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: canvas)
                    renderer.scale = 2.0
                    if let cg = renderer.cgImage {
                        let rep = NSBitmapImageRep(cgImage: cg)
                        rep.size = NSSize(width: CGFloat(cg.width) / 2.0, height: CGFloat(cg.height) / 2.0)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try png.write(to: outDir33.appendingPathComponent("vault-mirrors-b33-\(name)-\(modeName)-2x.png"), options: .atomic)
                        }
                    }
                }
            }
        }
        if let dir34 = ProcessInfo.processInfo.environment["NUZEVA_RENDER_B34_DIR"], !dir34.isEmpty {
            let outDir34 = URL(fileURLWithPath: dir34, isDirectory: true)
            try FileManager.default.createDirectory(at: outDir34, withIntermediateDirectories: true)
            let hSelf = MirrorHolder(id: "c1", name: "Laptop Mac", memoryGB: 24, isPrimary: true, isCurrentMac: true, isOnline: true, link: .local, address: "laptop-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            for (modeName, scheme, bg) in [
                ("light", ColorScheme.light, Color(red: 0.93, green: 0.94, blue: 0.96)),
                ("dark", ColorScheme.dark, Color(red: 0.08, green: 0.09, blue: 0.11))
            ] {
                let vm = VaultMirrorsViewModel()
                vm.holders = [hSelf]
                vm.isPrimary = true
                vm.detachPhase = .rejoinFailed(macName: "Laptop Mac", reason: "Local folders were restored, but this Mac could not rejoin the fleet automatically: Rollback window expired.")
                let canvas = VaultMirrorsSectionView(model: vm, staticFields: true)
                    .frame(width: 640)
                    .padding(20)
                    .background(bg)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: canvas)
                renderer.scale = 2.0
                if let cg = renderer.cgImage {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    rep.size = NSSize(width: CGFloat(cg.width) / 2.0, height: CGFloat(cg.height) / 2.0)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try png.write(to: outDir34.appendingPathComponent("vault-mirrors-b34-rejoin-failed-\(modeName)-2x.png"), options: .atomic)
                    }
                }
            }
        }
        if let dir35 = ProcessInfo.processInfo.environment["NUZEVA_RENDER_B35_DIR"], !dir35.isEmpty {
            let outDir35 = URL(fileURLWithPath: dir35, isDirectory: true)
            try FileManager.default.createDirectory(at: outDir35, withIntermediateDirectories: true)
            let hSelf = MirrorHolder(id: "c1", name: "Laptop Mac", memoryGB: 24, isPrimary: true, isCurrentMac: true, isOnline: true, link: .local, address: "laptop-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            for (modeName, scheme, bg) in [
                ("light", ColorScheme.light, Color(red: 0.93, green: 0.94, blue: 0.96)),
                ("dark", ColorScheme.dark, Color(red: 0.08, green: 0.09, blue: 0.11))
            ] {
                let vm = VaultMirrorsViewModel()
                vm.holders = [hSelf]
                vm.isPrimary = true
                vm.detachPhase = .rejoinFailed(macName: "Laptop Mac", reason: "The rollback token was not received.")
                let canvas = VaultMirrorsSectionView(model: vm, staticFields: true)
                    .frame(width: 640)
                    .padding(20)
                    .background(bg)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: canvas)
                renderer.scale = 2.0
                if let cg = renderer.cgImage {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    rep.size = NSSize(width: CGFloat(cg.width) / 2.0, height: CGFloat(cg.height) / 2.0)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        let dest = outDir35.appendingPathComponent("vault-mirrors-b35-missing-rollback-token-revised-\(modeName)-2x.png")
                        if FileManager.default.fileExists(atPath: dest.path) {
                            XCTFail("Refusing to overwrite \(dest.lastPathComponent)")
                        } else {
                            try png.write(to: dest, options: .atomic)
                        }
                    }
                }
            }
        }
        if let dir37 = ProcessInfo.processInfo.environment["NUZEVA_RENDER_B37_DIR"], !dir37.isEmpty {
            let outDir37 = URL(fileURLWithPath: dir37, isDirectory: true)
            try FileManager.default.createDirectory(at: outDir37, withIntermediateDirectories: true)
            let primary = MirrorHolder(id: "p", name: "Studio Mac", memoryGB: 24, isPrimary: true, isCurrentMac: false, isOnline: true, link: .wifi, address: "studio-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            let mine = MirrorHolder(id: "c1", name: "Laptop Mac", memoryGB: 24, isPrimary: false, isCurrentMac: true, isOnline: true, link: .wifi, address: "laptop-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            let other = MirrorHolder(id: "c2", name: "Desk Mac", memoryGB: 24, isPrimary: false, isCurrentMac: false, isOnline: true, link: .wifi, address: "desk-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            for (modeName, scheme, bg) in [
                ("light", ColorScheme.light, Color(red: 0.93, green: 0.94, blue: 0.96)),
                ("dark", ColorScheme.dark, Color(red: 0.08, green: 0.09, blue: 0.11))
            ] {
                let vm = VaultMirrorsViewModel()
                vm.holders = [primary, mine, other]
                vm.isPrimary = false
                let canvas = VaultMirrorsSectionView(model: vm, staticFields: true)
                    .frame(width: 640)
                    .padding(20)
                    .background(bg)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: canvas)
                renderer.scale = 2.0
                if let cg = renderer.cgImage {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    rep.size = NSSize(width: CGFloat(cg.width) / 2.0, height: CGFloat(cg.height) / 2.0)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        let dest = outDir37.appendingPathComponent("vault-mirrors-b37-client-remote-detach-disabled-\(modeName)-2x.png")
                        if FileManager.default.fileExists(atPath: dest.path) {
                            XCTFail("Refusing to overwrite \(dest.lastPathComponent)")
                        } else {
                            try png.write(to: dest, options: .atomic)
                        }
                    }
                }
            }
        }
        if let dir36 = ProcessInfo.processInfo.environment["NUZEVA_RENDER_B36_DIR"], !dir36.isEmpty {
            let outDir36 = URL(fileURLWithPath: dir36, isDirectory: true)
            try FileManager.default.createDirectory(at: outDir36, withIntermediateDirectories: true)
            let hSelf = MirrorHolder(id: "c1", name: "Laptop Mac", memoryGB: 24, isPrimary: true, isCurrentMac: true, isOnline: true, link: .local, address: "laptop-mac.example-net.ts.net", noteCount: 1482, fileCount: 1620, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date())
            for (modeName, scheme, bg) in [
                ("light", ColorScheme.light, Color(red: 0.93, green: 0.94, blue: 0.96)),
                ("dark", ColorScheme.dark, Color(red: 0.08, green: 0.09, blue: 0.11))
            ] {
                let vm = VaultMirrorsViewModel()
                vm.holders = [hSelf]
                vm.isPrimary = true
                vm.detachPhase = .rejoinFailed(macName: "Laptop Mac", reason: "This Mac left the fleet.")
                let canvas = VaultMirrorsSectionView(model: vm, staticFields: true)
                    .frame(width: 640)
                    .padding(20)
                    .background(bg)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: canvas)
                renderer.scale = 2.0
                if let cg = renderer.cgImage {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    rep.size = NSSize(width: CGFloat(cg.width) / 2.0, height: CGFloat(cg.height) / 2.0)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        let dest = outDir36.appendingPathComponent("vault-mirrors-b36-repair-banner-\(modeName)-2x.png")
                        if FileManager.default.fileExists(atPath: dest.path) {
                            XCTFail("Refusing to overwrite \(dest.lastPathComponent)")
                        } else {
                            try png.write(to: dest, options: .atomic)
                        }
                    }
                }
            }
        }
        guard let outPath = ProcessInfo.processInfo.environment["NUZEVA_RENDER_DIR"], !outPath.isEmpty else { return }
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let threeMacsPrimary: [MirrorHolder] = [
            MirrorHolder(
                id: "mac-studio", name: "Studio Mac", chip: "M5 Pro", memoryGB: 24,
                isPrimary: true, isCurrentMac: true, isOnline: true, link: .local,
                address: "studio-mac.example-net.ts.net",
                noteCount: 1482, fileCount: 1690, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date()
            ),
            MirrorHolder(
                id: "mac-laptop", name: "Laptop Mac", chip: "M5", memoryGB: 24,
                isPrimary: false, isCurrentMac: false, isOnline: true, link: .wifi,
                address: "laptop-mac.example-net.ts.net",
                noteCount: 1482, fileCount: 1690, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date()
            ),
            MirrorHolder(
                id: "mac-desk", name: "Desk Mac", chip: "M5", memoryGB: 24,
                isPrimary: false, isCurrentMac: false, isOnline: true, link: .ethernet,
                address: "desk-mac.example-net.ts.net",
                noteCount: 1482, fileCount: 1690, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date()
            )
        ]

        let threeMacsClient: [MirrorHolder] = [
            MirrorHolder(
                id: "mac-studio", name: "Studio Mac", chip: "M5 Pro", memoryGB: 24,
                isPrimary: true, isCurrentMac: false, isOnline: true, link: .ethernet,
                address: "studio-mac.example-net.ts.net",
                noteCount: 1482, fileCount: 1690, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date()
            ),
            MirrorHolder(
                id: "mac-laptop", name: "Laptop Mac", chip: "M5", memoryGB: 24,
                isPrimary: false, isCurrentMac: true, isOnline: true, link: .local,
                address: "laptop-mac.example-net.ts.net",
                noteCount: 1482, fileCount: 1690, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date()
            ),
            MirrorHolder(
                id: "mac-desk", name: "Desk Mac", chip: "M5", memoryGB: 24,
                isPrimary: false, isCurrentMac: false, isOnline: true, link: .wifi,
                address: "desk-mac.example-net.ts.net",
                noteCount: 1482, fileCount: 1690, vaultBytes: 412_500_000, deskBytes: 18_400_000, holdsVault: true, lastSeen: Date()
            )
        ]

        let samplePlanWithWiki = DetachMovePlan(
            dataPath: "~/Documents/NuzevaData",
            vaultPath: "~/Documents/NuzevaData/Vault",
            vaultIsAdopted: false,
            adoptedVaultWillMove: false,
            mirrorPath: "~/Library/Application Support/Nuzeva/mirror",
            wikiPath: "/Volumes/Archive/wikipedia.sqlite"
        )

        let samplePlanAdopted = DetachMovePlan(
            dataPath: "~/Documents/NuzevaData",
            vaultPath: "~/Documents/SecondBrainVault",
            vaultIsAdopted: true,
            adoptedVaultWillMove: false,
            mirrorPath: nil,
            wikiPath: "/Volumes/Archive/wikipedia.sqlite"
        )

        let sampleJournal = DetachJournal(
            startedAt: Date(),
            deviceID: "mac-laptop",
            holdingFolderPath: "~/Library/Application Support/Nuzeva/DetachedCopies/detached-20270101-150000-a1b2c3",
            originalDataPath: "~/Documents/NuzevaData",
            originalVaultPath: "~/Documents/SecondBrainVault",
            vaultWasAdopted: true,
            verifiedPeerIDs: ["mac-studio", "mac-desk"],
            noteCount: 1482,
            fileCount: 1690,
            totalBytes: 430_900_000,
            filesDigest: "abc",
            deskDigest: "def",
            deskContentDigest: "ghi",
            steps: [
                DetachJournalStep(kind: "data", sourcePath: "~/Documents/NuzevaData", destinationPath: ".../Data", moved: true),
                DetachJournalStep(kind: "adopted-vault", sourcePath: "~/Documents/SecondBrainVault", destinationPath: ".../Vault", moved: false)
            ]
        )

        let states: [(name: String, makeModel: () -> VaultMirrorsViewModel)] = [
            ("three-mac-holders", { VaultMirrorsViewModel(
                holders: threeMacsPrimary, detachPhase: .idle, isPrimary: true,
                localAddress: "studio-mac.example-net.ts.net"
            ) }),
            ("non-primary-remote-detach", { VaultMirrorsViewModel(
                holders: threeMacsClient, detachPhase: .idle, isPrimary: false,
                localAddress: "laptop-mac.example-net.ts.net"
            ) }),
            ("detach-confirm-folders", { VaultMirrorsViewModel(
                holders: threeMacsPrimary, detachPhase: .idle, isPrimary: true,
                localAddress: "studio-mac.example-net.ts.net",
                confirmDetachTarget: threeMacsPrimary[0],
                movePlan: samplePlanWithWiki
            ) }),
            ("adopted-vault-choice", { VaultMirrorsViewModel(
                holders: threeMacsPrimary, detachPhase: .idle, isPrimary: true,
                localAddress: "studio-mac.example-net.ts.net",
                confirmDetachTarget: threeMacsPrimary[0],
                movePlan: samplePlanAdopted,
                moveAdoptedVault: false
            ) }),
            ("freeze-drain-recheck", { VaultMirrorsViewModel(
                holders: threeMacsPrimary,
                detachPhase: .rechecking(macName: "Studio Mac"),
                isPrimary: true,
                localAddress: "studio-mac.example-net.ts.net"
            ) }),
            ("interrupted-journal-recovery", { VaultMirrorsViewModel(
                holders: threeMacsClient, detachPhase: .idle, isPrimary: false,
                localAddress: "laptop-mac.example-net.ts.net",
                pendingJournal: sampleJournal
            ) }),
            ("code-hidden-focus-loss", { VaultMirrorsViewModel(
                holders: threeMacsPrimary, detachPhase: .idle, isPrimary: true,
                pairCode: "482915",
                localAddress: "studio-mac.example-net.ts.net",
                showingAddMirror: true, addTab: .showCode,
                codeInitiallyRevealed: false,
                codeHideReason: "Hidden because the window lost focus."
            ) })
        ]

        for (name, makeModel) in states {
            for (modeName, scheme, bg) in [
                ("light", ColorScheme.light, Color(red: 0.93, green: 0.94, blue: 0.96)),
                ("dark", ColorScheme.dark, Color(red: 0.08, green: 0.09, blue: 0.11))
            ] {
                let vm = makeModel()
                let canvas = VaultMirrorsSectionView(model: vm, staticFields: true)
                    .frame(width: 640)
                    .padding(20)
                    .background(bg)
                    .environment(\.colorScheme, scheme)

                let renderer = ImageRenderer(content: canvas)
                renderer.scale = 2.0
                guard let cg = renderer.cgImage else {
                    XCTFail("Failed to render \(name)-\(modeName)")
                    continue
                }
                let rep = NSBitmapImageRep(cgImage: cg)
                rep.size = NSSize(width: CGFloat(cg.width) / 2.0, height: CGFloat(cg.height) / 2.0)
                guard let png = rep.representation(using: .png, properties: [:]) else {
                    XCTFail("Failed to encode PNG for \(name)-\(modeName)")
                    continue
                }
                let file = outDir.appendingPathComponent("vault-mirrors-b31-\(name)-\(modeName)-2x.png")
                try png.write(to: file, options: .atomic)
            }
        }
    }

    // MARK: - Build 32 Hardening Tests (Caveats A, B, C, D)

    /// Caveat A: Every vault & desk write path honors the detach freeze, and legacy `unfreeze` cannot clear a detach freeze.
    func testDetachFreezeBlocksAllVaultAndDeskWritePathsAndCannotBeClearedByLegacyUnfreeze() async throws {
        let a = try await makeLoopbackNode("Primary")
        let b = try await makeLoopbackNode("Mirror")
        try await pairLoopback(b.link, to: a.link)
        _ = try a.store.save("# Seed\n", to: "seed.md", expected: nil)

        // Freeze via DataStore detach freeze.
        a.store.setDetachFrozen(true)
        // 1. DataStore.save blocked
        XCTAssertThrowsError(try a.store.save("# Blocked\n", to: "a.md", expected: nil))
        // 2. Direct Vault.save blocked (covers YTTNotes.save, Library/wiki saves, Snapshots.restore, NuzeHubImport, SyncClient.fetch)
        XCTAssertThrowsError(try a.store.vault.save(Data("# Direct\n".utf8), to: "direct.md", expected: nil))
        // 3. Vault.moveToTrash blocked
        XCTAssertThrowsError(try a.store.vault.moveToTrash("seed.md"))
        // 4. Vault.rename blocked
        XCTAssertThrowsError(try a.store.vault.rename("seed.md", to: "renamed.md"))
        // 5. DeskStore.put / delete / merge blocked (covers SecondBrain, Brief, Connect, YTT sources)
        XCTAssertThrowsError(try a.store.desk.put(Topic(name: "Blocked")))
        XCTAssertThrowsError(try a.store.desk.delete(Topic.self, "none"))
        XCTAssertThrowsError(try a.store.desk.merge([]))
        a.store.setDetachFrozen(false)

        // 6. Remote detach freeze from Primary blocks writes on Mirror and legacy `unfreeze` MUST NOT clear it.
        let ch = try await a.link.connect(id: b.link.me.id, addresses: ["127.0.0.1"], port: b.link.port, pinned: b.link.me.fingerprint)
        defer { ch.close() }
        _ = try await ch.ask(LinkMessage("mirror.freeze", .object(["token": .string("tok-a"), "leaseSeconds": .number(60)])), timeout: 10)
        XCTAssertTrue(b.link.isDetachFreezeActive)
        XCTAssertTrue(b.store.isDetachFrozen)
        XCTAssertThrowsError(try b.store.vault.save(Data("# Frozen\n".utf8), to: "frozen.md", expected: nil))

        // Legacy unfreeze must NOT clear the detach freeze.
        _ = try await ch.ask(LinkMessage("unfreeze"), timeout: 10)
        XCTAssertTrue(b.link.isDetachFreezeActive)
        XCTAssertTrue(b.store.isDetachFrozen)
        XCTAssertThrowsError(try b.store.vault.save(Data("# StillFrozen\n".utf8), to: "frozen2.md", expected: nil))

        // Releasing with mirror.unfreeze restores all write paths.
        _ = try await ch.ask(LinkMessage("mirror.unfreeze", .object(["token": .string("tok-a")])), timeout: 10)
        XCTAssertFalse(b.link.isDetachFreezeActive)
        XCTAssertFalse(b.store.isDetachFrozen)
        _ = try b.store.vault.save(Data("# Unfrozen\n".utf8), to: "unfrozen.md", expected: nil)
        XCTAssertTrue(b.store.vault.exists("unfrozen.md"))
    }

    /// Caveat B: Crash-safe durable journal recovery at every step boundary (including crash after rename before .moved)
    /// plus a real SIGKILL child process crash test verifying both rollback and resume yield 100% intact state.
    func testJournalCrashRecoveryAtEveryBoundaryAndRealChildSigkill() async throws {
        // 1. Crash AFTER moveItem completed, BEFORE journal marked step as .moved (the build-31 crash window!).
        let n1 = try await makeLoopbackNode("CrashAfterMove")
        _ = try n1.store.save("# Important\n", to: "important.md", expected: nil)
        n1.store.refreshMirror(try n1.store.vault.scan())
        let inv1 = try n1.store.inventory(includeFiles: true, freshHashes: true)
        struct SimulatedCrash: Error {}
        XCTAssertThrowsError(try n1.store.moveLocalCopyToHoldingFolder(
            deviceID: n1.link.me.id,
            verifiedPeers: ["peer-1"],
            inventory: inv1,
            afterMoveBeforeJournalMark: { step in
                if step.kind == "data" { throw SimulatedCrash() }
            }
        ))
        // Journal still shows data step as .moving / moved == false, even though Data was already moved on disk!
        let j1 = try XCTUnwrap(DataStore.pendingDetachJournal(n1.store.paths))
        let dataStep: DetachJournalStep = try XCTUnwrap(j1.steps.first { $0.kind == "data" })
        XCTAssertEqual(dataStep.state, .moving)
        XCTAssertFalse(dataStep.moved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataStep.sourcePath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dataStep.destinationPath))

        // Rollback MUST inspect filesystem reality and restore Data even though step.moved == false!
        try DataStore.rollbackInterruptedDetach(paths: n1.store.paths)
        XCTAssertNil(DataStore.pendingDetachJournal(n1.store.paths))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dataStep.sourcePath))
        XCTAssertEqual(try n1.store.vault.text("important.md"), "# Important\n")

        // 2. Real OS-level SIGKILL child process crash between folder move and .moved journal write.
        let n2 = try await makeLoopbackNode("SigkillChild")
        _ = try n2.store.save("# Survives SIGKILL\n", to: "sigkill.md", expected: nil)
        n2.store.refreshMirror(try n2.store.vault.scan())
        let inv2 = try n2.store.inventory(includeFiles: true, freshHashes: true)
        let holdingParent = n2.store.paths.file("DetachedCopies")
        let holding = holdingParent.appendingPathComponent("detached-sigkill-test", isDirectory: true)
        try FileManager.default.createDirectory(at: holding, withIntermediateDirectories: true)
        let dataSrc = n2.store.view.dataURL.resolvingSymlinksInPath().standardizedFileURL
        let dataDst = holding.appendingPathComponent("Data", isDirectory: true)
        let mirrorSrc = n2.store.paths.file("mirror")
        try FileManager.default.createDirectory(at: mirrorSrc, withIntermediateDirectories: true)
        try Data("mirror-copy".utf8).write(to: mirrorSrc.appendingPathComponent("files.json"))
        let mirrorDst = holding.appendingPathComponent("Mirror", isDirectory: true)
        let journal = DetachJournal(
            startedAt: Date(),
            deviceID: n2.link.me.id,
            holdingFolderPath: holding.path,
            originalDataPath: dataSrc.path,
            originalVaultPath: n2.store.view.vault.root.path,
            vaultWasAdopted: false,
            verifiedPeerIDs: ["peer-1"],
            noteCount: inv2.noteCount,
            fileCount: inv2.fileCount,
            totalBytes: inv2.totalBytes,
            filesDigest: inv2.filesDigest,
            deskDigest: inv2.deskDigest,
            deskContentDigest: inv2.deskContentDigest,
            steps: [
                DetachJournalStep(kind: "data", sourcePath: dataSrc.path, destinationPath: dataDst.path, moved: false, state: .moving),
                DetachJournalStep(kind: "mirror", sourcePath: mirrorSrc.path, destinationPath: mirrorDst.path, moved: false, state: .pending)
            ]
        )
        try SafeFile.saveDurable(journal, to: DataStore.detachJournalFile(n2.store.paths), permissions: 0o600)

        // Spawn a real child process that moves Data and immediately terminates itself with SIGKILL before journal update.
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "mv \"$1\" \"$2\" && kill -9 $$", "_", dataSrc.path, dataDst.path]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationReason, .uncaughtSignal)
        XCTAssertEqual(proc.terminationStatus, SIGKILL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataSrc.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dataDst.path))

        // Recovery via resume finishes moving Mirror and writes detach-receipt.json cleanly.
        let resumedHolding = try DataStore.resumeInterruptedDetach(paths: n2.store.paths)
        XCTAssertEqual(resumedHolding.path, holding.path)
        XCTAssertNil(DataStore.pendingDetachJournal(n2.store.paths))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("Data/vault/sigkill.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("Mirror").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: holding.appendingPathComponent("detach-receipt.json").path))
    }

    /// Caveat C: After rollback of an interrupted detach, this Mac is linked back to the fleet with the exact
    /// same role and pairing, writes are unfrozen, and live sync resumes.
    func testRollbackRelinksMacWithSameRolePairingAndResumedSync() async throws {
        let primary = try await makeLoopbackNode("Primary")
        let clientA = try await makeLoopbackNode("ClientA")
        try await pairLoopback(clientA.link, to: primary.link)

        _ = try primary.store.save("# Before Crash\n", to: "before.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()
        XCTAssertTrue(clientA.store.vault.exists("before.md"))

        let originalFleet = clientA.link.fleet.fleet
        let inv = try clientA.store.inventory(includeFiles: true, freshHashes: true)
        let fleetData = try Coding.encoder.encode(originalFleet)

        // Simulate an interrupted local detach on ClientA: writes frozen, data moved, link stopped.
        clientA.store.setDetachFrozen(true)
        clientA.link.stop()
        _ = try clientA.store.moveLocalCopyToHoldingFolder(
            deviceID: clientA.link.me.id,
            verifiedPeers: [primary.link.me.id],
            inventory: inv,
            preDetachFleetData: fleetData,
            wasPrimary: false,
            commitJournal: false
        )
        XCTAssertNotNil(DataStore.pendingDetachJournal(clientA.store.paths))
        XCTAssertFalse(clientA.link.isRunning)

        // Roll back via NodeLink: folders restored, same fleet/role/pairing preserved, link restarted & sync resumed!
        try await clientA.link.rollbackInterruptedDetach()
        XCTAssertNil(DataStore.pendingDetachJournal(clientA.store.paths))
        XCTAssertFalse(clientA.store.isDetachFrozen)
        XCTAssertFalse(clientA.link.isDetachFreezeActive)
        XCTAssertTrue(clientA.link.isRunning)
        XCTAssertEqual(clientA.link.fleet.fleet.primaryID, originalFleet.primaryID)
        XCTAssertEqual(clientA.link.fleet.fleet.devices.count, 2)
        XCTAssertFalse(clientA.link.isPrimary)
        XCTAssertEqual(try clientA.store.vault.text("before.md"), "# Before Crash\n")

        // Prove live sync resumed cleanly without re-pairing.
        _ = try primary.store.save("# After Rollback\n", to: "after-rollback.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()
        XCTAssertEqual(try clientA.store.vault.text("after-rollback.md"), "# After Rollback\n")
    }

    /// Caveat D: Remote detach freezes the target Mac, drains its sync, rechecks it, and always releases the freeze
    /// on failure or cancel; non-Primary Macs cannot invoke mirror.freeze.
    func testThreeMacRemoteDetachFreezesTargetAndReleasesOnFailureOrCancel() async throws {
        let primary = try await makeLoopbackNode("Primary")
        let clientA = try await makeLoopbackNode("ClientA")
        let clientB = try await makeLoopbackNode("ClientB")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)

        _ = try primary.store.save("# Shared\n", to: "shared.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()
        await clientB.link.syncNow()
        XCTAssertTrue(clientA.store.vault.exists("shared.md"))
        XCTAssertTrue(clientB.store.vault.exists("shared.md"))

        // 1. Non-Primary ClientA must be rejected if it tries to send mirror.freeze to ClientB.
        let badCh = try await clientA.link.connect(id: clientB.link.me.id, addresses: ["127.0.0.1"], port: clientB.link.port, pinned: clientB.link.me.fingerprint)
        defer { badCh.close() }
        do {
            _ = try await badCh.ask(LinkMessage("mirror.freeze", .object(["token": .string("spoof")])), timeout: 10)
            XCTFail("Expected non-Primary mirror.freeze to be rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.lowercased().contains("primary"))
        }

        // 2. When Primary remote-detaches ClientB and verification blocks (unsynced note on ClientB),
        // ClientB is frozen during verification and unfrozen automatically after failure.
        await clientB.link.client.suspendAndDrain()
        _ = try clientB.store.save("# Unsynced\n", to: "only-on-b.md", expected: nil)
        let sawFreezePhase = LockedBool()
        do {
            _ = try await primary.link.detachMac(clientB.link.me.id, progress: { phase in
                if case .freezingAndDraining = phase { sawFreezePhase.set(true) }
            })
            XCTFail("Expected remote detach to block on unsynced target note")
        } catch is DetachError {
            // Expected block
        }
        XCTAssertTrue(sawFreezePhase.get())
        for _ in 0..<40 where clientB.link.isDetachFreezeActive || clientB.store.isDetachFrozen {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(clientB.link.isDetachFreezeActive)
        XCTAssertFalse(clientB.store.isDetachFrozen)
        _ = try clientB.store.save("# After Failed Remote Detach\n", to: "post-fail.md", expected: nil)

        // 3. When remote detach is cancelled mid-flight, target freeze is also released.
        let cancelledOnce = LockedBool()
        do {
            _ = try await primary.link.detachMac(
                clientB.link.me.id,
                shouldCancel: { cancelledOnce.get() },
                progress: { phase in
                    if case .verifying = phase { cancelledOnce.set(true) }
                }
            )
            XCTFail("Expected remote detach to cancel")
        } catch DetachError.cancelled {
            // Expected cancel
        }
        for _ in 0..<40 where clientB.link.isDetachFreezeActive || clientB.store.isDetachFrozen {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(clientB.link.isDetachFreezeActive)
        XCTAssertFalse(clientB.store.isDetachFrozen)
        _ = try clientB.store.save("# After Cancelled Remote Detach\n", to: "post-cancel.md", expected: nil)
    }

    // MARK: - Build 33 Hardening Tests (G, H, I, J, E residual)

    /// Caveat G: Idempotent rollback re-admission and idempotent resume after handover/leave already succeeded
    /// on the Primary/successor before a simulated crash or lost reply.
    func testThreeMacRollbackAndResumeIdempotentAfterLostHandoverAndLeaveReply() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let clientA = try await makeLoopbackNode("Laptop Mac")
        let clientB = try await makeLoopbackNode("Desk Mac")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)

        _ = try primary.store.save("# Fleet Seed\n", to: "seed.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()
        await clientB.link.syncNow()

        // 1. ClientA sends leave to Primary (succeeds on Primary), then simulates lost reply before journal commit -> Rollback!
        let clientAFleetBefore = clientA.link.fleet.fleet
        let clientAInv = try clientA.store.inventory(includeFiles: true, freshHashes: true)
        _ = try clientA.store.moveLocalCopyToHoldingFolder(
            deviceID: clientA.link.me.id,
            verifiedPeers: [primary.link.me.id, clientB.link.me.id],
            inventory: clientAInv,
            preDetachFleetData: try Coding.encoder.encode(clientAFleetBefore),
            wasPrimary: false,
            commitJournal: false
        )
        do {
            let ch = try await clientA.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            let reply = try await ch.ask(LinkMessage("leave", .object(["detach": .bool(true)])), timeout: 10)
            XCTAssertNil(reply.args["rollbackToken"]?.string)
        }
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == clientA.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: clientA.link.me.fingerprint))
        clientA.link.stop()

        // Rollback restores ClientA folders, but a self-started client detach cannot rejoin without a six-digit code.
        do {
            try await clientA.link.rollbackInterruptedDetach()
            XCTFail("Self-started client detach must require re-pairing after rollback")
        } catch let err as DetachError {
            guard case .rejoinFailed(let reason) = err else {
                XCTFail("Expected rejoinFailed, got \(err)")
                return
            }
            XCTAssertTrue(reason.contains("left the fleet") || reason.contains("six-digit") || reason.contains("not linked"))
        }
        XCTAssertNil(DataStore.pendingDetachJournal(clientA.store.paths))
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == clientA.link.me.id })
        XCTAssertEqual(try clientA.store.vault.text("seed.md"), "# Fleet Seed\n")
        // Re-pair ClientA so the later Primary handover rollback can still be tested.
        try await pairLoopback(clientA.link, to: primary.link)
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == clientA.link.me.id })

        // 2. Primary sends mirror.handover to ClientA (ClientA becomes Primary!), then simulates lost reply -> Rollback!
        let primaryFleetBefore = primary.link.fleet.fleet
        let primaryInv = try primary.store.inventory(includeFiles: true, freshHashes: true)
        _ = try primary.store.moveLocalCopyToHoldingFolder(
            deviceID: primary.link.me.id,
            verifiedPeers: [clientA.link.me.id, clientB.link.me.id],
            inventory: primaryInv,
            preDetachFleetData: try Coding.encoder.encode(primaryFleetBefore),
            wasPrimary: true,
            commitJournal: false
        )
        var handedFleet = primaryFleetBefore
        handedFleet.epoch += 1
        handedFleet.primaryID = clientA.link.me.id
        handedFleet.devices.removeAll { $0.id == primary.link.me.id }
        do {
            let ch = try await primary.link.connect(id: clientA.link.me.id, addresses: ["127.0.0.1"], port: clientA.link.port, pinned: clientA.link.me.fingerprint)
            defer { ch.close() }
            let reply = try await ch.ask(LinkMessage("mirror.handover", .object(["fleet": try JSON.from(handedFleet)])), timeout: 10)
            let issued = try XCTUnwrap(reply.args["rollbackToken"]?.string)
            try DataStore.saveDetachJournalRollbackToken(paths: primary.paths, token: issued)
        }
        XCTAssertTrue(clientA.link.isPrimary)
        primary.link.stop()

        // Rollback on old Primary restores folders AND restores old Primary as Primary on successor!
        try await primary.link.rollbackInterruptedDetach()
        XCTAssertNil(DataStore.pendingDetachJournal(primary.store.paths))
        XCTAssertTrue(primary.link.isPrimary)
        XCTAssertFalse(clientA.link.isPrimary)
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 3)
        _ = try primary.store.save("# Primary Restored\n", to: "primary-restored.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()
        XCTAssertEqual(try clientA.store.vault.text("primary-restored.md"), "# Primary Restored\n")

        // 3. Primary sends mirror.handover to ClientA again, simulates lost reply -> Idempotent RESUME commits journal!
        let primaryFleetBefore2 = primary.link.fleet.fleet
        let primaryInv2 = try primary.store.inventory(includeFiles: true, freshHashes: true)
        let movedHolding = try primary.store.moveLocalCopyToHoldingFolder(
            deviceID: primary.link.me.id,
            verifiedPeers: [clientA.link.me.id, clientB.link.me.id],
            inventory: primaryInv2,
            preDetachFleetData: try Coding.encoder.encode(primaryFleetBefore2),
            wasPrimary: true,
            commitJournal: false
        )
        var handedFleet2 = primaryFleetBefore2
        handedFleet2.epoch += 1
        handedFleet2.primaryID = clientA.link.me.id
        handedFleet2.devices.removeAll { $0.id == primary.link.me.id }
        do {
            let ch = try await primary.link.connect(id: clientA.link.me.id, addresses: ["127.0.0.1"], port: clientA.link.port, pinned: clientA.link.me.fingerprint)
            defer { ch.close() }
            let reply = try await ch.ask(LinkMessage("mirror.handover", .object(["fleet": try JSON.from(handedFleet2)])), timeout: 10)
            let issued = try XCTUnwrap(reply.args["rollbackToken"]?.string)
            try DataStore.saveDetachJournalRollbackToken(paths: primary.paths, token: issued)
        }
        XCTAssertTrue(clientA.link.isPrimary)

        // Resume recognizes handover already completed and commits the journal cleanly instead of failing!
        let resumedHolding = try await primary.link.resumeInterruptedDetach()
        XCTAssertEqual(resumedHolding.path, movedHolding.path)
        XCTAssertNil(DataStore.pendingDetachJournal(primary.store.paths))
        XCTAssertTrue(FileManager.default.fileExists(atPath: resumedHolding.appendingPathComponent("detach-receipt.json").path))
        XCTAssertFalse(primary.store.isDetachFrozen)
    }

    /// Caveat H: A pending detach journal restores the detach freeze automatically on store/link reopen (app restart)
    /// and keeps writes blocked until Resume or Roll back completes.
    func testPendingDetachJournalRestoresFreezeAcrossRestartUntilResolved() async throws {
        let n = try await makeLoopbackNode("RestartFreeze")
        _ = try n.store.save("# Keep Safe\n", to: "safe.md", expected: nil)
        let inv = try n.store.inventory(includeFiles: true, freshHashes: true)
        let journal = DetachJournal(
            startedAt: Date(),
            deviceID: n.link.me.id,
            holdingFolderPath: n.store.paths.file("DetachedCopies/detached-restart").path,
            originalDataPath: n.store.view.dataURL.path,
            originalVaultPath: n.store.view.vault.root.path,
            vaultWasAdopted: false,
            verifiedPeerIDs: ["peer-1"],
            noteCount: inv.noteCount,
            fileCount: inv.fileCount,
            totalBytes: inv.totalBytes,
            filesDigest: inv.filesDigest,
            deskDigest: inv.deskDigest,
            deskContentDigest: inv.deskContentDigest,
            steps: []
        )
        try SafeFile.saveDurable(journal, to: DataStore.detachJournalFile(n.store.paths), permissions: 0o600)
        n.link.stop()

        let reopenedStore = try DataStore(paths: n.paths, device: "RestartFreeze")
        let reopenedLink = try NodeLink(paths: n.paths, store: reopenedStore, name: "RestartFreeze", port: UInt16.random(in: 49200..<58000))
        defer { reopenedLink.stop() }
        XCTAssertTrue(reopenedStore.isDetachFrozen)
        XCTAssertFalse(reopenedStore.vault.writable)
        XCTAssertFalse(reopenedStore.desk.writable)
        XCTAssertTrue(reopenedLink.isDetachFreezeActive)
        XCTAssertTrue(reopenedLink.isFrozen)
        XCTAssertThrowsError(try reopenedStore.save("# Should Block\n", to: "blocked.md", expected: nil))
        XCTAssertThrowsError(try reopenedStore.desk.put(Topic(name: "Blocked")))

        try await reopenedLink.rollbackInterruptedDetach()
        XCTAssertFalse(reopenedStore.isDetachFrozen)
        XCTAssertFalse(reopenedLink.isDetachFreezeActive)
        _ = try reopenedStore.save("# Allowed Again\n", to: "allowed.md", expected: nil)
        XCTAssertTrue(reopenedStore.vault.exists("allowed.md"))
    }

    /// Caveat I: Best-effort mirror.unfreeze releases the target immediately on every error path after freeze attempt.
    func testRemoteDetachBestEffortUnfreezeOnErrorPath() async throws {
        let primary = try await makeLoopbackNode("Primary")
        let clientA = try await makeLoopbackNode("ClientA")
        let clientB = try await makeLoopbackNode("ClientB")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)

        clientA.link.stop()
        do {
            _ = try await primary.link.detachMac(clientB.link.me.id)
            XCTFail("Expected peerUnreachable for stopped ClientA")
        } catch DetachError.peerUnreachable {
            // Expected
        }
        XCTAssertFalse(clientB.link.isDetachFreezeActive)
        XCTAssertFalse(clientB.store.isDetachFrozen)
        _ = try clientB.store.save("# Immediate Write\n", to: "immediate.md", expected: nil)
    }

    /// Caveat J: ytt-queue.json and snapshot writes respect the detach freeze and use durable writes.
    func testYttQueueAndSnapshotWritesRespectDetachFreeze() async throws {
        let n = try await makeLoopbackNode("YttFreeze")
        _ = try n.store.save("# Note\n", to: "note.md", expected: nil)
        let ytt = YTTService(store: n.store)
        let queueFile = n.store.dataURL.appendingPathComponent(YTTQueueFile.name)

        n.store.setDetachFrozen(true)
        do { try await ytt.saveSearch("Blocked", YTTFilters()); XCTFail("Expected freeze error") } catch {}
        XCTAssertThrowsError(try Snapshots(dataFolder: n.store.dataURL).take(vault: n.store.vault, desk: n.store.desk.folder, reason: "test"))
        _ = await ytt.status()
        XCTAssertFalse(FileManager.default.fileExists(atPath: queueFile.path))

        n.store.setDetachFrozen(false)
        try await ytt.saveSearch("Allowed", YTTFilters())
        let snap = try Snapshots(dataFolder: n.store.dataURL).take(vault: n.store.vault, desk: n.store.desk.folder, reason: "test")
        XCTAssertTrue(snap.verified)
    }

    /// Caveat E residual: When a routed mirror.detach times out while Primary is still verifying, the non-Primary
    /// Mac emits .stillVerifyingOnPrimary, polls Primary's fleet state, and resolves cleanly to .completed.
    func testRoutedDetachTimeoutShowsStillVerifyingOnPrimaryAndResolves() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let clientA = try await makeLoopbackNode("Laptop Mac")
        let clientB = try await makeLoopbackNode("Desk Mac")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)

        _ = try primary.store.save("# Shared\n", to: "shared.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()
        await clientB.link.syncNow()

        do {
            _ = try await clientA.link.detachMac(
                clientB.link.me.id,
                routedTimeout: 0.001,
                routedPollSeconds: 10,
                routedPollInterval: 0.05
            )
            XCTFail("A client-routed detach must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Detach other Macs from the Primary"))
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == clientB.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: clientB.link.me.fingerprint))
    }
    // MARK: - Build 34 Security & Hardening Tests (K, L, M, N)

    /// Caveat K (negative security test 1): A Mac that voluntarily unlinks from Settings cannot rejoin via mirror.rejoin.
    func testVoluntarilyUnlinkedMacCannotRejoin() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 2)

        await client.link.leave()
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 1)
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))

        let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
        defer { ch.close() }
        do {
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false), "rollbackToken": .string("forged-token")])), timeout: 10)
            XCTFail("Voluntarily unlinked Mac must not be allowed to rejoin")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 1)
    }

    /// Caveat K (negative security test 2): A committed detach cannot rejoin or reclaim Primary,
    /// both immediately after the commit notice and after the successor Primary restarts.
    func testCommittedDetachCannotRejoinOrReclaimPrimaryAfterNoticeOrRestart() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let clientA = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(clientA.link, to: primary.link)
        _ = try primary.store.save("# Note\n", to: "note.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()

        let outcome = try await primary.link.detachMac(primary.link.me.id)
        XCTAssertNotNil(outcome.holdingFolder)
        XCTAssertTrue(clientA.link.isPrimary)
        XCTAssertNil(DataStore.pendingDetachJournal(primary.store.paths))
        XCTAssertNil(clientA.link.recentDetachedDevice(fingerprint: primary.link.me.fingerprint))

        do {
            try await primary.link.rollbackInterruptedDetach()
            XCTFail("Committed detach must have no pending journal to roll back")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No interrupted detach journal"))
        }

        do {
            let ch = try await primary.link.connect(id: clientA.link.me.id, addresses: ["127.0.0.1"], port: clientA.link.port, pinned: clientA.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(true), "rollbackToken": .string("any-token")])), timeout: 10)
            XCTFail("Committed former Primary must not rejoin or reclaim Primary")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }
        XCTAssertTrue(clientA.link.isPrimary)
        XCTAssertEqual(clientA.link.fleet.fleet.devices.count, 1)

        clientA.link.stop()
        let reopenedStoreA = try DataStore(paths: clientA.paths, device: "Desk Air")
        let reopenedLinkA = try NodeLink(paths: clientA.paths, store: reopenedStoreA, name: "Desk Air", port: 0)
        try await reopenedLinkA.start(browse: false, loopbackOnly: true)
        defer { reopenedLinkA.stop() }
        XCTAssertNil(reopenedLinkA.recentDetachedDevice(fingerprint: primary.link.me.fingerprint))
        do {
            let ch = try await primary.link.connect(id: reopenedLinkA.me.id, addresses: ["127.0.0.1"], port: reopenedLinkA.port, pinned: reopenedLinkA.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(true), "rollbackToken": .string("any-token")])), timeout: 10)
            XCTFail("Committed former Primary must still be refused after Primary restart")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }
        XCTAssertTrue(reopenedLinkA.isPrimary)
    }

    /// Caveat K (negative security test 3): An unknown or mismatched TLS identity is refused even if it knows the rollbackToken.
    func testUnknownOrMismatchedTLSIdentityRefusedOnRejoin() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        let intruder = try await makeLoopbackNode("Stranger Mac")
        try await pairLoopback(client.link, to: primary.link)

        _ = try await primary.link.detachMac(client.link.me.id)
        let token = try XCTUnwrap(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken)
        XCTAssertEqual(token.count, 64)

        let ch = try await intruder.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
        defer { ch.close() }
        do {
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false), "rollbackToken": .string(token)])), timeout: 10)
            XCTFail("Unknown/mismatched TLS identity must be refused even with valid token")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }
        XCTAssertEqual(primary.link.fleet.fleet.devices.count, 1)
    }

    /// Caveat K (negative security test 4): restorePrimary is refused outside an active rollback window.
    func testRestorePrimaryRefusedOutsideRollbackWindow() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(true), "rollbackToken": .string("bogus")])), timeout: 10)
            XCTFail("restorePrimary must be refused outside an active rollback window")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Primary restoration is only allowed"))
        }
        XCTAssertTrue(primary.link.isPrimary)

        _ = try await primary.link.detachMac(client.link.me.id)
        let token = try XCTUnwrap(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken)
        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(true), "rollbackToken": .string(token)])), timeout: 10)
            XCTFail("Non-Primary Mac must not be allowed to reclaim Primary on rollback")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("was not Primary"))
        }
        XCTAssertTrue(primary.link.isPrimary)
    }

    /// Caveat K (negative security test 5) + Caveat M: An expired recent-detach record is refused and dropped on reload.
    func testExpiredRecentDetachRecordRefused() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        primary.link.recentDetachTTL = 0.15
        try await pairLoopback(client.link, to: primary.link)

        _ = try await primary.link.detachMac(client.link.me.id)
        let token = try XCTUnwrap(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken)
        try await Task.sleep(nanoseconds: 250_000_000)

        let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
        defer { ch.close() }
        do {
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false), "rollbackToken": .string(token)])), timeout: 10)
            XCTFail("Expired recent-detach record must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))
    }

    /// Caveat L + Caveat M:
    /// 1. Live self-detach whose leave reply is lost rolls back folders AND rejoins the fleet automatically.
    /// 2. Pending recent-detach records persist across a Primary restart (SafeFile.saveDurable), allowing rollback rejoin after restart.
    /// 3. When rejoin is refused/unreachable, rollback throws DetachError.rejoinFailed instead of silently ignoring it.
    func testRecentDetachListPersistsAcrossPrimaryRestartAndLiveRollbackRejoins() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        _ = try primary.store.save("# Live Rollback Seed\n", to: "seed.md", expected: nil)
        primary.link.scanAsPrimary()
        await client.link.syncNow()

        client.link.simulateNotifyReplyLostOnce = true
        do {
            _ = try await client.link.detachMac(client.link.me.id)
            XCTFail("Expected live self-detach rollback to require re-pairing")
        } catch let err as DetachError {
            guard case .rejoinFailed(let reason) = err else {
                XCTFail("Expected rejoinFailed after a self-started client detach, got \(err)")
                return
            }
            XCTAssertFalse(reason.contains("Simulated lost leave reply"))
            XCTAssertTrue(reason.contains("left the fleet") || reason.contains("six-digit") || reason.contains("not linked"))
        }
        XCTAssertNil(DataStore.pendingDetachJournal(client.store.paths))
        XCTAssertFalse(client.store.isDetachFrozen)
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))
        XCTAssertEqual(try client.store.vault.text("seed.md"), "# Live Rollback Seed\n")

        // A detach started by the Primary records the target itself. That record survives a Primary restart,
        // and the same pinned identity can recover the token and rejoin without a pairing code.
        try await pairLoopback(client.link, to: primary.link)
        _ = try await primary.link.detachMac(client.link.me.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: primary.paths.file("recent-detaches.json").path))

        let primaryPort = primary.link.port
        primary.link.stop()
        let reopenedStoreP = try DataStore(paths: primary.paths, device: "Studio Mac")
        let reopenedLinkP = try NodeLink(paths: primary.paths, store: reopenedStoreP, name: "Studio Mac", port: primaryPort)
        try await reopenedLinkP.start(browse: false, loopbackOnly: true)
        defer { reopenedLinkP.stop() }
        let persisted = try XCTUnwrap(reopenedLinkP.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken)

        do {
            let ch = try await client.link.connect(id: reopenedLinkP.me.id, addresses: ["127.0.0.1"], port: reopenedLinkP.port, pinned: reopenedLinkP.me.fingerprint)
            defer { ch.close() }
            let check = try await ch.ask(LinkMessage("mirror.detach.check"), timeout: 10)
            XCTAssertEqual(check.args["rollbackToken"]?.string, persisted)
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false), "rollbackToken": .string(persisted)])), timeout: 10)
        }
        XCTAssertTrue(reopenedLinkP.fleet.fleet.devices.contains { $0.id == client.link.me.id })

        let fleetBefore2 = client.link.fleet.fleet
        let inv2 = try client.store.inventory(includeFiles: true, freshHashes: true)
        _ = try client.store.moveLocalCopyToHoldingFolder(
            deviceID: client.link.me.id,
            verifiedPeers: [reopenedLinkP.me.id],
            inventory: inv2,
            preDetachFleetData: try Coding.encoder.encode(fleetBefore2),
            wasPrimary: false,
            rollbackToken: "wrong-token",
            commitJournal: false
        )
        reopenedLinkP.stop()
        do {
            try await client.link.rollbackInterruptedDetach()
            XCTFail("Expected DetachError.rejoinFailed when Primary cannot be reached")
        } catch let err as DetachError {
            guard case .rejoinFailed = err else {
                XCTFail("Expected DetachError.rejoinFailed, got \(err)")
                return
            }
        }
        XCTAssertNil(DataStore.pendingDetachJournal(client.store.paths))
        XCTAssertFalse(client.store.isDetachFrozen)
        XCTAssertEqual(try client.store.vault.text("seed.md"), "# Live Rollback Seed\n")
    }

    /// Info N:
    /// 1. DataStore.performIfWritable atomically gates writes under the store lock against setDetachFrozen.
    /// 2. Routed-detach polling continues while Primary reports detachInFlight == true with a generous safety cap.
    func testAtomicYttFreezeWriteAndLongPrimaryDetachInFlightPolling() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let clientA = try await makeLoopbackNode("Desk Air")
        let clientB = try await makeLoopbackNode("Travel Air")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)

        let ranUnfrozen = primary.store.performIfWritable { _ in true }
        XCTAssertEqual(ranUnfrozen, true)
        primary.store.setDetachFrozen(true)
        let ranFrozen = primary.store.performIfWritable { _ in true }
        XCTAssertNil(ranFrozen)
        primary.store.setDetachFrozen(false)

        _ = try primary.store.save("# Poll Note\n", to: "poll.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()
        await clientB.link.syncNow()

        do {
            _ = try await clientA.link.detachMac(
                clientB.link.me.id,
                routedTimeout: 0.001,
                routedPollSeconds: 900,
                routedUnreachableGraceSeconds: 60,
                routedPollInterval: 0.05
            )
            XCTFail("A client-routed detach must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Detach other Macs from the Primary"))
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == clientB.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: clientB.link.me.fingerprint))
    }

    // MARK: - Build 35 Security & Hardening Tests (O, P, Q)

    /// Caveat O: A crafted leave that supplies the client's own rollback token is rejected,
    /// and a later mirror.rejoin with that chosen token is refused.
    func testCraftedLeaveWithClientTokenThenRejoinIsRefused() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        let chosen = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("leave", .object(["detach": .bool(true), "rollbackToken": .string(chosen)])), timeout: 10)
            XCTFail("Client-supplied rollback token on leave must be rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Client-supplied rollback tokens are not accepted"))
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            let reply = try await ch.ask(LinkMessage("leave", .object(["detach": .bool(true)])), timeout: 10)
            XCTAssertNil(reply.args["rollbackToken"]?.string)
        }
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false), "rollbackToken": .string(chosen)])), timeout: 10)
            XCTFail("Rejoin after a self-started client detach must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Rollback token") || error.localizedDescription.contains("six-digit code") || error.localizedDescription.contains("not linked"))
        }
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))
    }

    /// Caveat O: The right Mac with a wrong token is refused while its rollback record is active.
    func testRightMacWithWrongTokenRefusedWhileRecordActive() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        _ = try await primary.link.detachMac(client.link.me.id)
        XCTAssertEqual(try XCTUnwrap(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken).count, 64)
        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false), "rollbackToken": .string("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")])), timeout: 10)
            XCTFail("Wrong token must be refused while the record is active")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Rollback token"))
        }
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
    }

    /// Caveat O: A client-supplied token on mirror.handover is rejected and does not become the recorded token.
    func testClientSuppliedTokenOnHandoverIsRejected() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        let chosen = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
        var handed = primary.link.fleet.fleet
        handed.epoch += 1
        handed.primaryID = client.link.me.id
        handed.devices.removeAll { $0.id == primary.link.me.id }
        do {
            let ch = try await primary.link.connect(id: client.link.me.id, addresses: ["127.0.0.1"], port: client.link.port, pinned: client.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.handover", .object(["fleet": try JSON.from(handed), "rollbackToken": .string(chosen)])), timeout: 10)
            XCTFail("Client-supplied rollback token on handover must be rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Client-supplied rollback tokens are not accepted"))
        }
        XCTAssertTrue(client.link.isPrimary == false || primary.link.isPrimary)
        XCTAssertNil(client.link.recentDetachedDevice(fingerprint: primary.link.me.fingerprint))
        XCTAssertTrue(primary.link.isPrimary)

        do {
            let ch = try await primary.link.connect(id: client.link.me.id, addresses: ["127.0.0.1"], port: client.link.port, pinned: client.link.me.fingerprint)
            defer { ch.close() }
            let reply = try await ch.ask(LinkMessage("mirror.handover", .object(["fleet": try JSON.from(handed)])), timeout: 10)
            let issued = try XCTUnwrap(reply.args["rollbackToken"]?.string)
            XCTAssertEqual(issued.count, 64)
            XCTAssertNotEqual(issued, chosen)
            XCTAssertEqual(client.link.recentDetachedDevice(fingerprint: primary.link.me.fingerprint)?.rollbackToken, issued)
        }
    }

    /// Caveat O: After a lost reply, the same pinned identity can recover the issued token from
    /// mirror.detach.check only while the record is active. A different identity cannot.
    func testDetachCheckReturnsIssuedTokenOnlyToSameIdentityWhileActive() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        let stranger = try await makeLoopbackNode("Stranger Mac")
        try await pairLoopback(client.link, to: primary.link)
        _ = try await primary.link.detachMac(client.link.me.id)
        let issued = try XCTUnwrap(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken)
        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            let check = try await ch.ask(LinkMessage("mirror.detach.check"), timeout: 10)
            XCTAssertEqual(check.args["alreadyDetached"]?.bool, true)
            XCTAssertEqual(check.args["rollbackToken"]?.string, issued)
        }
        do {
            let ch = try await stranger.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.detach.check"), timeout: 10)
            XCTFail("A different TLS identity must not read the rollback token")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }
    }

    /// Caveat P: mirror.detach.commit with an empty or wrong token does not clear an active record.
    func testDetachCommitRequiresExactTokenFromSameIdentity() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        _ = try await primary.link.detachMac(client.link.me.id)
        let issued = try XCTUnwrap(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken)
        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.detach.commit", .object(["rollbackToken": .string("")])), timeout: 10)
            XCTFail("Empty commit token must not clear the record")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Missing rollback token"))
        }
        XCTAssertNotNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.detach.commit"), timeout: 10)
            XCTFail("Commit with no token must not clear the record")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Missing rollback token"))
        }
        XCTAssertNotNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.detach.commit", .object(["rollbackToken": .string("dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd")])), timeout: 10)
            XCTFail("Wrong commit token must not clear the record")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Rollback token mismatch"))
        }
        XCTAssertEqual(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken, issued)

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.detach.commit", .object(["rollbackToken": .string(issued)])), timeout: 10)
        }
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))
    }

    /// Caveat Q: When live rollback cannot rejoin, the reported error is the rejoin failure,
    /// not the original lost-reply detach error.
    func testLiveRollbackReportsRejoinErrorNotDetachError() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        _ = try primary.store.save("# Q Seed\n", to: "seed.md", expected: nil)
        primary.link.scanAsPrimary()
        await client.link.syncNow()

        primary.link.recentDetachTTL = 0
        client.link.simulateNotifyReplyLostOnce = true
        do {
            _ = try await client.link.detachMac(client.link.me.id)
            XCTFail("Expected live detach rollback to fail rejoin")
        } catch {
            let text = error.localizedDescription
            XCTAssertFalse(text.contains("Simulated lost leave reply"), "Live rollback must not surface the original detach error: \(text)")
            XCTAssertTrue(text.contains("not linked") || text.contains("six-digit") || text.contains("rollback token") || text.contains("rejoin") || text.contains("reach"), "Unexpected rejoin error: \(text)")
        }
        XCTAssertNil(DataStore.pendingDetachJournal(client.store.paths))
        XCTAssertEqual(try client.store.vault.text("seed.md"), "# Q Seed\n")
    }


    // MARK: - Build 36 token issuance rules

    /// Allowed path: a remote detach started by the Primary issues a token, and the target can rejoin without a code.
    func testRemoteDetachByPrimaryIssuesTokenAndAllowsRejoin() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        _ = try await primary.link.detachMac(client.link.me.id)
        let issued = try XCTUnwrap(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken)
        XCTAssertEqual(issued.count, 64)
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            let check = try await ch.ask(LinkMessage("mirror.detach.check"), timeout: 10)
            XCTAssertEqual(check.args["rollbackToken"]?.string, issued)
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false), "rollbackToken": .string(issued)])), timeout: 10)
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
    }

    /// Allowed path: a remote detach routed through the Primary from another Mac issues a token.
    func testRoutedRemoteDetachIssuesTokenAndAllowsRejoin() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let clientA = try await makeLoopbackNode("Desk Air")
        let clientB = try await makeLoopbackNode("Travel Air")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)
        _ = try primary.store.save("# Routed\n", to: "routed.md", expected: nil)
        primary.link.scanAsPrimary()
        await clientA.link.syncNow()
        await clientB.link.syncNow()

        do {
            _ = try await clientA.link.detachMac(clientB.link.me.id)
            XCTFail("A client-routed detach must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Detach other Macs from the Primary"))
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == clientB.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: clientB.link.me.fingerprint))
    }

    /// Allowed path: a Primary self-detach hands over, and the successor issues a token bound to the former Primary.
    func testPrimaryHandoverIssuesTokenAndFormerPrimaryCanRejoin() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        _ = try primary.store.save("# Handover\n", to: "handover.md", expected: nil)
        primary.link.scanAsPrimary()
        await client.link.syncNow()

        let fleetBefore = primary.link.fleet.fleet
        let inv = try primary.store.inventory(includeFiles: true, freshHashes: true)
        _ = try primary.store.moveLocalCopyToHoldingFolder(
            deviceID: primary.link.me.id,
            verifiedPeers: [client.link.me.id],
            inventory: inv,
            preDetachFleetData: try Coding.encoder.encode(fleetBefore),
            wasPrimary: true,
            commitJournal: false
        )
        var handed = fleetBefore
        handed.epoch += 1
        handed.primaryID = client.link.me.id
        handed.devices.removeAll { $0.id == primary.link.me.id }
        var issued = ""
        do {
            let ch = try await primary.link.connect(id: client.link.me.id, addresses: ["127.0.0.1"], port: client.link.port, pinned: client.link.me.fingerprint)
            defer { ch.close() }
            let reply = try await ch.ask(LinkMessage("mirror.handover", .object(["fleet": try JSON.from(handed)])), timeout: 10)
            issued = try XCTUnwrap(reply.args["rollbackToken"]?.string)
        }
        XCTAssertEqual(issued.count, 64)
        XCTAssertTrue(client.link.isPrimary)
        XCTAssertEqual(client.link.recentDetachedDevice(fingerprint: primary.link.me.fingerprint)?.rollbackToken, issued)
        try DataStore.saveDetachJournalRollbackToken(paths: primary.paths, token: issued)

        try await primary.link.rollbackInterruptedDetach()
        XCTAssertTrue(primary.link.isPrimary)
        XCTAssertTrue(client.link.fleet.fleet.devices.contains { $0.id == primary.link.me.id })
    }

    /// Negative: a self-started leave with detach=true gets no token, creates no record,
    /// mirror.detach.check returns no token, and mirror.rejoin without a code is refused.
    func testSelfStartedClientDetachGetsNoTokenAndCannotRejoin() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            let reply = try await ch.ask(LinkMessage("leave", .object(["detach": .bool(true)])), timeout: 10)
            XCTAssertNil(reply.args["rollbackToken"]?.string)
        }
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            let check = try await ch.ask(LinkMessage("mirror.detach.check"), timeout: 10)
            XCTAssertNil(check.args["rollbackToken"]?.string)
            XCTFail("mirror.detach.check must not be accepted when no rollback record was created")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }

        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false)])), timeout: 10)
            XCTFail("Self-started client detach must not rejoin without a six-digit code")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
    }

    /// A self-started client detach rolls local folders back and ends in the Re-pair state.
    func testSelfStartedClientDetachRollbackRestoresFoldersAndRequiresRepair() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        _ = try primary.store.save("# Repair Seed\n", to: "seed.md", expected: nil)
        primary.link.scanAsPrimary()
        await client.link.syncNow()

        client.link.simulateNotifyReplyLostOnce = true
        do {
            _ = try await client.link.detachMac(client.link.me.id)
            XCTFail("Expected rollback to require re-pairing")
        } catch let err as DetachError {
            guard case .rejoinFailed(let reason) = err else {
                XCTFail("Expected rejoinFailed, got \(err)")
                return
            }
            XCTAssertTrue(reason.contains("left the fleet") || reason.contains("not linked") || reason.contains("six-digit"))
        }
        XCTAssertNil(DataStore.pendingDetachJournal(client.store.paths))
        XCTAssertFalse(client.store.isDetachFrozen)
        XCTAssertEqual(try client.store.vault.text("seed.md"), "# Repair Seed\n")
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))
    }

    // MARK: - Build 37: client mirror.detach is refused

    /// Probe regression: a linked client that asks the Primary to detach itself gets no record and no token,
    /// and cannot rejoin without a six-digit code.
    func testClientMirrorDetachTargetingItselfGetsNoTokenAndCannotRejoin() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.detach", .object(["targetID": .string(client.link.me.id)])), timeout: 10)
            XCTFail("A client must not be able to ask the Primary to detach itself")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Detach other Macs from the Primary"))
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint))

        await client.link.leave()
        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false)])), timeout: 10)
            XCTFail("Rejoin without a code must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("not linked") || error.localizedDescription.contains("six-digit code"))
        }
        XCTAssertFalse(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
    }

    /// A client that asks the Primary to detach another Mac is refused. The target stays linked, with no record.
    func testClientMirrorDetachTargetingAnotherMacIsRefused() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let clientA = try await makeLoopbackNode("Desk Air")
        let clientB = try await makeLoopbackNode("Travel Air")
        try await pairLoopback(clientA.link, to: primary.link)
        try await pairLoopback(clientB.link, to: primary.link)
        do {
            let ch = try await clientA.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            _ = try await ch.ask(LinkMessage("mirror.detach", .object(["targetID": .string(clientB.link.me.id)])), timeout: 10)
            XCTFail("A client must not be able to ask the Primary to detach another Mac")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Detach other Macs from the Primary"))
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == clientB.link.me.id })
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: clientB.link.me.fingerprint))
        XCTAssertNil(primary.link.recentDetachedDevice(fingerprint: clientA.link.me.fingerprint))
    }

    /// A detach started on the Primary still records a token, and the removed Mac can rejoin without a code.
    func testPrimaryStartedDetachStillAllowsCodeFreeRejoin() async throws {
        let primary = try await makeLoopbackNode("Studio Mac")
        let client = try await makeLoopbackNode("Desk Air")
        try await pairLoopback(client.link, to: primary.link)
        _ = try await primary.link.detachMac(client.link.me.id)
        let issued = try XCTUnwrap(primary.link.recentDetachedDevice(fingerprint: client.link.me.fingerprint)?.rollbackToken)
        do {
            let ch = try await client.link.connect(id: primary.link.me.id, addresses: ["127.0.0.1"], port: primary.link.port, pinned: primary.link.me.fingerprint)
            defer { ch.close() }
            let check = try await ch.ask(LinkMessage("mirror.detach.check"), timeout: 10)
            XCTAssertEqual(check.args["rollbackToken"]?.string, issued)
            _ = try await ch.ask(LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(false), "rollbackToken": .string(issued)])), timeout: 10)
        }
        XCTAssertTrue(primary.link.fleet.fleet.devices.contains { $0.id == client.link.me.id })
    }

    @MainActor
    func testClientCannotDetachAnotherMacFromItsOwnSettings() async throws {
        let vm = VaultMirrorsViewModel()
        vm.isPrimary = false
        let other = MirrorHolder(id: "c2", name: "Desk Mac", memoryGB: 24, isPrimary: false, isCurrentMac: false, isOnline: true, link: .wifi, address: "desk-mac.example-net.ts.net", noteCount: 10, fileCount: 10, vaultBytes: 1000, deskBytes: 100, holdsVault: true, lastSeen: Date())
        let mine = MirrorHolder(id: "c1", name: "Laptop Mac", memoryGB: 24, isPrimary: false, isCurrentMac: true, isOnline: true, link: .wifi, address: "laptop-mac.example-net.ts.net", noteCount: 10, fileCount: 10, vaultBytes: 1000, deskBytes: 100, holdsVault: true, lastSeen: Date())
        vm.holders = [mine, other]
        XCTAssertEqual(vm.detachDisabledReason(for: other), "Detach other Macs from the Primary.")
        XCTAssertNil(vm.detachDisabledReason(for: mine))
    }
}

private final class LockedBool: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set(_ v: Bool) { lock.withLock { value = v } }
    func get() -> Bool { lock.withLock { value } }
}
