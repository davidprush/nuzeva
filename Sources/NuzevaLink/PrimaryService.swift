import Foundation
import Network
import NuzevaCore
import NuzevaStore

extension NodeLink {
    static let chunk = 8 * 1024 * 1024

    func serve(_ c: NWConnection) {
        let ch = Channel(c), key = ObjectIdentifier(ch)
        guard admit(ch) else { ch.close(); return }
        Task.detached { [weak self] in
            defer { _ = self?.lock.withLock { self?.served.removeValue(forKey: key) } }
            do {
                try await ch.open(timeout: 8)
                var pair: PairProof.Session?
                defer { if let pair { self?.pairing.finish(success: pair.passed && pair.round == -1) }; ch.close() }
                while let self {
                    let known = self.fleet.device(fingerprint: ch.peerFingerprint)
                    let (h, body) = try await ch.receive(timeout: known == nil ? 20 : 90)
                    let m = LinkMessage(h.op, h.args, body: body)
                    do {
                        var reply: LinkMessage
                        if h.op.hasPrefix("pair.") {
                            guard self.isPrimary else { throw NuzevaError("\(self.info.name) is a client. Use the code from the Primary, \(self.fleet.fleet.primary?.info.name ?? "").") }
                            switch h.op {
                            case "pair.begin":
                                guard pair == nil else { throw NuzevaError("Pairing already started.") }
                                pair = PairProof.Session(code: try self.pairing.begin().digits, client: ch.peerFingerprint, server: self.me.fingerprint)
                                reply = LinkMessage("ok")
                            case "pair.commit": guard let pair else { throw NuzevaError("Start pairing first.") }; reply = LinkMessage("ok", try pair.commit(h.args))
                            case "pair.reveal": guard let pair else { throw NuzevaError("Start pairing first.") }; reply = LinkMessage("ok", try pair.reveal(h.args))
                            case "pair.finish":
                                guard let p = pair, p.passed else { throw NuzevaError("Pairing is not finished.") }
                                var d = try h.args.decode(Device.self); d.fingerprint = ch.peerFingerprint; d.joined = Date(); d.lastSeen = Date(); d.link = ch.kind
                                guard d.id != self.me.id else { throw NuzevaError("That is this Mac.") }
                                self.fleet.edit { f in f.devices.removeAll { $0.id == d.id || $0.fingerprint == d.fingerprint }; f.devices.append(d) }
                                p.round = -1
                                self.log("\(d.info.name) linked over \(ch.kind.rawValue)"); self.onStatus?()
                                reply = LinkMessage("ok", .object(["fleet": try JSON.from(self.fleet.fleet)]))
                            default: throw NuzevaError("Unknown request.")
                            }
                        } else if h.op == "mirror.rejoin" || h.op == "mirror.detach.check" || h.op == "mirror.detach.commit" {
                            if let known {
                                reply = try await self.answer(m, from: known, over: ch)
                            } else if let rec = self.recentDetachedDevice(fingerprint: ch.peerFingerprint) {
                                reply = try await self.answer(m, from: rec.device, over: ch)
                            } else {
                                throw NuzevaError("This Mac is not linked. Pair it with the six-digit code first.")
                            }
                        } else {
                            guard let known else { throw NuzevaError("This Mac is not linked. Pair it with the six-digit code first.") }
                            reply = try await self.answer(m, from: known, over: ch)
                        }
                        try await ch.send(WireHead(op: reply.op, args: reply.args, ok: true, error: nil, size: reply.body.count), reply.body)
                        if h.op == "pair.finish" { pair = nil; self.pairing.finish(success: true) }
                    } catch let e {
                        try await ch.send(WireHead(op: "error", args: .null, ok: false, error: e.localizedDescription, size: 0), Data())
                        if h.op.hasPrefix("pair.") { return }
                    }
                }
            } catch { ch.close() }
        }
    }

    private func needStore(_ at: StoreView) throws { if case .readOnly(let why) = at.state { throw NuzevaError("The Primary's data is away. \(why)") } }
    private func needWrites(_ d: Device, _ at: StoreView) throws {
        try needStore(at)
        guard isPrimary else { throw NuzevaError("notprimary") }
        if isFrozen { throw NuzevaError("The Primary is being moved. Changes wait for a moment.") }
    }

