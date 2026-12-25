import Foundation
import Network
import NuzevaCore
import NuzevaStore

public struct NearbyMac: Sendable, Identifiable, Equatable {
    public var id: String, name: String, role: String, epoch: Int, link: LinkKind
    let endpoint: NWEndpoint, interfaces: [NWInterface]
    public static func == (a: NearbyMac, b: NearbyMac) -> Bool { a.id == b.id && a.name == b.name && a.role == b.role && a.link == b.link && a.epoch == b.epoch }
}
public struct LinkEvent: Codable, Sendable, Identifiable, Equatable { public var id = ULID.make(), at = Date(); public var text: String }

public struct SyncStatus: Sendable, Equatable {
    public var connected = false, link: LinkKind?, lastSync: Date?, waiting = 0, error: String?, syncing = false
    public init() {}
}

/// Pairing, the Primary's service and the client's sync, for one Mac.
public final class NodeLink: @unchecked Sendable {
    public let me: NodeIdentity, info: MacInfo, store: DataStore, fleet: FleetStore, pairing: PairingDesk, ledger: Ledger
    let paths: AppPaths, headless: Bool
    public private(set) var port: UInt16
    let lock = NSRecursiveLock()
    var listener: NWListener?, browser: NWBrowser?
    var found: [String: NearbyMac] = [:], seesSelf = false
    var frozenUntil = Date.distantPast, frozenFor = ""
    var client: SyncClient!
    var tasks: [Task<Void, Never>] = []
    private var eventList: [LinkEvent]
    var uploads: [String: (url: URL, size: Int64)] = [:]
    var orders: [String: String] = [:]
    var served: [ObjectIdentifier: Channel] = [:]

    public var onEvent: (@Sendable (LinkEvent) -> Void)?
    public var onVaultChanged: (@Sendable () -> Void)?
    public var onStatus: (@Sendable () -> Void)?
    /// Answers requests that belong to other modules: news, library search, the Primary's model.
    public var onRequest: (@Sendable (LinkMessage) async throws -> LinkMessage?)?

    /// False while macOS keeps this app off the local network. Tests replace it.
    public lazy var reachesNetwork: @Sendable () async -> Bool = { [weak self, id = me.id] in
        guard let self, self.listener != nil else { return true }
        // The browser that is already running answers this. A second one is opened only when there is none.
        guard self.browser != nil else { return await NodeLink.seesOwnAdvert(id) }
        for _ in 0..<20 { if self.lock.withLock({ self.seesSelf }) { return true }; try? await Task.sleep(nanoseconds: 100_000_000) }
        return false
    }

    public init(paths: AppPaths, store: DataStore, name: String? = nil, port: UInt16 = Nuzeva.port, headless: Bool = false) throws {
        self.paths = paths; self.store = store; self.port = port; self.headless = headless
        me = try NodeIdentity.loadOrCreate(paths)
        info = MacInfo.current(name: name)
        fleet = FleetStore(paths, me: Device(id: me.id, info: info, fingerprint: me.fingerprint, addresses: Interfaces.reachableNames(), port: port, headless: headless))
        pairing = PairingDesk(paths); ledger = Ledger(paths)
        eventList = SafeFile.load([LinkEvent].self, from: paths.file("events.json")) ?? []
        client = SyncClient(self)
    }

    public var events: [LinkEvent] { lock.withLock { eventList } }
    public func log(_ text: String) {
        let e = LinkEvent(text: text)
        lock.withLock { eventList.insert(e, at: 0); eventList = Array(eventList.prefix(200)); try? SafeFile.save(eventList, to: paths.file("events.json")) }
        Log.info(text); onEvent?(e)
    }
    public var status: SyncStatus { client.status }
    public var nearby: [NearbyMac] { lock.withLock { found.values.sorted { ($0.link, $0.name) < ($1.link, $1.name) } } }
    public var isPrimary: Bool { fleet.isPrimary }
    public var isFrozen: Bool { lock.withLock { frozenUntil > Date() } }

