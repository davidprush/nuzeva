import Foundation
import Network
import Security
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
    /// Guards every field below it. Callbacks, fleet edits and scans run without it.
    let lock = NSRecursiveLock()
    private var listener: NWListener?, browser: NWBrowser?, tasks: [Task<Void, Never>] = [], usedPort: UInt16
    /// start and stop count here, so work begun before a stop cannot put anything back after it.
    private var running = false, run = 0, loopback = false
    var isLoopbackOnly: Bool { lock.withLock { loopback } }
    public var advertisesBonjour: Bool { lock.withLock { listener?.service != nil } }
    /// Maximum total duration for a remote-requested detach freeze lease (30 minutes), preventing a crashed
    /// coordinator from wedging a peer indefinitely while still supporting arbitrarily large vaults via renewal.
    public static let maxRemoteDetachFreezeSeconds: TimeInterval = 30 * 60
    public var isRunning: Bool { lock.withLock { running } }

    /// Dedicated detach freeze state, isolated from legacy Primary-move `freeze`/`unfreeze` so a remote
    /// `unfreeze` request can never clear an active detach freeze and a local detach never expires after 120s.
    private var detachFreezeActive = false
    private var detachFreezeOwner: String? = nil
    private var detachFreezeToken: String? = nil
    private var detachFreezeStartedAt = Date.distantPast
    private var detachFreezeDeadline = Date.distantPast
    private var detachFreezeWatchdog: Task<Void, Never>? = nil

    /// Lifetime of a pending self-detach rollback record on the Primary/successor (configurable for tests).
    var recentDetachTTL: TimeInterval = 30 * 60
    #if DEBUG
    /// Debug/test-only seam: drops the reply once after a live self-detach leave/handover succeeds on the peer.
    var simulateNotifyReplyLostOnce: Bool = false
    #endif

    /// Generates a 256-bit CSPRNG hex token on the Primary/successor for a pending detach rollback window.
    static func generateRollbackToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw NuzevaError("Could not generate a secure rollback token.")
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Constant-time string comparison for rollback tokens.
    static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8), b = Array(rhs.utf8)
        guard a.count == b.count, !a.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    /// Pending self-detaches remembered durably (keyed by pinned TLS fingerprint + rollbackToken)
    /// ONLY while the detaching Mac's journal is uncommitted. Cleared on commit, rejoin, or expiry.
    struct RecentDetachRecord: Codable, Sendable {
        var device: Device
        var wasPrimary: Bool
        var rollbackToken: String
        var at: Date
        var expiresAt: Date
    }
    private static let recentDetachesFilename = "recent-detaches.json"
    private var recentDetaches: [String: RecentDetachRecord] = [:]
    private var inFlightRemoteDetaches: Set<String> = []

    private func persistRecentDetachesLocked(_ map: [String: RecentDetachRecord]) {
        let url = paths.file(Self.recentDetachesFilename)
        if map.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try? SafeFile.saveDurable(map, to: url)
        }
    }
    func recordRecentDetach(_ d: Device, wasPrimary: Bool, rollbackToken: String) {
        guard !rollbackToken.isEmpty else { return }
        let now = Date()
        let expires = now.addingTimeInterval(max(0, recentDetachTTL))
        lock.withLock {
            recentDetaches = recentDetaches.filter { $0.value.expiresAt > now }
            recentDetaches[d.fingerprint] = RecentDetachRecord(device: d, wasPrimary: wasPrimary, rollbackToken: rollbackToken, at: now, expiresAt: expires)
            persistRecentDetachesLocked(recentDetaches)
        }
    }
    func recentDetachedDevice(fingerprint: String) -> RecentDetachRecord? {
        let now = Date()
        return lock.withLock {
            guard let rec = recentDetaches[fingerprint] else { return nil }
            if rec.expiresAt <= now {
                recentDetaches.removeValue(forKey: fingerprint)
                persistRecentDetachesLocked(recentDetaches)
                return nil
            }
            return rec
        }
    }
    func clearRecentDetach(fingerprint: String) {
        lock.withLock {
            if recentDetaches.removeValue(forKey: fingerprint) != nil {
                persistRecentDetachesLocked(recentDetaches)
            }
        }
    }
    func beginRemoteDetach(_ targetID: String) {
        lock.withLock { _ = inFlightRemoteDetaches.insert(targetID) }
    }
    func endRemoteDetach(_ targetID: String) {
        lock.withLock { _ = inFlightRemoteDetaches.remove(targetID) }
    }
    func isRemoteDetachInFlight(_ targetID: String) -> Bool {
        lock.withLock { targetID.isEmpty ? !inFlightRemoteDetaches.isEmpty : inFlightRemoteDetaches.contains(targetID) }
    }

    public var isDetachFreezeActive: Bool {
        lock.withLock { detachFreezeActive && detachFreezeDeadline > Date() }
    }

    func acquireLocalDetachFreeze() {
        lock.withLock {
            detachFreezeWatchdog?.cancel()
            detachFreezeWatchdog = nil
            detachFreezeActive = true
            detachFreezeOwner = me.id
            detachFreezeToken = nil
            detachFreezeStartedAt = Date()
            detachFreezeDeadline = .distantFuture
        }
        store.setDetachFrozen(true)
        onStatus?()
    }

    func releaseLocalDetachFreeze() {
        let released: Bool = lock.withLock {
            guard detachFreezeActive, detachFreezeOwner == me.id else { return false }
            detachFreezeWatchdog?.cancel()
            detachFreezeWatchdog = nil
            detachFreezeActive = false
            detachFreezeOwner = nil
            detachFreezeToken = nil
            detachFreezeDeadline = .distantPast
            return true
        }
        if released {
            store.setDetachFrozen(false)
            onStatus?()
        }
    }

    func acquireRemoteDetachFreeze(owner: String, token: String, leaseSeconds: TimeInterval = 90) {
        let clamped = max(5, min(leaseSeconds, Self.maxRemoteDetachFreezeSeconds))
        let now = Date()
        let deadline = now.addingTimeInterval(clamped)
        lock.withLock {
            detachFreezeWatchdog?.cancel()
            detachFreezeActive = true
            detachFreezeOwner = owner
            detachFreezeToken = token
            detachFreezeStartedAt = now
            detachFreezeDeadline = deadline
            scheduleRemoteDetachWatchdogLocked(token: token, seconds: clamped)
        }
        store.setDetachFrozen(true)
        onStatus?()
    }

    func renewRemoteDetachFreeze(owner: String, token: String, leaseSeconds: TimeInterval = 90) throws {
        let now = Date()
        try lock.withLock {
            guard detachFreezeActive, detachFreezeOwner == owner, detachFreezeToken == token else {
                throw NuzevaError("No matching remote detach freeze is active.")
            }
            let hardCap = detachFreezeStartedAt.addingTimeInterval(Self.maxRemoteDetachFreezeSeconds)
            let next = min(now.addingTimeInterval(max(5, leaseSeconds)), hardCap)
            guard next > now else {
                throw NuzevaError("Remote detach freeze reached its maximum duration.")
            }
            detachFreezeWatchdog?.cancel()
            detachFreezeDeadline = next
            scheduleRemoteDetachWatchdogLocked(token: token, seconds: next.timeIntervalSince(now))
        }
    }

    func releaseRemoteDetachFreeze(owner: String, token: String?) {
        let released: Bool = lock.withLock {
            guard detachFreezeActive, detachFreezeOwner == owner else { return false }
            if let token, let activeToken = detachFreezeToken, token != activeToken { return false }
            detachFreezeWatchdog?.cancel()
            detachFreezeWatchdog = nil
            detachFreezeActive = false
            detachFreezeOwner = nil
            detachFreezeToken = nil
            detachFreezeDeadline = .distantPast
            return true
        }
        if released {
            store.setDetachFrozen(false)
            client.setSyncSuspended(false)
            onStatus?()
        }
    }

    private func scheduleRemoteDetachWatchdogLocked(token: String, seconds: TimeInterval) {
        detachFreezeWatchdog = Task.detached { [weak self] in
            let ns = UInt64(max(0.05, seconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard let self else { return }
            let expired: Bool = self.lock.withLock {
                guard self.detachFreezeActive, self.detachFreezeToken == token, Date() >= self.detachFreezeDeadline else { return false }
                self.detachFreezeActive = false
                self.detachFreezeOwner = nil
                self.detachFreezeToken = nil
                self.detachFreezeDeadline = .distantPast
                self.detachFreezeWatchdog = nil
                return true
            }
            if expired {
                self.store.setDetachFrozen(false)
                self.client.setSyncSuspended(false)
                self.onStatus?()
            }
        }
    }
    private let scans = Turns(), adverts = NSLock()
    public var port: UInt16 { lock.withLock { usedPort } }
    var found: [String: NearbyMac] = [:], seesSelf = false
    var frozenUntil = Date.distantPast, frozenFor = ""
    private(set) var client: SyncClient!
    private var eventList: [LinkEvent]
    var uploads: [String: (url: URL, size: Int64)] = [:]
    var orders: [String: String] = [:]
    var served: [ObjectIdentifier: Channel] = [:]

    private struct Handlers: Sendable {
        var event: (@Sendable (LinkEvent) -> Void)?, vault: (@Sendable () -> Void)?, status: (@Sendable () -> Void)?
        var request: (@Sendable (LinkMessage) async throws -> LinkMessage?)?
        var reaches: @Sendable () async -> Bool = { true }
    }
    private var handlers = Handlers()
    private func handler<T>(_ k: KeyPath<Handlers, T>) -> T { lock.withLock { handlers[keyPath: k] } }
    private func handle(_ f: (inout Handlers) -> Void) { lock.withLock { f(&handlers) } }
    public var onEvent: (@Sendable (LinkEvent) -> Void)? { get { handler(\.event) } set { handle { $0.event = newValue } } }
    public var onVaultChanged: (@Sendable () -> Void)? { get { handler(\.vault) } set { handle { $0.vault = newValue } } }
    public var onStatus: (@Sendable () -> Void)? { get { handler(\.status) } set { handle { $0.status = newValue } } }
    /// Answers requests that belong to other modules: news, library search, the Primary's model.
    public var onRequest: (@Sendable (LinkMessage) async throws -> LinkMessage?)? { get { handler(\.request) } set { handle { $0.request = newValue } } }
    /// False while macOS keeps this app off the local network. Set in init. Tests replace it.
    public var reachesNetwork: @Sendable () async -> Bool { get { handler(\.reaches) } set { handle { $0.reaches = newValue } } }

    private func seesNetwork() async -> Bool {
        let (listens, browses) = lock.withLock { (listener != nil, browser != nil) }
        guard listens else { return true }
        // The browser that is already running answers this. A second one is opened only when there is none.
        guard browses else { return await NodeLink.seesOwnAdvert(me.id) }
        for _ in 0..<20 { if lock.withLock({ seesSelf }) { return true }; try? await Task.sleep(nanoseconds: 100_000_000) }
        return false
    }

    public init(paths: AppPaths, store: DataStore, name: String? = nil, port: UInt16 = Nuzeva.port, headless: Bool = false) throws {
        self.paths = paths; self.store = store; usedPort = port; self.headless = headless
        me = try NodeIdentity.loadOrCreate(paths)
        info = MacInfo.current(name: name)
        fleet = FleetStore(paths, me: Device(id: me.id, info: info, fingerprint: me.fingerprint, addresses: Interfaces.reachableNames(), port: port, headless: headless))
        pairing = PairingDesk(paths); ledger = Ledger(paths)
        eventList = SafeFile.load([LinkEvent].self, from: paths.file("events.json")) ?? []
        if let loaded = SafeFile.load([String: RecentDetachRecord].self, from: paths.file(Self.recentDetachesFilename)) {
            let now = Date()
            let valid = loaded.filter { $0.value.expiresAt > now }
            recentDetaches = valid
            if valid.count != loaded.count {
                if valid.isEmpty {
                    try? FileManager.default.removeItem(at: paths.file(Self.recentDetachesFilename))
                } else {
                    try? SafeFile.saveDurable(valid, to: paths.file(Self.recentDetachesFilename))
                }
            }
        }
        client = SyncClient(self)
        handlers.reaches = { [weak self] in await self?.seesNetwork() ?? true }
        // Restore local detach freeze across restarts whenever a detach journal is still pending.
        if DataStore.pendingDetachJournal(paths) != nil {
            acquireLocalDetachFreeze()
        }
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
    public var isFrozen: Bool { lock.withLock { frozenUntil > Date() || (detachFreezeActive && detachFreezeDeadline > Date()) } }

    public func start(browse: Bool = true, loopbackOnly: Bool = false) async throws {
        lock.withLock { loopback = loopbackOnly }
        if loopbackOnly {
            fleet.edit { f in
                if let i = f.devices.firstIndex(where: { $0.id == me.id }) { f.devices[i].addresses = ["127.0.0.1"] }
            }
        }
        let mine: Int? = lock.withLock { if running { return nil }; running = true; run += 1; return run }
        guard let mine else { return }
        do { try await listen(mine) } catch { lock.withLock { if run == mine { running = false } }; throw error }
        if browse { startBrowser(mine) }
        let t = Task.detached { [weak self] in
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
        }
        if !keep(mine, { tasks.append(t) }) { t.cancel() }
    }
    /// Stores something for this run. False when the link was stopped meanwhile, so the caller puts it away.
    private func keep(_ mine: Int, _ f: () -> Void) -> Bool { lock.withLock { guard running, run == mine else { return false }; f(); return true } }
    public func stop() {
        let (t, l, b, s) = lock.withLock { () -> ([Task<Void, Never>], NWListener?, NWBrowser?, [Channel]) in
            defer { running = false; tasks = []; listener = nil; browser = nil; served = [:] }
            return (tasks, listener, browser, Array(served.values))
        }
        t.forEach { $0.cancel() }; l?.cancel(); b?.cancel(); s.forEach { $0.close() }
        client.disconnect()
    }
    /// Keeps an accepted connection. False when the link is stopped.
    func admit(_ ch: Channel) -> Bool { lock.withLock { if running { served[ObjectIdentifier(ch)] = ch }; return running } }
    /// Runs one round now, for buttons and tests.
    public func syncNow() async { if isPrimary { scanAsPrimary() } else { await client.cycle(forceScan: true) } }

    /// One scan at a time. Calls that arrive during a scan share the next one.
    public func scanAsPrimary() {
        var changed = false, lost = 0
        scans.share {
            let v = store.view, from = ledger.rev
            guard v.isReady, let files = try? v.vault.scan(), store.vault === v.vault else { return }
            let was = ledger.held.count
            changed = ledger.update(files, asOf: from)
            let now = ledger.held.count; if now > 0, was == 0 { lost = now }
        }
        if changed { onVaultChanged?() }
        if lost > 0 { log("\(lost) notes vanished from the vault at once. Other Macs keep theirs until you confirm.") }
    }
    /// Takes the vault as it is now, however many files are gone.
    private func acceptFiles() throws { try scans.alone { let v = store.view; try v.requireWritable(); let from = ledger.rev; ledger.update(try v.vault.scan(), allowMassDelete: true, asOf: from) } }
    public func confirmDeletions() { if (try? acceptFiles()) != nil { onVaultChanged?() } }
    /// Puts vanished notes back from the versions Nuzeva kept.
    public func restoreVanished() -> Int {
        var n = 0; let vault = store.vault, live = ledger.live()
        for p in ledger.held { if let sha = live[p], let d = vault.history.data(sha), (try? vault.save(d, to: p, expected: nil, from: "restore")) != nil { n += 1 } }
        scanAsPrimary(); onVaultChanged?(); return n
    }

    // MARK: Listening
    private func listen(_ mine: Int) async throws {
        // Try the requested port first so a restart can keep the same port when it is free.
        // Do not set allowLocalEndpointReuse: with reuse, a busy port can still become ready and share
        // the socket, so connections can reach the wrong Mac. If the requested port is briefly busy
        // after a restart, retry it, then bind port 0 and let the OS assign a free port.
        // Port 0 is assigned atomically, so there is no probe-then-bind race.
        var candidates: [UInt16] = []
        if port != 0 { candidates.append(contentsOf: [port, port, port, port]) }
        candidates.append(contentsOf: [0, 0, 0, 0, 0])
        var lastBusy = port
        for (attempt, requested) in candidates.enumerated() {
            let p = NWEndpoint.Port(rawValue: requested)!, queue = Channel.newQueue("listener")
            let params = Channel.parameters(me, queue: queue); params.allowLocalEndpointReuse = false
            let l: NWListener
            if lock.withLock({ loopback }) {
                params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: p)
                l = try NWListener(using: params)
            } else {
                l = try NWListener(using: params, on: p)
            }
            l.newConnectionHandler = { [weak self] c in self?.serve(c) }
            if !lock.withLock({ loopback }) { l.service = service() }
            let ok: Bool = await withCheckedContinuation { c in
                let once = Once()
                l.stateUpdateHandler = { s in
                    switch s { case .ready: once.run { c.resume(returning: true) }; case .failed, .cancelled: once.run { c.resume(returning: false) }; default: break }
                }
                l.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 5) { once.run { c.resume(returning: false) } }
            }
            if ok {
                let used = l.port?.rawValue ?? requested
                guard used != 0 else { l.cancel(); continue }
                guard keep(mine, { listener = l; usedPort = used }) else { l.cancel(); throw NuzevaError("Linking was stopped.") }
                fleet.edit { f in if let i = f.devices.firstIndex(where: { $0.id == me.id }) { f.devices[i].port = used } }
                if attempt > 0 { log("Port \(lastBusy) was busy, so this Mac uses \(used).") }
                return
            }
            l.cancel()
            if requested != 0 { lastBusy = requested }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        throw NuzevaError("No free port was found for linking.")
    }
    private func service() -> NWListener.Service {
        let f = fleet.fleet
        var t = NWTXTRecord(); t["id"] = me.id; t["name"] = info.name; t["role"] = f.primaryID == me.id ? "primary" : "client"; t["epoch"] = String(f.epoch); t["v"] = "1"
        return NWListener.Service(name: "\(info.name.prefix(40)) \(me.id.suffix(4))", type: Nuzeva.bonjourType, txtRecord: t)
    }
    func refreshAdvert() { if lock.withLock({ loopback }) { return }; adverts.withLock { let s = service(); lock.withLock { listener }?.service = s } }
    private func startBrowser(_ mine: Int) {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: Nuzeva.bonjourType, domain: nil), using: NWParameters())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let own = Self.has(self.me.id, in: results)
            let next = Dictionary(Self.read(results, except: self.me.id).map { ($0.id, $0) }) { a, _ in a }
            self.lock.withLock { self.found = next; self.seesSelf = own }
            self.onStatus?()
        }
        if keep(mine, { browser = b }) { b.start(queue: Channel.newQueue("browser")) }
    }

    /// Lists nearby Macs without joining anything. Used by setup, before this Mac has data.
    public static func watch(_ f: @escaping @Sendable ([NearbyMac]) -> Void) -> Stopper {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: Nuzeva.bonjourType, domain: nil), using: NWParameters())
        b.browseResultsChangedHandler = { results, _ in f(read(results, except: "")) }
        b.start(queue: Channel.newQueue("watch")); return Stopper { b.cancel() }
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
            let ch = Channel(to: e, me, interface: i)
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
            let once = Once(), queue = Channel.newQueue("self"), b = NWBrowser(for: .bonjourWithTXTRecord(type: Nuzeva.bonjourType, domain: nil), using: NWParameters())
            let end: @Sendable (Bool) -> Void = { ok in once.run { b.cancel(); c.resume(returning: ok) } }
            b.browseResultsChangedHandler = { r, _ in if has(id, in: r) { end(true) } }
            b.start(queue: queue); queue.asyncAfter(deadline: .now() + wait) { end(false) }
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
            client.reset(keepBase: true); fleet.adopt(next); try acceptFiles(); refreshAdvert()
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
