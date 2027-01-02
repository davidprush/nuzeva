import Foundation
import NuzevaCore
import NuzevaStore

/// Keeps this Mac's copy equal to the Primary's. Works from three versions of each file: ours, theirs, and the one both last agreed on.
public final class SyncClient: @unchecked Sendable {
    struct State: Codable { var base: [String: String] = [:], remote: [String: String] = [:], rev = 0, deskPulled = 0, deskPushed = 0, primary = "" }
    private unowned let node: NodeLink
    /// gate lets one sync run at a time, cycles one whole round, saving keeps the newest state the last one written.
    private let file: URL, lock = NSRecursiveLock(), gate = AsyncGate(), cycles = AsyncGate(), saving = NSLock()
    private var state: State, channel: Channel?
    /// The connection attempt every caller waits for. turn goes up on each disconnect, so an attempt begun before one is not used after it.
    private var linking: Task<Channel, Error>?, turn = 0
    /// era goes up on each reset, so a round begun before one cannot write its old answers back.
    private var era = 0, forced = 0
    /// How many connection attempts were made, for tests.
    private(set) var attempts = 0
    private var current = SyncStatus(), lastError = "", massWarned = false, wasConnected = false, suspended = false

    init(_ n: NodeLink) { node = n; file = n.paths.file("sync.json"); state = SafeFile.load(State.self, from: file) ?? State() }
    var status: SyncStatus { lock.withLock { current } }
    private func set(_ f: (inout SyncStatus) -> Void) { let ch = lock.withLock { () -> Bool in let b = current; f(&current); return b != current }; if ch { node.onStatus?() } }
    private func persist() { saving.withLock { try? SafeFile.save(lock.withLock { state }, to: file) } }
    /// Changes the saved state, unless it was reset since the caller read it.
    private func keep(_ e: Int, _ f: (inout State) -> Void) throws {
        guard lock.withLock({ if era != e { return false }; f(&state); return true }) else { throw NuzevaError("The Primary changed. Connecting to it.") }
    }
    func reset(keepBase: Bool) { disconnect(); lock.withLock { let b = keepBase ? state.base : [:]; state = State(); state.base = b; era += 1 }; persist() }
    func seedBase(_ files: [String: String]) { lock.withLock { state.base = files; era += 1 }; persist() }
    func disconnect() { lock.withLock { let c = channel; channel = nil; linking = nil; turn += 1; return c }?.close(); set { $0.connected = false } }
    func setSyncSuspended(_ on: Bool) {
        lock.withLock { suspended = on }
        if on { disconnect() }
    }
    var isSyncSuspended: Bool { lock.withLock { suspended } }
    /// Suspends sync, closes any active channel, and waits for any in-flight sync cycle or transfer to finish.
    func suspendAndDrain() async {
        setSyncSuspended(true)
        await cycles.enter()
        await gate.enter()
        gate.leave()
        cycles.leave()
    }
    /// Drops this connection only. Another caller may already have made a newer one, which stays.
    private func drop(_ c: Channel) {
        c.close()
        if lock.withLock({ if channel === c { channel = nil }; return channel == nil }) { set { $0.connected = false } }
    }

    /// The open connection, or the one attempt to make it that everybody shares.
    func link() async throws -> Channel {
        let (open, job) = lock.withLock { () -> (Channel?, Task<Channel, Error>?) in
            if let channel { return (channel, nil) }
            if let linking { return (nil, linking) }
            let node = self.node, mine = turn
            let t = Task { try await self.dial(node, mine) }
            linking = t; attempts += 1; return (nil, t)
        }
        if let open { return open }
        return try await job!.value
    }
    private func dial(_ node: NodeLink, _ mine: Int) async throws -> Channel {
        do {
            guard let p = node.fleet.fleet.primary, p.id != node.me.id else { throw NuzevaError("No Primary is set.") }
            let c = try await node.connect(id: p.id, addresses: p.addresses, port: p.port, pinned: p.fingerprint)
            guard lock.withLock({ if turn != mine { return false }; channel = c; linking = nil; return true }) else { c.close(); throw NuzevaError("The connection closed.") }
            return c
        } catch { lock.withLock { if turn == mine { linking = nil } }; throw error }
    }
    public func ask(_ m: LinkMessage, timeout: Double = 60) async throws -> LinkMessage {
        let c = try await link()
        do { return try await c.ask(m, timeout: timeout) }
        catch let e as NuzevaError where Self.fatal(e) { drop(c); throw e }
    }
    private static func fatal(_ e: NuzevaError) -> Bool { ["closed the connection", "stopped answering", "Sending failed", "unreadable", "connection closed", "reset by peer", "Socket", "Network", "canceled", "cancelled"].contains { e.message.localizedCaseInsensitiveContains($0) } }

