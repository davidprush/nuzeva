import Foundation
import NuzevaCore
import NuzevaStore

/// One Mac in the fleet that holds the vault and SecondBrain data, with its live or last-reported counts and sizes.
public struct MirrorHolder: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var chip: String
    public var memoryGB: Int
    public var isPrimary: Bool
    public var isCurrentMac: Bool
    public var isOnline: Bool
    public var link: LinkKind?
    public var address: String
    public var noteCount: Int
    public var fileCount: Int
    public var vaultBytes: Int64
    public var deskBytes: Int64
    public var holdsVault: Bool
    public var lastSeen: Date?

    public var totalBytes: Int64 { vaultBytes + deskBytes }

    public init(
        id: String,
        name: String,
        chip: String = "",
        memoryGB: Int = 0,
        isPrimary: Bool = false,
        isCurrentMac: Bool = false,
        isOnline: Bool = false,
        link: LinkKind? = nil,
        address: String = "",
        noteCount: Int = 0,
        fileCount: Int = 0,
        vaultBytes: Int64 = 0,
        deskBytes: Int64 = 0,
        holdsVault: Bool = true,
        lastSeen: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.chip = chip
        self.memoryGB = memoryGB
        self.isPrimary = isPrimary
        self.isCurrentMac = isCurrentMac
        self.isOnline = isOnline
        self.link = link
        self.address = address
        self.noteCount = noteCount
        self.fileCount = fileCount
        self.vaultBytes = vaultBytes
        self.deskBytes = deskBytes
        self.holdsVault = holdsVault
        self.lastSeen = lastSeen
    }
}

/// Live stage of a safe detach flow.
public enum DetachPhase: Sendable, Equatable {
    case idle
    case freezingAndDraining(macName: String)
    case stoppingSync(macName: String)
    case verifying(macName: String, checked: Int, total: Int)
    case stillVerifyingOnPrimary(macName: String, primaryName: String)
    case rechecking(macName: String)
    case removingLocalCopy(macName: String)
    case completed(macName: String, holdingFolder: URL?, verifiedPeers: [String])
    case blocked(macName: String, reason: String)
    case rejoinFailed(macName: String, reason: String)
    case cancelled(macName: String)
}

/// Verified copy proof from one remaining Mac.
public struct PeerVerification: Codable, Sendable, Equatable {
    public var peerID: String
    public var peerName: String
    public var noteCount: Int
    public var fileCount: Int
    public var totalBytes: Int64
    public var filesDigest: String
    public var deskDigest: String
    public var deskContentDigest: String
}

/// Returned only when detach succeeds completely.
public struct DetachOutcome: Codable, Sendable, Equatable {
    public var detachedID: String
    public var detachedName: String
    public var holdingFolder: URL?
    public var verifiedPeers: [PeerVerification]
    public var noteCount: Int
    public var fileCount: Int
    public var totalBytes: Int64
}

/// Explicit, actionable reasons a detach was blocked (in every error case, nothing is deleted).
public enum DetachError: LocalizedError, Sendable, Equatable {
    case unknownMac
    case lastHolder(name: String)
    case primaryMustDetachLocally(name: String)
    case cancelled
    case storeUnavailable(reason: String)
    case peerUnreachable(name: String)
    case countMismatch(peer: String, expectedNotes: Int, actualNotes: Int)
    case missingFiles(peer: String, paths: [String])
    case hashMismatch(peer: String, path: String)
    case sizeMismatch(peer: String, path: String)
    case deskMismatch(peer: String)
    case localDataChangedDuringVerification(name: String)
    case handoverFailed(reason: String)
    case primaryLeaveFailed(name: String, reason: String)
    case remoteDetachFailed(name: String, reason: String)
    case rejoinFailed(reason: String)

    public var errorDescription: String? {
        switch self {
        case .unknownMac:
            return "That Mac is not in the linked fleet. No local files were removed."
        case .lastHolder(let name):
            return "Cannot detach \(name): it is the last Mac holding the vault and SecondBrain data. Add another mirror first."
        case .primaryMustDetachLocally(let name):
            return "Cannot detach the Primary (\(name)) from another Mac. Open Settings \u{203A} Vault & Mirrors on \(name), or move Primary to another Mac first. No files were removed."
        case .cancelled:
            return "Detach cancelled. Sync resumed and no local files were removed."
        case .storeUnavailable(let reason):
            return "Cannot verify this Mac's local copy: \(reason) No local files were removed."
        case .peerUnreachable(let name):
            return "\(name) is unreachable, so its copy cannot be verified. Bring it online or sync again first. No local files were removed."
        case .countMismatch(let peer, let expected, let actual):
            return "\(peer) reports \(actual) notes, fewer than the \(expected) notes on the detaching Mac. Sync again before detaching. No local files were removed."
        case .missingFiles(let peer, let paths):
            let sample = paths.prefix(3).joined(separator: ", ")
            let more = paths.count > 3 ? " and \(paths.count - 3) more" : ""
            return "\(peer) is missing \(paths.count) file\(paths.count == 1 ? "" : "s") (\(sample)\(more)). Sync again before detaching. No local files were removed."
        case .hashMismatch(let peer, let path):
            return "\(peer) holds a different version of \(path). Sync again before detaching. No local files were removed."
        case .sizeMismatch(let peer, let path):
            return "\(peer) holds a different size for \(path). Sync again before detaching. No local files were removed."
        case .deskMismatch(let peer):
            return "\(peer) has different SecondBrain desk data. Sync again before detaching. No local files were removed."
        case .localDataChangedDuringVerification(let name):
            return "Data on \(name) changed during verification, so detach was aborted. Sync again and retry. No local files were removed."
        case .handoverFailed(let reason):
            return "Could not hand over Primary role before detaching: \(reason) No local files were removed."
        case .primaryLeaveFailed(let name, let reason):
            return "Could not notify Primary (\(name)) to leave the fleet: \(reason) No local files were removed."
        case .remoteDetachFailed(let name, let reason):
            return "Could not detach \(name): \(reason) No files were removed."
        case .rejoinFailed(let reason):
            return "Local folders were restored, but this Mac could not rejoin the fleet automatically: \(reason)"
        }
    }
}