    func answer(_ m: LinkMessage, from d: Device, over ch: Channel) async throws -> LinkMessage {
        // One vault for the whole request, even when the drive comes or goes meanwhile.
        let a = m.args, at = store.view, vault = at.vault
        switch m.op {
        case "hello":
            fleet.edit { f in
                guard let i = f.devices.firstIndex(where: { $0.id == d.id }) else { return }
                f.devices[i].lastSeen = Date(); f.devices[i].link = ch.kind
                if let n = a["notes"]?.int { f.devices[i].notes = n }; if let w = a["waiting"]?.int { f.devices[i].waiting = w }
                if let fc = a["fileCount"]?.int { f.devices[i].fileCount = fc }
                if let vb = a["vaultBytes"]?.int { f.devices[i].vaultBytes = Int64(vb) }
                if let db = a["deskBytes"]?.int { f.devices[i].deskBytes = Int64(db) }
                if let vd = a["vaultDigest"]?.string { f.devices[i].vaultDigest = vd }
                if let dd = a["deskDigest"]?.string { f.devices[i].deskDigest = dd }
                if let hv = a["holdsVault"]?.bool { f.devices[i].holdsVault = hv }
                if let i2 = try? a["info"]?.decode(MacInfo.self) { f.devices[i].info = i2 }
                let hosts = (a["addresses"]?.array ?? []).compactMap(\.string); if !hosts.isEmpty { f.devices[i].addresses = hosts }
                if let p = a["port"]?.int { f.devices[i].port = UInt16(clamping: p) }
                if let h = a["headless"]?.bool { f.devices[i].headless = h }
            }
            refreshOwnInventory()
            let order = lock.withLock { orders.removeValue(forKey: d.id) } ?? ""
            let detachTarget = a["detachTargetID"]?.string ?? ""
            var r: [String: JSON] = ["fleet": try JSON.from(fleet.fleet), "rev": .number(Double(ledger.rev)), "deskRev": .number(Double(store.desk.rev)), "ready": .bool(at.isReady), "order": .string(order), "detachInFlight": .bool(isRemoteDetachInFlight(detachTarget))]
            if case .readOnly(let why) = at.state { r["why"] = .string(why) }
            return LinkMessage("ok", .object(r))
        case "fleet":
            guard let f = try a["fleet"]?.decode(Fleet.self) else { throw NuzevaError("Unreadable.") }
            // Only the Mac that claims to be Primary may announce itself.
            if f.primaryID == d.id { yield(to: f) }
            return LinkMessage("ok", .object(["fleet": try JSON.from(fleet.fleet)]))
        case "leave":
            if a["rollbackToken"] != nil {
                throw NuzevaError("Client-supplied rollback tokens are not accepted.")
            }
            // A client that leaves on its own, including leave with detach=true, must not receive
            // a rejoin token. Only a detach started by another Mac, or a Primary handover confirmed
            // on the Primary, creates a rollback record.
            clearRecentDetach(fingerprint: d.fingerprint)
            fleet.edit { $0.devices.removeAll { $0.id == d.id } }; log("\(d.info.name) left the fleet")
            return LinkMessage("ok")
        case "manifest":
            try needStore(at); guard isPrimary else { throw NuzevaError("notprimary") }
            scanAsPrimary()
            return LinkMessage("ok", .object(["rev": .number(Double(ledger.rev))]), body: try Coding.encoder.encode(ledger.since(a["since"]?.int ?? 0)))
        case "digest":
            try needStore(at)
            return LinkMessage("ok", .object(["files": .string(Vault.digest(try vault.scan().mapValues(\.sha))), "desk": .string(store.desk.digest())]))
        case "mirror.verify":
            try needStore(at)
            let fresh = a["fresh"]?.bool ?? true
            let inv = try store.inventory(includeFiles: true, freshHashes: fresh)
            return LinkMessage("ok", .object([
                "noteCount": .number(Double(inv.noteCount)),
                "fileCount": .number(Double(inv.fileCount)),
                "vaultBytes": .number(Double(inv.vaultBytes)),
                "deskBytes": .number(Double(inv.deskBytes)),
                "filesDigest": .string(inv.filesDigest),
                "deskDigest": .string(inv.deskDigest),
                "deskContentDigest": .string(inv.deskContentDigest)
            ]), body: try Coding.encoder.encode(inv))
        case "mirror.handover":
            guard d.id == fleet.fleet.primaryID else {
                throw NuzevaError("Only the current Primary may hand over the Primary role.")
            }
            if a["rollbackToken"] != nil {
                throw NuzevaError("Client-supplied rollback tokens are not accepted.")
            }
            guard let f = try a["fleet"]?.decode(Fleet.self), f.primaryID == me.id, f.epoch > fleet.fleet.epoch else {
                throw NuzevaError("Invalid Primary handover during detach.")
            }
            let issued = try Self.generateRollbackToken()
            recordRecentDetach(d, wasPrimary: true, rollbackToken: issued)
            client.reset(keepBase: true)
            fleet.adopt(f)
            scanAsPrimary()
            refreshAdvert()
            log("\(info.name) took over as Primary after \(d.info.name) detached")
            onStatus?()
            return LinkMessage("ok", .object(["fleet": try JSON.from(fleet.fleet), "rollbackToken": .string(issued)]))
        case "mirror.rejoin":
            guard isPrimary else { throw NuzevaError("Only the current Primary may re-admit a rolled-back Mac.") }
            let restorePrimary = a["restorePrimary"]?.bool ?? false
            let token = a["rollbackToken"]?.string ?? ""
            let rec = recentDetachedDevice(fingerprint: d.fingerprint)
            let alreadyMember = fleet.device(fingerprint: d.fingerprint) != nil
            if let rec {
                guard !token.isEmpty, Self.constantTimeEqual(rec.rollbackToken, token) else {
                    throw NuzevaError("Rollback token does not match an active detach. Pair this Mac with the six-digit code instead.")
                }
                if restorePrimary && !rec.wasPrimary {
                    throw NuzevaError("This Mac was not Primary before detach and cannot reclaim Primary.")
                }
                var updated = fleet.fleet
                var restored = rec.device
                restored.lastSeen = Date()
                restored.link = ch.kind
                if !updated.devices.contains(where: { $0.id == restored.id || $0.fingerprint == restored.fingerprint }) {
                    updated.devices.append(restored)
                    updated.epoch += 1
                }
                if restorePrimary && rec.wasPrimary {
                    updated.primaryID = restored.id
                    updated.epoch += 1
                    client.reset(keepBase: true)
                    fleet.adopt(updated)
                    refreshAdvert()
                    clearRecentDetach(fingerprint: restored.fingerprint)
                    log("\(restored.info.name) rolled back detach and resumed as Primary")
                    onStatus?()
                    return LinkMessage("ok", .object(["fleet": try JSON.from(fleet.fleet)]))
                }
                fleet.adopt(updated)
                clearRecentDetach(fingerprint: restored.fingerprint)
                log("\(restored.info.name) re-admitted to fleet after detach rollback")
                onStatus?()
                return LinkMessage("ok", .object(["fleet": try JSON.from(fleet.fleet)]))
            }
            if alreadyMember {
                if restorePrimary {
                    throw NuzevaError("Primary restoration is only allowed while rolling back an active detach.")
                }
                return LinkMessage("ok", .object(["fleet": try JSON.from(fleet.fleet)]))
            }
            throw NuzevaError("This Mac is not eligible for rollback re-admission. Pair it with the six-digit code instead.")
        case "mirror.detach.commit":
            let token = a["rollbackToken"]?.string ?? ""
            guard !token.isEmpty else {
                throw NuzevaError("Missing rollback token for detach commit.")
            }
            if let rec = recentDetachedDevice(fingerprint: d.fingerprint) {
                guard Self.constantTimeEqual(rec.rollbackToken, token) else {
                    throw NuzevaError("Rollback token mismatch.")
                }
                clearRecentDetach(fingerprint: d.fingerprint)
            }
            return LinkMessage("ok")
        case "mirror.detach.check":
            let alreadyDetached = fleet.device(fingerprint: d.fingerprint) == nil
            var checkArgs: [String: JSON] = ["alreadyDetached": .bool(alreadyDetached), "fleet": try JSON.from(fleet.fleet)]
            // Lost-reply recovery: return the server-issued token only to the same pinned TLS identity,
            // and only while that detach record is still active (not committed, rejoined, or expired).
            if alreadyDetached, let rec = recentDetachedDevice(fingerprint: d.fingerprint) {
                checkArgs["rollbackToken"] = .string(rec.rollbackToken)
            }
            return LinkMessage("ok", .object(checkArgs))
        case "mirror.detach":
            guard isPrimary else { throw NuzevaError("Remote detach must be coordinated by the Primary.") }
            // A linked client must not ask the Primary to detach any Mac, including itself.
            // Only a detach started on the Primary creates a rollback record.
            guard d.id == me.id else {
                throw NuzevaError("Detach other Macs from the Primary.")
            }
            guard let targetID = a["targetID"]?.string, !targetID.isEmpty else {
                throw NuzevaError("Missing target Mac ID for detach.")
            }
            if targetID == me.id {
                throw DetachError.primaryMustDetachLocally(name: info.name)
            }
            beginRemoteDetach(targetID)
            defer { endRemoteDetach(targetID) }
            let outcome = try await detachMac(targetID)
            return LinkMessage("ok", .object(["fleet": try JSON.from(fleet.fleet)]), body: try Coding.encoder.encode(outcome))
        case "mirror.freeze":
            guard d.id == fleet.fleet.primaryID else {
                throw NuzevaError("Only the current Primary may freeze this Mac for detach.")
            }
            guard let token = a["token"]?.string, !token.isEmpty else {
                throw NuzevaError("Missing detach freeze token.")
            }
            let lease = a["leaseSeconds"]?.double ?? 90
            acquireRemoteDetachFreeze(owner: d.id, token: token, leaseSeconds: lease)
            await client.suspendAndDrain()
            return LinkMessage("ok")
        case "mirror.freeze.renew":
            guard d.id == fleet.fleet.primaryID else {
                throw NuzevaError("Only the current Primary may renew a detach freeze.")
            }
            guard let token = a["token"]?.string, !token.isEmpty else {
                throw NuzevaError("Missing detach freeze token.")
            }
            let lease = a["leaseSeconds"]?.double ?? 90
            try renewRemoteDetachFreeze(owner: d.id, token: token, leaseSeconds: lease)
            return LinkMessage("ok")
        case "mirror.unfreeze":
            guard d.id == fleet.fleet.primaryID else {
                throw NuzevaError("Only the current Primary may release a remote detach freeze.")
            }
            releaseRemoteDetachFreeze(owner: d.id, token: a["token"]?.string)
            return LinkMessage("ok")
        case "file.get":
            try needStore(at)
            guard let p = a["path"]?.string, VaultRules.safe(p) else { throw NuzevaError("That path is not allowed.") }
            let f = try FileHandle(forReadingFrom: vault.url(p)); defer { try? f.close() }
            let size = try f.seekToEnd(), from = UInt64(max(0, a["offset"]?.int ?? 0))
            try f.seek(toOffset: min(from, size))
            return LinkMessage("ok", .object(["size": .number(Double(size))]), body: try f.read(upToCount: Self.chunk) ?? Data())
        case "file.put":
            try needWrites(d, at)
            guard let p = a["path"]?.string, let sha = a["sha"]?.string, VaultRules.safe(p) else { throw NuzevaError("That path is not allowed.") }
            let base = a["base"]?.string
            var data = m.body
            if let total = a["size"]?.int, total > Self.chunk {
                let key = d.id + sha, offset = Int64(a["offset"]?.int ?? 0)
                let part: URL = try lock.withLock {
                    if offset == 0 { let u = FileManager.default.temporaryDirectory.appendingPathComponent("nuzeva-up-\(UUID().uuidString)"); FileManager.default.createFile(atPath: u.path, contents: nil); uploads[key] = (u, 0) }
                    guard var up = uploads[key], up.size == offset else { throw NuzevaError("The upload got out of step and will start again.") }
                    let h = try FileHandle(forWritingTo: up.url); try h.seekToEnd(); try h.write(contentsOf: m.body); try h.close()
                    up.size += Int64(m.body.count); uploads[key] = up; return up.url
                }
                if offset + Int64(m.body.count) < Int64(total) { return LinkMessage("more") }
                lock.withLock { uploads[key] = nil }
                data = try Data(contentsOf: part, options: .mappedIfSafe); try? FileManager.default.removeItem(at: part)
            }
            guard Hash.sha256(data) == sha else { throw NuzevaError("\(p) arrived damaged and was not saved.") }
            // An old copy that the Primary has already moved past is not a new edit.
            if let now = vault.exists(p) ? vault.shaOnDisk(p) : nil, now != sha, now != base, vault.history.entries(p).contains(where: { $0.sha == sha }) { return LinkMessage("stale", .object(["sha": .string(now)])) }
            let saved = try vault.save(data, to: p, expected: base, from: d.info.name)
            // Counted only if this is still the vault. Otherwise the client sends it again to the new place.
            guard store.vault === vault else { throw NuzevaError("The Primary's data folder changed. Trying again.") }
            switch saved {
            case .saved: ledger.note(p, sha, size: Int64(data.count)); onVaultChanged?(); return LinkMessage("ok", .object(["sha": .string(sha)]))
            case .keptBoth(let copy):
                ledger.note(copy, sha, size: Int64(data.count)); log("Two copies kept: \(((p as NSString).lastPathComponent as NSString).deletingPathExtension)"); onVaultChanged?()
                return LinkMessage("both", .object(["copy": .string(copy), "sha": .string(vault.shaOnDisk(p) ?? "")]))
            }
        case "file.delete":
            try needWrites(d, at)
            guard let p = a["path"]?.string, let base = a["base"]?.string, VaultRules.safe(p) else { throw NuzevaError("That path is not allowed.") }
            guard vault.existsExactly(p) else { ledger.note(p, nil, size: 0); return LinkMessage("ok") }
            guard vault.shaOnDisk(p) == base else { return LinkMessage("changed") }
            try vault.moveToTrash(p); ledger.note(p, nil, size: 0); onVaultChanged?(); return LinkMessage("ok")
        case "file.rename":
            try needWrites(d, at)
            guard let p = a["path"]?.string, let to = a["to"]?.string, let base = a["base"]?.string, VaultRules.safe(p), VaultRules.safe(to), vault.existsExactly(p), vault.shaOnDisk(p) == base else { return LinkMessage("changed") }
            try vault.rename(p, to: to); scanAsPrimary(); return LinkMessage("ok")
        case "desk.push":
            try needWrites(d, at)
            try store.desk.merge(try Coding.decoder.decode([DeskRecord].self, from: m.body)); return LinkMessage("ok")
        case "desk.pull":
            let now = try store.desk.changes(since: a["since"]?.int ?? 0)
            return LinkMessage("ok", .object(["rev": .number(Double(now.rev))]), body: try Coding.encoder.encode(now.records))
        case "freeze": try needStore(at); scanAsPrimary(); lock.withLock { frozenUntil = Date().addingTimeInterval(120); frozenFor = d.id }; onStatus?(); return LinkMessage("ok")
        case "unfreeze": lock.withLock { frozenUntil = .distantPast }; onStatus?(); return LinkMessage("ok")
        case "handover":
            guard let f = try a["fleet"]?.decode(Fleet.self), f.primaryID == d.id, lock.withLock({ frozenFor == d.id && frozenUntil > Date() }) else { throw NuzevaError("The move took too long. Try again.") }
            // Both copies were just proven equal, so this Mac's files are the agreed starting point.
            let files = try vault.scan().mapValues(\.sha)
            client.reset(keepBase: false); client.seedBase(files)
            fleet.adopt(f); refreshAdvert(); lock.withLock { frozenUntil = .distantPast }
            log("\(d.info.name) is Primary now. This Mac continues as a client."); onStatus?(); return LinkMessage("ok")
        default:
            if let r = try await onRequest?(m) { return r }
            throw NuzevaError("That Mac runs an older Nuzeva and does not know this request.")
        }
    }
}