    /// Says whether this is news.
    private func flip(_ on: Bool) -> Bool { lock.withLock { let news = wasConnected != on; wasConnected = on; return news } }
    /// One round at a time. A caller that waited behind a full round which began after it asked is already served by it.
    func cycle(forceScan: Bool) async {
        if lock.withLock({ suspended }) { return }
        let asked = lock.withLock { forced }
        await cycles.enter(); defer { cycles.leave() }
        if lock.withLock({ suspended }) { return }
        guard lock.withLock({ if forced > asked { return false }; if forceScan { forced += 1 }; return true }) else { return }
        await round(forceScan)
    }
    private func round(_ forceScan: Bool) async {
        do {
            let h = try await hello()
            if flip(true) { node.log("Connected to \(node.fleet.fleet.primary?.info.name ?? "the Primary") over \(status.link?.rawValue ?? "the network")") }
            let desk = node.store.desk.rev, stale = lock.withLock { h.rev != state.rev || h.deskRev != state.deskPulled || state.deskPushed != desk }
            if h.ready, stale || forceScan { try await sync(full: false); _ = try? await hello() }
            set { $0.error = h.ready ? nil : (h.why.isEmpty ? "The Primary's data drive is away." : h.why) }
            if h.order == "becomePrimary" { do { try await node.becomePrimary() } catch { node.log("The Primary was not moved: \(error.localizedDescription)") } }
        } catch {
            disconnect()
            if flip(false) { node.log("The Primary went away. Notes keep working and changes wait.") }
            let n = countWaiting(); set { $0.error = error.localizedDescription; $0.waiting = n }
            await lookForPrimary()
        }
    }

    private func hello() async throws -> (rev: Int, deskRev: Int, ready: Bool, why: String, order: String) {
        let waiting = status.waiting
        let inv = try? node.store.inventory(includeFiles: false)
        let noteCount = inv?.noteCount ?? lock.withLock { state.base.keys.filter(VaultRules.isNote).count }
        let addrs = node.isLoopbackOnly ? ["127.0.0.1"] : Interfaces.reachableNames()
        var args: [String: JSON] = [
            "notes": .number(Double(noteCount)),
            "waiting": .number(Double(waiting)),
            "info": try JSON.from(node.info),
            "addresses": .array(addrs.map { .string($0) }),
            "port": .number(Double(node.port)),
            "headless": .bool(node.headless),
            "holdsVault": .bool(true)
        ]
        if let inv {
            args["fileCount"] = .number(Double(inv.fileCount))
            args["vaultBytes"] = .number(Double(inv.vaultBytes))
            args["deskBytes"] = .number(Double(inv.deskBytes))
            args["vaultDigest"] = .string(inv.filesDigest)
            args["deskDigest"] = .string(inv.deskDigest)
        }
        let r = try await ask(LinkMessage("hello", .object(args)), timeout: 10).args
        guard let f = try r["fleet"]?.decode(Fleet.self) else { throw NuzevaError("The Primary sent an unreadable list of Macs.") }
        guard f.devices.contains(where: { $0.id == node.me.id }) else { node.log("The Primary unlinked this Mac. It keeps its own copy."); node.standAlone(); throw NuzevaError("This Mac was unlinked.") }
        if f.primaryID != node.fleet.fleet.primaryID, f.epoch >= node.fleet.fleet.epoch {
            let forced = f.forcedEpoch > node.fleet.fleet.forcedEpoch
            reset(keepBase: !forced); node.fleet.adopt(f); node.refreshAdvert(); node.log("\(f.primary?.info.name ?? "Another Mac") is Primary now"); throw NuzevaError("The Primary changed. Connecting to it.")
        }
        node.fleet.adopt(f)
        let kind = lock.withLock { channel?.kind }
        set { $0.connected = true; $0.link = kind }
        return (r["rev"]?.int ?? 0, r["deskRev"]?.int ?? 0, r["ready"]?.bool ?? false, r["why"]?.string ?? "", r["order"]?.string ?? "")
    }