/// Pure verifier enforcing the strict safe interpretation:
/// EVERY remaining Mac must hold every vault file on the detaching Mac (exact path, fresh SHA-256 hash, and byte size)
/// plus identical SecondBrain metadata AND full content digests before any detach may proceed.
public enum VaultMirrorVerifier {
    public static func verify(
        local: VaultInventory,
        against peers: [(id: String, name: String, inventory: VaultInventory)]
    ) throws -> [PeerVerification] {
        guard !peers.isEmpty else { throw DetachError.lastHolder(name: "this Mac") }
        var verified: [PeerVerification] = []
        verified.reserveCapacity(peers.count)
        for peer in peers {
            let remote = peer.inventory
            if remote.noteCount < local.noteCount {
                throw DetachError.countMismatch(peer: peer.name, expectedNotes: local.noteCount, actualNotes: remote.noteCount)
            }
            var missing: [String] = []
            for (path, localEntry) in local.files.sorted(by: { $0.key < $1.key }) {
                guard let remoteEntry = remote.files[path] else {
                    missing.append(path)
                    continue
                }
                if remoteEntry.sha != localEntry.sha {
                    throw DetachError.hashMismatch(peer: peer.name, path: path)
                }
                if remoteEntry.size != localEntry.size {
                    throw DetachError.sizeMismatch(peer: peer.name, path: path)
                }
            }
            if !missing.isEmpty {
                throw DetachError.missingFiles(peer: peer.name, paths: missing)
            }
            if remote.deskDigest != local.deskDigest || remote.deskContentDigest != local.deskContentDigest {
                throw DetachError.deskMismatch(peer: peer.name)
            }
            verified.append(PeerVerification(
                peerID: peer.id,
                peerName: peer.name,
                noteCount: remote.noteCount,
                fileCount: remote.fileCount,
                totalBytes: remote.totalBytes,
                filesDigest: remote.filesDigest,
                deskDigest: remote.deskDigest,
                deskContentDigest: remote.deskContentDigest
            ))
        }
        return verified
    }
}

public extension NodeLink {
    /// Refreshes this Mac's own note count, file count, vault bytes, and SecondBrain desk bytes in the fleet record.
    func refreshOwnInventory() {
        guard let inv = try? store.inventory(includeFiles: false) else { return }
        fleet.edit { f in
            guard let i = f.devices.firstIndex(where: { $0.id == me.id }) else { return }
            f.devices[i].notes = inv.noteCount
            f.devices[i].fileCount = inv.fileCount
            f.devices[i].vaultBytes = inv.vaultBytes
            f.devices[i].deskBytes = inv.deskBytes
            f.devices[i].vaultDigest = inv.filesDigest
            f.devices[i].deskDigest = inv.deskDigest
            f.devices[i].holdsVault = true
        }
    }

