import Foundation
import Network
import NuzevaCore
import NuzevaStore

extension NodeLink {
    static let chunk = 8 * 1024 * 1024

    func serve(_ c: NWConnection) {
        let ch = Channel(c), key = ObjectIdentifier(ch)
        lock.withLock { served[key] = ch }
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

    private func needStore() throws { if case .readOnly(let why) = store.state { throw NuzevaError("The Primary's data is away. \(why)") } }
    private func needWrites(_ d: Device) throws {
        try needStore()
        guard isPrimary else { throw NuzevaError("notprimary") }
        if isFrozen { throw NuzevaError("The Primary is being moved. Changes wait for a moment.") }
    }

    func answer(_ m: LinkMessage, from d: Device, over ch: Channel) async throws -> LinkMessage {
        let a = m.args
        switch m.op {
        case "hello":
            fleet.edit { f in
                guard let i = f.devices.firstIndex(where: { $0.id == d.id }) else { return }
                f.devices[i].lastSeen = Date(); f.devices[i].link = ch.kind
                if let n = a["notes"]?.int { f.devices[i].notes = n }; if let w = a["waiting"]?.int { f.devices[i].waiting = w }
                if let i2 = try? a["info"]?.decode(MacInfo.self) { f.devices[i].info = i2 }
                let hosts = (a["addresses"]?.array ?? []).compactMap(\.string); if !hosts.isEmpty { f.devices[i].addresses = hosts }
                if let p = a["port"]?.int { f.devices[i].port = UInt16(clamping: p) }
                if let h = a["headless"]?.bool { f.devices[i].headless = h }
            }
            let order = lock.withLock { orders.removeValue(forKey: d.id) } ?? ""
            var r: [String: JSON] = ["fleet": try JSON.from(fleet.fleet), "rev": .number(Double(ledger.rev)), "deskRev": .number(Double(store.desk.rev)), "ready": .bool(store.isReady), "order": .string(order)]
            if case .readOnly(let why) = store.state { r["why"] = .string(why) }
            return LinkMessage("ok", .object(r))
        case "fleet":
            guard let f = try a["fleet"]?.decode(Fleet.self) else { throw NuzevaError("Unreadable.") }
            // Only the Mac that claims to be Primary may announce itself.
            if f.primaryID == d.id { yield(to: f) }
            return LinkMessage("ok", .object(["fleet": try JSON.from(fleet.fleet)]))
        case "leave":
            fleet.edit { $0.devices.removeAll { $0.id == d.id } }; log("\(d.info.name) left the fleet"); return LinkMessage("ok")
        case "manifest":
            try needStore(); guard isPrimary else { throw NuzevaError("notprimary") }
            scanAsPrimary()
            return LinkMessage("ok", .object(["rev": .number(Double(ledger.rev))]), body: try Coding.encoder.encode(ledger.since(a["since"]?.int ?? 0)))
        case "digest":
            try needStore()
            return LinkMessage("ok", .object(["files": .string(Vault.digest(try store.vault.scan().mapValues(\.sha))), "desk": .string(store.desk.digest())]))
        case "file.get":
            try needStore()
            guard let p = a["path"]?.string, VaultRules.safe(p) else { throw NuzevaError("That path is not allowed.") }
            let f = try FileHandle(forReadingFrom: store.vault.url(p)); defer { try? f.close() }
            let size = try f.seekToEnd(), at = UInt64(max(0, a["offset"]?.int ?? 0))
            try f.seek(toOffset: min(at, size))
            return LinkMessage("ok", .object(["size": .number(Double(size))]), body: try f.read(upToCount: Self.chunk) ?? Data())
        case "file.put":
            try needWrites(d)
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
            if let now = store.vault.exists(p) ? store.vault.shaOnDisk(p) : nil, now != sha, now != base, store.vault.history.entries(p).contains(where: { $0.sha == sha }) { return LinkMessage("stale", .object(["sha": .string(now)])) }
            switch try store.vault.save(data, to: p, expected: base, from: d.info.name) {
            case .saved: ledger.note(p, sha, size: Int64(data.count)); onVaultChanged?(); return LinkMessage("ok", .object(["sha": .string(sha)]))
            case .keptBoth(let copy):
                ledger.note(copy, sha, size: Int64(data.count)); log("Two copies kept: \(((p as NSString).lastPathComponent as NSString).deletingPathExtension)"); onVaultChanged?()
                return LinkMessage("both", .object(["copy": .string(copy), "sha": .string(store.vault.shaOnDisk(p) ?? "")]))
            }
        case "file.delete":
            try needWrites(d)
            guard let p = a["path"]?.string, let base = a["base"]?.string, VaultRules.safe(p) else { throw NuzevaError("That path is not allowed.") }
            guard store.vault.existsExactly(p) else { ledger.note(p, nil, size: 0); return LinkMessage("ok") }
            guard store.vault.shaOnDisk(p) == base else { return LinkMessage("changed") }
            try store.vault.moveToTrash(p); ledger.note(p, nil, size: 0); onVaultChanged?(); return LinkMessage("ok")
        case "file.rename":
            try needWrites(d)
            guard let p = a["path"]?.string, let to = a["to"]?.string, let base = a["base"]?.string, VaultRules.safe(p), VaultRules.safe(to), store.vault.existsExactly(p), store.vault.shaOnDisk(p) == base else { return LinkMessage("changed") }
            try store.vault.rename(p, to: to); scanAsPrimary(); return LinkMessage("ok")
        case "desk.push":
            try needWrites(d)
            try store.desk.merge(try Coding.decoder.decode([DeskRecord].self, from: m.body)); return LinkMessage("ok")
        case "desk.pull":
            let since = a["since"]?.int ?? 0, rev = store.desk.rev
            return LinkMessage("ok", .object(["rev": .number(Double(rev))]), body: try Coding.encoder.encode(store.desk.since(since)))
        case "freeze": try needStore(); scanAsPrimary(); lock.withLock { frozenUntil = Date().addingTimeInterval(120); frozenFor = d.id }; onStatus?(); return LinkMessage("ok")
        case "unfreeze": lock.withLock { frozenUntil = .distantPast }; onStatus?(); return LinkMessage("ok")
        case "handover":
            guard let f = try a["fleet"]?.decode(Fleet.self), f.primaryID == d.id, lock.withLock({ frozenFor == d.id && frozenUntil > Date() }) else { throw NuzevaError("The move took too long. Try again.") }
            // Both copies were just proven equal, so this Mac's files are the agreed starting point.
            let files = try store.vault.scan().mapValues(\.sha)
            client.reset(keepBase: false); client.seedBase(files)
            fleet.adopt(f); refreshAdvert(); lock.withLock { frozenUntil = .distantPast }
            log("\(d.info.name) is Primary now. This Mac continues as a client."); onStatus?(); return LinkMessage("ok")
        default:
            if let r = try await onRequest?(m) { return r }
            throw NuzevaError("That Mac runs an older Nuzeva and does not know this request.")
        }
    }
}