    /// When the Primary is silent, a linked Mac nearby may have taken over.
    private func lookForPrimary() async {
        let f = node.fleet.fleet
        for n in node.nearby where n.role == "primary" && n.epoch > f.epoch {
            guard let d = f.devices.first(where: { $0.id == n.id }), let ch = try? await node.connect(id: d.id, addresses: d.addresses, port: d.port, pinned: d.fingerprint) else { continue }
            if let r = try? await ch.ask(LinkMessage("fleet", .object(["fleet": (try? JSON.from(f)) ?? .null])), timeout: 5), let other = try? r.args["fleet"]?.decode(Fleet.self) { node.yield(to: other) }
            ch.close()
        }
    }

    private func countWaiting() -> Int {
        guard let l = try? node.store.vault.scan() else { return status.waiting }
        let b = lock.withLock { state.base }
        return Set(l.keys).union(b.keys).filter { l[$0]?.sha != b[$0] && !(l[$0] == nil && !VaultRules.isNote($0)) }.count
    }

    /// One full round: desk data, then files. \`full\` also brings every attachment, for a Primary move.
    func sync(full: Bool) async throws {
        await gate.enter(); defer { gate.leave() }
        let at = node.store.view, vault = at.vault; try at.requireWritable()
        set { $0.syncing = true }; defer { set { $0.syncing = false } }
        try await syncDesk()
        let (since, mine) = lock.withLock { (state.rev, era) }
        let m = try await ask(LinkMessage("manifest", .object(["since": .number(Double(since))])), timeout: 300)
        let changes = try Coding.decoder.decode([String: Ledger.Entry].self, from: m.body)
        var st = lock.withLock { state }; try keep(mine) { _ in }
        for (p, e) in changes where VaultRules.safe(p) { st.remote[p] = e.sha }
        var local = try vault.scan().mapValues(\.sha)
        let bring = full || at.config.keepAttachments
        let lost = st.base.filter { VaultRules.isNote($0.key) && local[$0.key] == nil }
        let baseNotes = st.base.keys.filter(VaultRules.isNote).count
        let holdDeletes = Ledger.suspicious(gone: lost.count, of: baseNotes)
        if lock.withLock({ let news = holdDeletes && !massWarned; massWarned = holdDeletes; return news }) { node.log("\(lost.count) notes vanished on this Mac at once. They were not deleted elsewhere and are being brought back.") }

        // A change of upper and lower case is a rename, not a delete and an add.
        for old in lost.keys {
            if let new = local.keys.first(where: { $0 != old && $0.lowercased() == old.lowercased() && st.base[$0] == nil }), st.remote[old] == st.base[old] {
                if try await ask(LinkMessage("file.rename", .object(["path": .string(old), "to": .string(new), "base": .string(st.base[old]!)]))).op == "ok" { st.base[new] = st.base[old]; st.remote[new] = st.base[old]; st.base[old] = nil; st.remote[old] = nil }
            }
        }

        var changedHere = false, pulls: [String] = []
        for p in Set(local.keys).union(st.base.keys).union(st.remote.keys).sorted() {
            let l = local[p], r = st.remote[p]; var b = st.base[p]
            if l == r { st.base[p] = l; continue }
            if l == nil, holdDeletes || (!VaultRules.isNote(p) && !bring) { if r != nil, VaultRules.isNote(p) || bring { pulls.append(p) } else { st.base[p] = nil }; continue }
            if l == b {
                if r != nil { pulls.append(p) } else { if vault.shaOnDisk(p) == l, try vault.moveToTrash(p) != nil { changedHere = true }; st.base[p] = nil }
                continue
            }
            if l == nil {
                if r == b { if try await ask(LinkMessage("file.delete", .object(["path": .string(p), "base": .string(b!)]))).op == "ok" { st.base[p] = nil; st.remote[p] = nil } else { pulls.append(p) } }
                else { pulls.append(p) }
                continue
            }
            if r == nil { b = nil }
            let (op, sha) = try await upload(p, from: vault, base: b)
            switch op {
            case "ok": st.base[p] = sha; st.remote[p] = sha
            case "both", "stale":
                if op == "both" { node.log("Two copies kept: \(((p as NSString).lastPathComponent as NSString).deletingPathExtension)") }
                st.remote[p] = sha; local[p] = l; pulls.append(p)
            default: break
            }
        }
        // What was done in a folder that is no longer the vault is not remembered, so the next round does it again in the new one.
        func still() throws { guard node.store.vault === vault else { throw NuzevaError("The data folder changed during a sync. Trying again.") } }
        try still(); try keep(mine) { $0.base = st.base; $0.remote = st.remote }; persist()
        for p in pulls {
            guard let want = st.remote[p] else { continue }
            let data = try await download(p)
            let got = Hash.sha256(data)
            // The file changed on the Primary while we were reading the list. The next round picks it up.
            if got != want { st.remote[p] = got }
            if case .keptBoth(let copy) = try vault.save(data, to: p, expected: local[p], from: node.fleet.fleet.primary?.info.name) { node.log("Two copies kept: \(copy)") }
            st.base[p] = got
            changedHere = true
            try still(); try keep(mine) { $0.base[p] = st.base[p]; $0.remote[p] = st.remote[p] }
        }
        try keep(mine) { $0.rev = m.args["rev"]?.int ?? since }; persist()
        if changedHere { node.onVaultChanged?() }
        // Files made by a conflict on the Primary carry a newer number, so the next round brings them.
        set { $0.lastSync = Date(); $0.waiting = 0; $0.error = nil }
    }