    /// Returns all Macs that hold the vault and SecondBrain data, sorted Primary first, then current Mac, then by name.
    func mirrorHolders() -> [MirrorHolder] {
        let localInv = try? store.inventory(includeFiles: false)
        let f = fleet.fleet
        let holders = f.devices.map { d -> MirrorHolder in
            let isMe = d.id == me.id
            let noteCount = isMe ? (localInv?.noteCount ?? d.notes) : d.notes
            let fileCount = isMe ? (localInv?.fileCount ?? d.fileCount) : d.fileCount
            let vaultBytes = isMe ? (localInv?.vaultBytes ?? d.vaultBytes) : d.vaultBytes
            let deskBytes = isMe ? (localInv?.deskBytes ?? d.deskBytes) : d.deskBytes
            let addr: String
            if isMe {
                addr = isLoopbackOnly ? "127.0.0.1" : (Interfaces.preferredHost(from: Interfaces.reachableNames()) ?? d.preferredAddress)
            } else {
                addr = d.preferredAddress
            }
            return MirrorHolder(
                id: d.id,
                name: d.info.name,
                chip: d.info.chip,
                memoryGB: d.info.memoryGB,
                isPrimary: d.id == f.primaryID,
                isCurrentMac: isMe,
                isOnline: isMe ? true : d.isOnline,
                link: isMe ? .local : d.link,
                address: addr,
                noteCount: noteCount,
                fileCount: fileCount,
                vaultBytes: vaultBytes,
                deskBytes: deskBytes,
                holdsVault: d.holdsVault,
                lastSeen: isMe ? Date() : d.lastSeen
            )
        }
        return holders.sorted {
            if $0.isPrimary != $1.isPrimary { return $0.isPrimary }
            if $0.isCurrentMac != $1.isCurrentMac { return $0.isCurrentMac }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Queries one peer Mac for its full live vault manifest (fresh SHA-256 hashes, sizes) and SecondBrain content digest.
    func fetchPeerInventory(_ peer: Device, fresh: Bool = true, timeout: Double = 20) async throws -> VaultInventory {
        let ch: Channel
        do {
            ch = try await connect(id: peer.id, addresses: peer.addresses, port: peer.port, pinned: peer.fingerprint)
        } catch {
            throw DetachError.peerUnreachable(name: peer.info.name)
        }
        defer { ch.close() }
        do {
            let reply = try await ch.ask(LinkMessage("mirror.verify", .object(["fresh": .bool(fresh)])), timeout: timeout)
            return try Coding.decoder.decode(VaultInventory.self, from: reply.body)
        } catch {
            throw DetachError.peerUnreachable(name: peer.info.name)
        }
    }

    /// Safely detaches a Mac from the fleet:
    /// - Refuses if it is the last Mac holding the vault and SecondBrain data.
    /// - Self-detach: freezes local & incoming writes, suspends & drains in-flight sync, computes fresh SHA-256 &
    ///   SecondBrain content digest, verifies EVERY remaining Mac, rechecks local inventory immediately before
    ///   finalizing, requires Primary handover or leave notification to succeed, and moves local folders via a
    ///   resumable/rollback-capable journal (leaving adopted vaults in place unless explicitly opted in).
    /// - Remote detach from Primary: fetches the TARGET Mac's live fresh inventory, verifies EVERY remaining Mac
    ///   holds all of the target's files and SecondBrain contents, unlinks target, and confirms removal.
    /// - Remote detach from non-Primary: blocks detaching the Primary with an explicit error; routes detaching
    ///   another non-Primary Mac through the Primary and verifies removal before reporting success.
    func detachMac(
        _ targetID: String,
        moveAdoptedVault: Bool = false,
        holdingParent: URL? = nil,
        routedTimeout: Double = 180,
        routedPollSeconds: Double = 900,
        routedUnreachableGraceSeconds: Double = 60,
        routedPollInterval: Double = 2,
        shouldCancel: @escaping @Sendable () -> Bool = { false },
        progress: @escaping @Sendable (DetachPhase) -> Void = { _ in }
    ) async throws -> DetachOutcome {
        let f = fleet.fleet
        guard let target = f.devices.first(where: { $0.id == targetID }) else {
            throw DetachError.unknownMac
        }
        let targetName = target.info.name
        let remaining = f.devices.filter { $0.id != targetID && $0.holdsVault }
        guard !remaining.isEmpty else {
            let err = DetachError.lastHolder(name: targetName)
            progress(.blocked(macName: targetName, reason: err.localizedDescription))
            throw err
        }

        let checkCancelled: () throws -> Void = {
            if Task.isCancelled || shouldCancel() {
                progress(.cancelled(macName: targetName))
                throw DetachError.cancelled
            }
        }

        try checkCancelled()

        let detachingSelf = targetID == me.id

        // Remote detach initiated from a non-Primary Mac:
        if !detachingSelf && !isPrimary {
            if targetID == f.primaryID {
                let err = DetachError.primaryMustDetachLocally(name: targetName)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
            guard let primary = f.primary else {
                let err = DetachError.remoteDetachFailed(name: targetName, reason: "No Primary Mac is configured.")
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
            progress(.verifying(macName: targetName, checked: 0, total: remaining.count))
            let ch: Channel
            do {
                ch = try await connect(id: primary.id, addresses: primary.addresses, port: primary.port, pinned: primary.fingerprint)
            } catch {
                let err = DetachError.peerUnreachable(name: primary.info.name)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
            defer { ch.close() }
            do {
                let reply = try await ch.ask(LinkMessage("mirror.detach", .object(["targetID": .string(targetID)])), timeout: routedTimeout)
                let outcome = try Coding.decoder.decode(DetachOutcome.self, from: reply.body)
                if let updatedFleet = try reply.args["fleet"]?.decode(Fleet.self) {
                    fleet.adopt(updatedFleet)
                }
                guard !fleet.fleet.devices.contains(where: { $0.id == targetID }) else {
                    let err = DetachError.remoteDetachFailed(name: targetName, reason: "Primary did not confirm removal of \(targetName).")
                    progress(.blocked(macName: targetName, reason: err.localizedDescription))
                    throw err
                }
                log("\(targetName) detached via Primary (\(primary.info.name))")
                onStatus?()
                progress(.completed(macName: targetName, holdingFolder: nil, verifiedPeers: outcome.verifiedPeers.map(\.peerName)))
                return outcome
            } catch let e as DetachError {
                progress(.blocked(macName: targetName, reason: e.localizedDescription))
                throw e
            } catch {
                // If the routed request timed out or dropped while Primary may still be verifying, show
                // "Still verifying on the Primary..." and poll Primary's fleet state for as long as Primary
                // confirms detachInFlight == true, bounded by a generous safety cap.
                progress(.stillVerifyingOnPrimary(macName: targetName, primaryName: primary.info.name))
                let hardDeadline = Date().addingTimeInterval(max(0, routedPollSeconds))
                let unreachableGrace = max(0, routedUnreachableGraceSeconds)
                var unreachableSince: Date? = nil
                let intervalNs = UInt64(max(0.05, routedPollInterval) * 1_000_000_000)
                while true {
                    try checkCancelled()
                    var reachedPrimary = false
                    if let checkCh = try? await connect(id: primary.id, addresses: primary.addresses, port: primary.port, pinned: primary.fingerprint) {
                        defer { checkCh.close() }
                        if let hello = try? await checkCh.ask(LinkMessage("hello", .object(["detachTargetID": .string(targetID)])), timeout: 10),
                           let latest = try? hello.args["fleet"]?.decode(Fleet.self) {
                            reachedPrimary = true
                            unreachableSince = nil
                            fleet.adopt(latest)
                            if !latest.devices.contains(where: { $0.id == targetID }) {
                                log("\(targetName) detached via Primary (\(primary.info.name))")
                                onStatus?()
                                progress(.completed(macName: targetName, holdingFolder: nil, verifiedPeers: remaining.map(\.info.name)))
                                return DetachOutcome(detachedID: targetID, detachedName: targetName, holdingFolder: nil, verifiedPeers: [], noteCount: target.notes, fileCount: target.fileCount, totalBytes: target.vaultBytes + target.deskBytes)
                            }
                            let stillRunning = hello.args["detachInFlight"]?.bool ?? false
                            if !stillRunning {
                                break
                            }
                        }
                    }
                    let now = Date()
                    if !reachedPrimary {
                        if unreachableSince == nil { unreachableSince = now }
                        if now.timeIntervalSince(unreachableSince!) >= unreachableGrace { break }
                    }
                    if now >= hardDeadline { break }
                    try? await Task.sleep(nanoseconds: intervalNs)
                }
                let err = DetachError.remoteDetachFailed(name: targetName, reason: error.localizedDescription)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
        }

        // Freeze + drain before snapshotting:
        // - Self-detach: acquire non-expiring local detach freeze (blocks every vault & desk write path + incoming sync) and drain SyncClient.
        // - Remote detach (Primary): send mirror.freeze to target Mac (blocks target writes + drains target sync) with a renewable lease,
        //   and always send mirror.unfreeze on completion, error, or cancel.
        var finalized = false
        let remoteFreezeToken: String? = detachingSelf ? nil : UUID().uuidString
        var remoteFreezeAttempted = false
        var remoteRenewTask: Task<Void, Never>? = nil

        if detachingSelf {
            progress(.freezingAndDraining(macName: targetName))
            acquireLocalDetachFreeze()
            await client.suspendAndDrain()
        } else if let token = remoteFreezeToken {
            progress(.freezingAndDraining(macName: targetName))
            remoteFreezeAttempted = true
            do {
                try await sendRemoteDetachFreeze(to: target, op: "mirror.freeze", token: token, leaseSeconds: 90)
            } catch {
                // Best-effort unfreeze in case mirror.freeze reached the target and froze it before the reply was lost.
                try? await sendRemoteDetachFreeze(to: target, op: "mirror.unfreeze", token: token, leaseSeconds: nil)
                let err = DetachError.peerUnreachable(name: targetName)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
            remoteRenewTask = Task.detached { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                    guard !Task.isCancelled, let self else { break }
                    try? await self.sendRemoteDetachFreeze(to: target, op: "mirror.freeze.renew", token: token, leaseSeconds: 90)
                }
            }
        }
        defer {
            remoteRenewTask?.cancel()
            if detachingSelf && !finalized {
                releaseLocalDetachFreeze()
                client.setSyncSuspended(false)
            }
        }

        do {

        try checkCancelled()

        // Snapshot the TARGET Mac's live fresh inventory (local for self-detach, remote peer for remote detach).
        let targetInv: VaultInventory
        if detachingSelf {
            do {
                targetInv = try store.inventory(includeFiles: true, freshHashes: true)
            } catch {
                let err = DetachError.storeUnavailable(reason: error.localizedDescription)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
        } else {
            progress(.verifying(macName: targetName, checked: 0, total: remaining.count))
            do {
                targetInv = try await fetchPeerInventory(target, fresh: true)
            } catch let e as DetachError {
                progress(.blocked(macName: targetName, reason: e.localizedDescription))
                throw e
            } catch {
                let err = DetachError.peerUnreachable(name: targetName)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
        }

        // Snapshot EVERY remaining Mac with fresh SHA-256 hashes & SecondBrain content digests.
        var peerSnapshots: [(id: String, name: String, inventory: VaultInventory)] = []
        peerSnapshots.reserveCapacity(remaining.count)
        for (idx, peer) in remaining.enumerated() {
            try checkCancelled()
            progress(.verifying(macName: targetName, checked: idx, total: remaining.count))
            let remoteInv: VaultInventory
            if peer.id == me.id {
                do {
                    remoteInv = try store.inventory(includeFiles: true, freshHashes: true)
                } catch {
                    let err = DetachError.storeUnavailable(reason: error.localizedDescription)
                    progress(.blocked(macName: targetName, reason: err.localizedDescription))
                    throw err
                }
            } else {
                do {
                    remoteInv = try await fetchPeerInventory(peer, fresh: true)
                } catch let e as DetachError {
                    progress(.blocked(macName: targetName, reason: e.localizedDescription))
                    throw e
                } catch {
                    let err = DetachError.peerUnreachable(name: peer.info.name)
                    progress(.blocked(macName: targetName, reason: err.localizedDescription))
                    throw err
                }
            }
            peerSnapshots.append((id: peer.id, name: peer.info.name, inventory: remoteInv))
        }
        progress(.verifying(macName: targetName, checked: remaining.count, total: remaining.count))

        try checkCancelled()

        // Verify every remaining Mac holds 100% of target's files (fresh SHA-256 + size) and SecondBrain contents.
        let verified: [PeerVerification]
        do {
            verified = try VaultMirrorVerifier.verify(local: targetInv, against: peerSnapshots)
        } catch let e as DetachError {
            progress(.blocked(macName: targetName, reason: e.localizedDescription))
            throw e
        }

        try checkCancelled()

        if detachingSelf {
            // Immediate pre-finalize recheck: confirm nothing changed locally since the initial snapshot.
            progress(.rechecking(macName: targetName))
            let recheck: VaultInventory
            do {
                recheck = try store.inventory(includeFiles: true, freshHashes: true)
            } catch {
                let err = DetachError.storeUnavailable(reason: error.localizedDescription)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
            guard recheck.filesDigest == targetInv.filesDigest,
                  recheck.deskDigest == targetInv.deskDigest,
                  recheck.deskContentDigest == targetInv.deskContentDigest,
                  recheck.fileCount == targetInv.fileCount else {
                let err = DetachError.localDataChangedDuringVerification(name: targetName)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }

            try checkCancelled()

            // Two-phase commit order: move local folders under a durable journal FIRST while this Mac is
            // still linked in the fleet with its original role & pairing. If interrupted or rolled back,
            // rollback restores the folders and this Mac remains linked without re-pairing. Handover/leave
            // runs only after folders are safely moved; if handover/leave fails, folders are rolled back immediately.
            progress(.removingLocalCopy(macName: targetName))
            let preDetachFleetData = try? Coding.encoder.encode(f)
            let wasPrimary = isPrimary
            let holding = try store.moveLocalCopyToHoldingFolder(
                deviceID: me.id,
                verifiedPeers: verified.map(\.peerID),
                inventory: recheck,
                moveAdoptedVault: moveAdoptedVault,
                holdingParent: holdingParent,
                preDetachFleetData: preDetachFleetData,
                wasPrimary: wasPrimary,
                rollbackToken: nil,
                commitJournal: false
            )

            let issuedRollbackToken: String
            do {
                issuedRollbackToken = try await notifyFleetOfSelfDetach(fleet: f, remaining: remaining, wasPrimary: wasPrimary, targetName: targetName)
                if !issuedRollbackToken.isEmpty {
                    do {
                        try DataStore.saveDetachJournalRollbackToken(paths: store.paths, token: issuedRollbackToken)
                    } catch {
                        log("Could not save the issued rollback token in the detach journal: \(error.localizedDescription)")
                    }
                }
            } catch let notifyErr {
                // Roll back local folders AND route through the same check/rejoin logic as interrupted rollback
                // in case leave/handover succeeded on the Primary/successor before its reply was lost.
                let persistedToken = DataStore.pendingDetachJournal(store.paths)?.rollbackToken ?? ""
                try? DataStore.rollbackInterruptedDetach(paths: store.paths)
                _ = store.checkDrive()
                releaseLocalDetachFreeze()
                store.setDetachFrozen(false)
                client.setSyncSuspended(false)
                do {
                    try await rejoinFleetAfterRollback(
                        referenceFleet: f,
                        preferredPeerIDs: verified.map(\.peerID),
                        wasPrimary: wasPrimary,
                        rollbackToken: persistedToken
                    )
                } catch let rejoinErr as DetachError {
                    if fleet.fleet.devices.count > 1 { standAlone() }
                    refreshOwnInventory()
                    onStatus?()
                    progress(.rejoinFailed(macName: targetName, reason: rejoinErr.localizedDescription))
                    throw rejoinErr
                } catch let rejoinErr {
                    if fleet.fleet.devices.count > 1 { standAlone() }
                    refreshOwnInventory()
                    onStatus?()
                    let wrapped = DetachError.rejoinFailed(reason: rejoinErr.localizedDescription)
                    progress(.rejoinFailed(macName: targetName, reason: wrapped.localizedDescription))
                    throw wrapped
                }
                progress(.blocked(macName: targetName, reason: notifyErr.localizedDescription))
                throw notifyErr
            }

            stop()
            try DataStore.commitDetachJournal(paths: store.paths)
            finalized = true
            if !issuedRollbackToken.isEmpty {
                await notifyFleetOfDetachCommit(fleet: f, remaining: remaining, wasPrimary: wasPrimary, rollbackToken: issuedRollbackToken)
            }
            releaseLocalDetachFreeze()
            fleet.edit { mine in
                if var own = mine.devices.first(where: { $0.id == me.id }) {
                    own.holdsVault = false
                    own.notes = 0
                    own.fileCount = 0
                    own.vaultBytes = 0
                    own.deskBytes = 0
                    mine = Fleet(me: own)
                }
            }
            log("\(targetName) detached safely; local copy moved to \(holding.lastPathComponent)")
            onStatus?()
            progress(.completed(macName: targetName, holdingFolder: holding, verifiedPeers: verified.map(\.peerName)))
            return DetachOutcome(
                detachedID: targetID,
                detachedName: targetName,
                holdingFolder: holding,
                verifiedPeers: verified,
                noteCount: recheck.noteCount,
                fileCount: recheck.fileCount,
                totalBytes: recheck.totalBytes
            )
        } else {
            // Final pre-unlink fresh recheck on the frozen target Mac.
            progress(.rechecking(macName: targetName))
            let targetRecheck: VaultInventory
            do {
                targetRecheck = try await fetchPeerInventory(target, fresh: true)
            } catch let e as DetachError {
                progress(.blocked(macName: targetName, reason: e.localizedDescription))
                throw e
            } catch {
                let err = DetachError.peerUnreachable(name: targetName)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
            guard targetRecheck.filesDigest == targetInv.filesDigest,
                  targetRecheck.deskDigest == targetInv.deskDigest,
                  targetRecheck.deskContentDigest == targetInv.deskContentDigest,
                  targetRecheck.fileCount == targetInv.fileCount else {
                let err = DetachError.localDataChangedDuringVerification(name: targetName)
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }

            try checkCancelled()

            // Primary detaching another Mac after verifying its live fresh inventory on all remaining Macs.
            // The Primary creates the rollback record itself, so this remotely detached Mac can rejoin
            // without a pairing code while the record is active. The target recovers the token only
            // through mirror.detach.check over its own pinned TLS identity.
            await unlink(targetID)
            guard !fleet.fleet.devices.contains(where: { $0.id == targetID }) else {
                let err = DetachError.remoteDetachFailed(name: targetName, reason: "Fleet still contains \(targetName) after unlink.")
                progress(.blocked(macName: targetName, reason: err.localizedDescription))
                throw err
            }
            let issued = try Self.generateRollbackToken()
            recordRecentDetach(target, wasPrimary: false, rollbackToken: issued)
            // Release target's detach freeze synchronously before returning so its local files remain immediately usable.
            if let token = remoteFreezeToken {
                remoteRenewTask?.cancel()
                try? await sendRemoteDetachFreeze(to: target, op: "mirror.unfreeze", token: token, leaseSeconds: nil)
                remoteFreezeAttempted = false
            }
            log("\(targetName) detached from fleet after verifying its data on \(verified.count) remaining Mac\(verified.count == 1 ? "" : "s")")
            onStatus?()
            progress(.completed(macName: targetName, holdingFolder: nil, verifiedPeers: verified.map(\.peerName)))
            return DetachOutcome(
                detachedID: targetID,
                detachedName: targetName,
                holdingFolder: nil,
                verifiedPeers: verified,
                noteCount: targetRecheck.noteCount,
                fileCount: targetRecheck.fileCount,
                totalBytes: targetRecheck.totalBytes
            )
        }
        } catch {
            remoteRenewTask?.cancel()
            if !detachingSelf && remoteFreezeAttempted, let token = remoteFreezeToken {
                try? await sendRemoteDetachFreeze(to: target, op: "mirror.unfreeze", token: token, leaseSeconds: nil)
                remoteFreezeAttempted = false
            }
            throw error
        }
    }

    @discardableResult
    private func notifyFleetOfSelfDetach(fleet f: Fleet, remaining: [Device], wasPrimary: Bool, targetName: String) async throws -> String {
        if wasPrimary {
            guard let successor = remaining.first else {
                throw DetachError.lastHolder(name: targetName)
            }
            var nextFleet = f
            nextFleet.epoch += 1
            nextFleet.primaryID = successor.id
            nextFleet.devices.removeAll { $0.id == me.id }
            do {
                let ch = try await connect(id: successor.id, addresses: successor.addresses, port: successor.port, pinned: successor.fingerprint)
                defer { ch.close() }
                let reply = try await ch.ask(LinkMessage("mirror.handover", .object(["fleet": try JSON.from(nextFleet)])), timeout: 15)
                #if DEBUG
                if simulateNotifyReplyLostOnce {
                    simulateNotifyReplyLostOnce = false
                    throw NuzevaError("Simulated lost handover reply")
                }
                #endif
                return reply.args["rollbackToken"]?.string ?? ""
            } catch {
                throw DetachError.handoverFailed(reason: error.localizedDescription)
            }
        } else {
            guard let primary = f.primary, primary.id != me.id else {
                throw DetachError.primaryLeaveFailed(name: "Primary", reason: "No Primary Mac is configured.")
            }
            do {
                let ch = try await connect(id: primary.id, addresses: primary.addresses, port: primary.port, pinned: primary.fingerprint)
                defer { ch.close() }
                let reply = try await ch.ask(LinkMessage("leave", .object(["detach": .bool(true)])), timeout: 10)
                #if DEBUG
                if simulateNotifyReplyLostOnce {
                    simulateNotifyReplyLostOnce = false
                    throw NuzevaError("Simulated lost leave reply")
                }
                #endif
                return reply.args["rollbackToken"]?.string ?? ""
            } catch {
                throw DetachError.primaryLeaveFailed(name: primary.info.name, reason: error.localizedDescription)
            }
        }
    }

    private func notifyFleetOfDetachCommit(fleet f: Fleet, remaining: [Device], wasPrimary: Bool, rollbackToken: String) async {
        let targets: [Device] = wasPrimary ? remaining : [f.primary].compactMap { $0 }.filter { $0.id != me.id }
        for peer in targets {
            if let ch = try? await connect(id: peer.id, addresses: peer.addresses, port: peer.port, pinned: peer.fingerprint) {
                defer { ch.close() }
                _ = try? await ch.ask(LinkMessage("mirror.detach.commit", .object(["rollbackToken": .string(rollbackToken)])), timeout: 10)
            }
        }
    }

    private func sendRemoteDetachFreeze(to peer: Device, op: String, token: String, leaseSeconds: Double?) async throws {
        let ch = try await connect(id: peer.id, addresses: peer.addresses, port: peer.port, pinned: peer.fingerprint)
        defer { ch.close() }
        var args: [String: JSON] = ["token": .string(token)]
        if let leaseSeconds { args["leaseSeconds"] = .number(leaseSeconds) }
        _ = try await ch.ask(LinkMessage(op, .object(args)), timeout: 20)
    }

    /// Checks fleet membership and re-admits this Mac via mirror.rejoin when rolling back a pending detach.
    /// Throws DetachError.rejoinFailed if the Mac was in a multi-Mac fleet and no peer accepted re-admission.
    private func rejoinFleetAfterRollback(
        referenceFleet: Fleet,
        preferredPeerIDs: [String],
        wasPrimary: Bool,
        rollbackToken: String
    ) async throws {
        guard referenceFleet.devices.count > 1 else { return }
        let candidates: [Device]
        if wasPrimary {
            let preferred = preferredPeerIDs.compactMap { id in referenceFleet.devices.first { $0.id == id } }
            let others = referenceFleet.devices.filter { $0.id != me.id && !preferredPeerIDs.contains($0.id) }
            candidates = preferred + others
        } else if let primary = referenceFleet.primary, primary.id != me.id {
            candidates = [primary]
        } else {
            candidates = []
        }
        guard !candidates.isEmpty else { return }

        var lastError = "Could not reach the Primary Mac."
        for peer in candidates {
            do {
                let ch = try await connect(id: peer.id, addresses: peer.addresses, port: peer.port, pinned: peer.fingerprint)
                defer { ch.close() }
                var tokenForRejoin = rollbackToken
                if let check = try? await ch.ask(LinkMessage("mirror.detach.check"), timeout: 10) {
                    if check.args["alreadyDetached"]?.bool == false,
                       let currentFleet = try? check.args["fleet"]?.decode(Fleet.self) {
                        if !wasPrimary || currentFleet.primaryID == me.id {
                            fleet.adopt(currentFleet)
                            if wasPrimary && currentFleet.primaryID == me.id {
                                scanAsPrimary()
                                refreshAdvert()
                            }
                            Task { await self.client.cycle(forceScan: true) }
                            refreshOwnInventory()
                            onStatus?()
                            return
                        }
                    }
                    // Lost reply: the Primary issued a token but this Mac never received it.
                    // Recover it only from the same pinned TLS peer, and only while its record is active.
                    if tokenForRejoin.isEmpty, let recovered = check.args["rollbackToken"]?.string, !recovered.isEmpty {
                        tokenForRejoin = recovered
                    }
                }
                guard !tokenForRejoin.isEmpty else {
                    lastError = "This Mac left the fleet."
                    continue
                }
                let reply = try await ch.ask(
                    LinkMessage("mirror.rejoin", .object(["restorePrimary": .bool(wasPrimary), "rollbackToken": .string(tokenForRejoin)])),
                    timeout: 15
                )
                guard let updated = try reply.args["fleet"]?.decode(Fleet.self),
                      updated.devices.contains(where: { $0.id == me.id }) else {
                    lastError = "Primary did not confirm fleet re-admission."
                    continue
                }
                if wasPrimary && updated.primaryID != me.id {
                    lastError = "Primary role could not be restored automatically."
                    continue
                }
                fleet.adopt(updated)
                if wasPrimary && updated.primaryID == me.id {
                    scanAsPrimary()
                    refreshAdvert()
                }
                Task { await self.client.cycle(forceScan: true) }
                refreshOwnInventory()
                onStatus?()
                return
            } catch {
                lastError = error.localizedDescription
            }
        }
        throw DetachError.rejoinFailed(reason: lastError)
    }

    /// Rolls back an interrupted local detach journal, restores all moved folders, restores pre-detach fleet
    /// state if needed, unfreezes writes, restarts the link, and idempotently re-admits this Mac to the fleet
    /// with the same role and pairing (via Primary or successor Primary if leave/handover already completed).
    /// Throws DetachError.rejoinFailed if folders were restored but re-admission was refused or unreachable.
    public func rollbackInterruptedDetach() async throws {
        guard let journal = DataStore.pendingDetachJournal(store.paths) else {
            throw NuzevaError("No interrupted detach journal was found.")
        }
        let savedFleet = journal.preDetachFleetData.flatMap { try? Coding.decoder.decode(Fleet.self, from: $0) }
        let wasPrimary = journal.wasPrimary
        let rollbackToken = journal.rollbackToken ?? ""
        try DataStore.rollbackInterruptedDetach(paths: store.paths)
        if let savedFleet, fleet.fleet.devices.count <= 1 && savedFleet.devices.count > 1 {
            fleet.adopt(savedFleet)
        }
        _ = store.checkDrive()
        releaseLocalDetachFreeze()
        store.setDetachFrozen(false)
        client.setSyncSuspended(false)
        if !isRunning {
            try await start(browse: !isLoopbackOnly, loopbackOnly: isLoopbackOnly)
        }
        let referenceFleet = savedFleet ?? fleet.fleet
        do {
            try await rejoinFleetAfterRollback(
                referenceFleet: referenceFleet,
                preferredPeerIDs: journal.verifiedPeerIDs,
                wasPrimary: wasPrimary,
                rollbackToken: rollbackToken
            )
        } catch {
            if fleet.fleet.devices.count > 1 {
                standAlone()
            }
            refreshOwnInventory()
            onStatus?()
            throw error
        }
    }

    /// Resumes an interrupted local detach journal, completes any remaining folder moves, idempotently
    /// completes (or recognizes already-completed) fleet handover or leave notification, commits the receipt,
    /// and releases the detach freeze.
    @discardableResult
    public func resumeInterruptedDetach() async throws -> URL {
        guard let journal = DataStore.pendingDetachJournal(store.paths) else {
            throw NuzevaError("No interrupted detach journal was found.")
        }
        let holding = try DataStore.resumeInterruptedDetach(paths: store.paths, commitJournal: false)
        let savedFleet = journal.preDetachFleetData.flatMap { try? Coding.decoder.decode(Fleet.self, from: $0) }
        let f = fleet.fleet.devices.count > 1 ? fleet.fleet : (savedFleet ?? fleet.fleet)
        let wasPrimary = journal.wasPrimary || isPrimary
        var rollbackToken = journal.rollbackToken ?? ""
        let remaining = f.devices.filter { $0.id != me.id && $0.holdsVault }
        if f.devices.count > 1 {
            if !remaining.isEmpty {
                do {
                    let issued = try await notifyFleetOfSelfDetach(fleet: f, remaining: remaining, wasPrimary: wasPrimary, targetName: info.name)
                    if !issued.isEmpty {
                        rollbackToken = issued
                        do {
                            try DataStore.saveDetachJournalRollbackToken(paths: store.paths, token: issued)
                        } catch {
                            log("Could not save the issued rollback token in the detach journal: \(error.localizedDescription)")
                        }
                    }
                } catch {
                    let alreadyDone = await confirmAlreadyDetachedOnFleet(fleet: f, remaining: remaining, wasPrimary: wasPrimary)
                    if !alreadyDone {
                        throw error
                    }
                }
            }
            stop()
            fleet.edit { mine in
                if var own = mine.devices.first(where: { $0.id == me.id }) {
                    own.holdsVault = false
                    own.notes = 0
                    own.fileCount = 0
                    own.vaultBytes = 0
                    own.deskBytes = 0
                    mine = Fleet(me: own)
                }
            }
        }
        try DataStore.commitDetachJournal(paths: store.paths)
        if f.devices.count > 1 && !remaining.isEmpty && !rollbackToken.isEmpty {
            await notifyFleetOfDetachCommit(fleet: f, remaining: remaining, wasPrimary: wasPrimary, rollbackToken: rollbackToken)
        }
        releaseLocalDetachFreeze()
        store.setDetachFrozen(false)
        onStatus?()
        return holding
    }

    private func confirmAlreadyDetachedOnFleet(fleet f: Fleet, remaining: [Device], wasPrimary: Bool) async -> Bool {
        let targets: [Device] = wasPrimary ? remaining : [f.primary].compactMap { $0 }.filter { $0.id != me.id }
        for peer in targets {
            if let ch = try? await connect(id: peer.id, addresses: peer.addresses, port: peer.port, pinned: peer.fingerprint) {
                defer { ch.close() }
                if let reply = try? await ch.ask(LinkMessage("mirror.detach.check"), timeout: 10),
                   reply.args["alreadyDetached"]?.bool == true {
                    return true
                }
            }
        }
        return false
    }
}