    public func start(browse: Bool = true) async throws {
        try await listen()
        if browse { startBrowser() }
        tasks.append(Task.detached { [weak self] in
            var beat = 0
            while !Task.isCancelled {
                guard let self else { return }
                if self.isPrimary {
                    if beat % 3 == 0 { self.scanAsPrimary() }
                    if beat % 8 == 0 { await self.announce() }
                } else { await self.client.cycle(forceScan: beat % 4 == 0) }
                beat += 1
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        })
    }
    public func stop() {
        tasks.forEach { $0.cancel() }; tasks = []
        listener?.cancel(); browser?.cancel(); listener = nil; browser = nil
        lock.withLock { let l = Array(served.values); served = [:]; return l }.forEach { $0.close() }
        client.disconnect()
    }
    /// Runs one round now, for buttons and tests.
    public func syncNow() async { if isPrimary { scanAsPrimary() } else { await client.cycle(forceScan: true) } }

    public func scanAsPrimary() {
        guard store.isReady, let files = try? store.vault.scan() else { return }
        let was = ledger.held.count
        if ledger.update(files) { onVaultChanged?() }
        if ledger.held.count > 0, was == 0 { log("\(ledger.held.count) notes vanished from the vault at once. Other Macs keep theirs until you confirm.") }
    }
    public func confirmDeletions() { if let f = try? store.vault.scan() { ledger.update(f, allowMassDelete: true); onVaultChanged?() } }
    /// Puts vanished notes back from the versions Nuzeva kept.
    public func restoreVanished() -> Int {
        var n = 0
        for p in ledger.held { if let sha = ledger.live()[p], let d = store.vault.history.data(sha), (try? store.vault.save(d, to: p, expected: nil, from: "restore")) != nil { n += 1 } }
        scanAsPrimary(); onVaultChanged?(); return n
    }

    // MARK: Listening
    private func listen() async throws {
        for attempt in 0..<20 {
            let p = NWEndpoint.Port(rawValue: port)!
            let params = Channel.parameters(me); params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: p)
            l.newConnectionHandler = { [weak self] c in self?.serve(c) }
            l.service = service()
            let ok: Bool = await withCheckedContinuation { c in
                let once = Once()
                l.stateUpdateHandler = { s in
                    switch s { case .ready: once.run { c.resume(returning: true) }; case .failed, .cancelled: once.run { c.resume(returning: false) }; default: break }
                }
                l.start(queue: Channel.queue)
                Channel.queue.asyncAfter(deadline: .now() + 5) { once.run { c.resume(returning: false) } }
            }
            if ok {
                listener = l; if let real = l.port?.rawValue, real != 0 { port = real }
                fleet.edit { f in if let i = f.devices.firstIndex(where: { $0.id == me.id }) { f.devices[i].port = port } }
                if attempt > 0 { log("Port \(Nuzeva.port) was busy, so this Mac uses \(port).") }
                return
            }
            l.cancel(); port += 1
        }
        throw NuzevaError("No free port was found for linking.")
    }
    private func service() -> NWListener.Service {
        let f = fleet.fleet
        var t = NWTXTRecord(); t["id"] = me.id; t["name"] = info.name; t["role"] = f.primaryID == me.id ? "primary" : "client"; t["epoch"] = String(f.epoch); t["v"] = "1"
        return NWListener.Service(name: "\(info.name.prefix(40)) \(me.id.suffix(4))", type: Nuzeva.bonjourType, txtRecord: t)
    }
    func refreshAdvert() { listener?.service = service() }
    private func startBrowser() {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: Nuzeva.bonjourType, domain: nil), using: NWParameters())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let own = Self.has(self.me.id, in: results)
            let next = Dictionary(Self.read(results, except: self.me.id).map { ($0.id, $0) }) { a, _ in a }
            self.lock.withLock { self.found = next; self.seesSelf = own }
            self.onStatus?()
        }
        b.start(queue: Channel.queue); browser = b
    }

    /// Lists nearby Macs without joining anything. Used by setup, before this Mac has data.
    public static func watch(_ f: @escaping @Sendable ([NearbyMac]) -> Void) -> Stopper {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: Nuzeva.bonjourType, domain: nil), using: NWParameters())
        b.browseResultsChangedHandler = { results, _ in f(read(results, except: "")) }
        b.start(queue: Channel.queue); return Stopper { b.cancel() }
    }
    static func has(_ id: String, in r: Set<NWBrowser.Result>) -> Bool { r.contains { if case .bonjour(let t) = $0.metadata { return t["id"] == id }; return false } }
    static func read(_ results: Set<NWBrowser.Result>, except me: String) -> [NearbyMac] {
        let kinds = Interfaces.kinds()
        return results.compactMap { r in
            guard case .bonjour(let t) = r.metadata, let id = t["id"], id != me else { return nil }
            let ordered = r.interfaces.sorted { (kinds[$0.name] ?? .other) < (kinds[$1.name] ?? .other) }
            return NearbyMac(id: id, name: t["name"] ?? "Mac", role: t["role"] ?? "", epoch: Int(t["epoch"] ?? "") ?? 0, link: ordered.first.map { kinds[$0.name] ?? .other } ?? .other, endpoint: r.endpoint, interfaces: ordered)
        }.sorted { ($0.link, $0.name) < ($1.link, $1.name) }
    }

    // MARK: Connecting
    /// Tries Thunderbolt, then Ethernet, then Wi-Fi, then saved addresses. A known Mac must show its pinned certificate.
    func connect(id: String?, addresses: [String], port: UInt16, pinned: String?) async throws -> Channel {
        var last: Error = NuzevaError("That Mac could not be found on the network.")
        var tries: [(NWEndpoint, NWInterface?)] = []
        if let id, let n = lock.withLock({ found[id] }) { tries += n.interfaces.map { (n.endpoint, $0) } }
        // The address that worked when linking is tried first.
        let known = id != nil && id == fleet.fleet.primaryID ? (try? String(contentsOf: paths.file("primary-address"), encoding: .utf8)).map { [$0] } ?? [] : []
        for a in known + addresses.filter({ !known.contains($0) }) where !a.isEmpty { tries.append((.hostPort(host: NWEndpoint.Host(a), port: NWEndpoint.Port(rawValue: port)!), nil)) }
        for (e, i) in tries {
            let ch = Channel(NWConnection(to: e, using: Channel.parameters(me, interface: i)))
            do {
                try await ch.open(timeout: 3)
                if ch.peerFingerprint == me.fingerprint { ch.close(); last = NuzevaError("That address is this Mac."); continue }
                if let pinned, ch.peerFingerprint != pinned { ch.close(); last = NuzevaError("A different certificate answered at that address, so nothing was sent."); continue }
                return ch
            } catch { ch.close(); last = error }
        }
        if let t = last as? LinkTimeout { let ok = t.online ? await reachesNetwork() : true; throw ok ? t.plain : NuzevaError(Channel.needsAllow) }
        throw last
    }
    /// macOS has no way to ask whether the local network question was answered: until it is, connections look healthy and stay silent.
    /// It also hides every Bonjour result, even this Mac's own advert. So if this Mac cannot see itself, the permission is missing.
    static func seesOwnAdvert(_ id: String, wait: Double = 2) async -> Bool {
        await withCheckedContinuation { c in
            let once = Once(), b = NWBrowser(for: .bonjourWithTXTRecord(type: Nuzeva.bonjourType, domain: nil), using: NWParameters())
            let end: @Sendable (Bool) -> Void = { ok in once.run { b.cancel(); c.resume(returning: ok) } }
            b.browseResultsChangedHandler = { r, _ in if has(id, in: r) { end(true) } }
            b.start(queue: Channel.queue); Channel.queue.asyncAfter(deadline: .now() + wait) { end(false) }
        }
    }

    /// Joins the fleet of the Mac that shows the code. This Mac becomes its client.
    public func join(_ target: NearbyMac?, address: String = "", port: UInt16 = Nuzeva.port, code: String) async throws {
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else { throw NuzevaError("The code has six digits.") }
        guard fleet.fleet.devices.count == 1 || !isPrimary else { throw NuzevaError("This Mac is Primary for other Macs. Move the Primary or unlink them first.") }
        let ch = try await connect(id: target?.id, addresses: target == nil ? [address] : [], port: port, pinned: nil)
        defer { ch.close() }
        let mine = fleet.fleet.devices.first { $0.id == me.id }!
        _ = try await ch.ask(LinkMessage("pair.begin"))
        try await PairProof.run(on: ch, code: digits, me: me.fingerprint)
        let r = try await ch.ask(LinkMessage("pair.finish", try JSON.from(mine)))
        guard let f = try r.args["fleet"]?.decode(Fleet.self), f.devices.contains(where: { $0.fingerprint == ch.peerFingerprint }) else { throw NuzevaError("The Primary sent an unreadable list of Macs.") }
        if target == nil { try? SafeFile.write(Data(address.trimmed.utf8), to: paths.file("primary-address")) } else { try? FileManager.default.removeItem(at: paths.file("primary-address")) }
        client.reset(keepBase: false)
        fleet.adopt(f); refreshAdvert()
        log("Linked to \(f.primary?.info.name ?? "the Primary") over \(ch.kind.rawValue)")
        onStatus?()
    }

    public func unlink(_ id: String) async {
        guard let d = fleet.fleet.devices.first(where: { $0.id == id }), id != me.id else { return }
        if isPrimary {
            fleet.edit { $0.devices.removeAll { $0.id == id } }; log("\(d.info.name) unlinked")
        } else if id == fleet.fleet.primaryID { await leave() }
    }
    /// This Mac stops being a client and keeps its full copy.
    public func leave() async {
        _ = try? await client.ask(LinkMessage("leave"))
        standAlone(); log("This Mac left the fleet and keeps its own copy")
    }
    func standAlone() {
        client.reset(keepBase: false)
        fleet.edit { f in let own = f.devices.first { $0.id == me.id }!; f = Fleet(me: own) }
        ledger.reset(); scanAsPrimary(); refreshAdvert(); onStatus?()
    }

    // MARK: Primary changes
    /// Copies and checks everything, pauses the old Primary, then switches. The old Primary keeps its copy as a client.
    public func becomePrimary(progress: @Sendable (String) -> Void = { _ in }) async throws {
        guard !isPrimary else { return }
        progress("Copying from the Primary"); try await client.sync(full: true)
        progress("Pausing changes"); _ = try await client.ask(LinkMessage("freeze"))
        do {
            try await client.sync(full: true)
            progress("Checking every file")
            let theirs = try await client.ask(LinkMessage("digest"), timeout: 300).args
            let files = try store.vault.scan().mapValues(\.sha)
            guard theirs["files"]?.string == Vault.digest(files) else { throw NuzevaError("The copies do not match yet, so the Primary was not moved. Sync again and retry.") }
            guard theirs["desk"]?.string == store.desk.digest() else { throw NuzevaError("The desk data does not match yet, so the Primary was not moved. Try again.") }
            var next = fleet.fleet; next.epoch += 1; next.primaryID = me.id
            progress("Switching"); _ = try await client.ask(LinkMessage("handover", .object(["fleet": try JSON.from(next)])))
            client.reset(keepBase: true); fleet.adopt(next); ledger.update(try store.vault.scan(), allowMassDelete: true); refreshAdvert()
            log("\(info.name) is now Primary. \(files.count) files checked."); onStatus?()
        } catch { _ = try? await client.ask(LinkMessage("unfreeze")); throw error }
        await announce()
    }
    /// For when the old Primary is lost. Where copies differ, both are kept when it returns.
    public func takeOver() async {
        guard !isPrimary else { return }
        let old = fleet.fleet.primary?.info.name ?? "the old Primary"
        client.reset(keepBase: false)
        fleet.edit { f in f.epoch += 1; f.primaryID = me.id; f.forcedEpoch = f.epoch }
        scanAsPrimary(); refreshAdvert(); log("\(info.name) took over as Primary because \(old) is away"); onStatus?()
        await announce()
    }
    /// The Primary's screen can ask a client to become Primary. The client picks the order up on its next visit.
    public func requestMove(to id: String) { lock.withLock { orders[id] = "becomePrimary" }; log("Asked \(fleet.fleet.devices.first { $0.id == id }?.info.name ?? "the client") to become Primary") }

    /// Tells Macs that have not checked in who the Primary is.
    func announce() async {
        let f = fleet.fleet
        guard f.primaryID == me.id, f.devices.count > 1, let body = try? JSON.from(f) else { return }
        for d in f.devices where d.id != me.id && !d.isOnline {
            guard let ch = try? await connect(id: d.id, addresses: d.addresses, port: d.port, pinned: d.fingerprint) else { continue }
            if let r = try? await ch.ask(LinkMessage("fleet", .object(["fleet": body])), timeout: 5), let other = try? r.args["fleet"]?.decode(Fleet.self), other.beats(f) { yield(to: other) }
            ch.close()
        }
    }
    /// Another Mac holds a newer claim, so this one becomes its client.
    func yield(to other: Fleet) {
        guard other.devices.contains(where: { $0.id == me.id }), other.beats(fleet.fleet), other.primary != nil else { return }
        let was = isPrimary, forced = other.forcedEpoch > fleet.fleet.forcedEpoch
        client.reset(keepBase: !was && !forced)
        fleet.adopt(other); refreshAdvert()
        if was { log("\(other.primary!.info.name) is Primary now. This Mac continues as a client.") }
        onStatus?()
    }
}
public final class Stopper: @unchecked Sendable { private let f: () -> Void; init(_ f: @escaping () -> Void) { self.f = f }; public func stop() { f() } }