    private func syncDesk() async throws {
        let desk = node.store.desk
        let (pushed, pulled, mine) = lock.withLock { (state.deskPushed, state.deskPulled, era) }
        let (at, out) = try desk.changes(since: pushed)
        for start in stride(from: 0, to: out.count, by: 500) { _ = try await ask(LinkMessage("desk.push", body: try Coding.encoder.encode(Array(out[start..<min(out.count, start + 500)])))) }
        let r = try await ask(LinkMessage("desk.pull", .object(["since": .number(Double(pulled))])), timeout: 120)
        try desk.merge(try Coding.decoder.decode([DeskRecord].self, from: r.body))
        // Only what was sent counts as sent. An edit made during the pull has a higher number and goes with the next round.
        try keep(mine) { $0.deskPulled = r.args["rev"]?.int ?? pulled; $0.deskPushed = at }
        persist()
    }

    private func upload(_ p: String, from vault: Vault, base: String?) async throws -> (String, String) {
        let data = try Data(contentsOf: vault.url(p), options: .mappedIfSafe), sha = Hash.sha256(data)
        var at = 0
        while true {
            let part = data.subdata(in: at..<min(data.count, at + NodeLink.chunk))
            var a: [String: JSON] = ["path": .string(p), "sha": .string(sha), "size": .number(Double(data.count)), "offset": .number(Double(at))]
            if let base { a["base"] = .string(base) }
            let r = try await ask(LinkMessage("file.put", .object(a), body: part), timeout: 120)
            if r.op != "more" { return (r.op, r.args["sha"]?.string ?? sha) }
            at += part.count
        }
    }
    func download(_ p: String) async throws -> Data {
        var data = Data()
        while true {
            let r = try await ask(LinkMessage("file.get", .object(["path": .string(p), "offset": .number(Double(data.count))])), timeout: 120)
            data.append(r.body)
            if data.count >= r.args["size"]?.int ?? 0 || r.body.isEmpty { return data }
        }
    }
    /// Brings one attachment when it is opened.
    public func fetch(_ p: String) async throws { let d = try await download(p); try node.store.vault.save(d, to: p, expected: nil); lock.withLock { state.base[p] = Hash.sha256(d) }; persist() }
}

public extension NodeLink {
    func askPrimary(_ m: LinkMessage, timeout: Double = 60) async throws -> LinkMessage { try await client.ask(m, timeout: timeout) }
    func fetchAttachment(_ p: String) async throws { try await client.fetch(p) }
}
