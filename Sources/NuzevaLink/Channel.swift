import Foundation
import Network
import Security
import NuzevaCore

struct WireHead: Codable { var op: String, args: JSON, ok: Bool, error: String?, size: Int }

public struct LinkMessage: Sendable {
    public var op: String, args: JSON, body: Data
    public init(_ op: String, _ args: JSON = .object([:]), body: Data = Data()) { self.op = op; self.args = args; self.body = body }
}

/// The other end never finished connecting. macOS gives the same silence while its local network question is unanswered, so the caller checks for that.
struct LinkTimeout: Error { var seconds: Double, online: Bool; var plain: NuzevaError { NuzevaError("No answer in \(Int(seconds.rounded(.up))) s. Check that Nuzeva is open on the other Mac and that its firewall lets Nuzeva in.") } }

/// One TLS 1.3 connection carrying framed requests. Both ends show a certificate; the caller decides whether to trust it.
public final class Channel: @unchecked Sendable {
    let conn: NWConnection
    /// Every callback and timer of this connection runs here, one at a time.
    let queue: DispatchQueue
    private let lock = NSLock()
    private var peer = "", port: LinkKind = .other
    public var peerFingerprint: String { lock.withLock { peer } }
    public var kind: LinkKind { lock.withLock { port } }
    private let gate = AsyncGate()
    /// A serial queue for one connection, listener or browser. Network.framework expects one that is not concurrent.
    static func newQueue(_ what: String) -> DispatchQueue { DispatchQueue(label: "nuzeva.link.\(what)") }
    static let maxBody = 64 * 1024 * 1024

    /// Takes a connection that a listener accepted.
    init(_ conn: NWConnection) { self.conn = conn; queue = Self.newQueue("in") }
    init(to e: NWEndpoint, _ me: NodeIdentity, interface: NWInterface? = nil) {
        queue = Self.newQueue("out"); conn = NWConnection(to: e, using: Self.parameters(me, interface: interface, queue: queue))
    }

    static func parameters(_ me: NodeIdentity, interface: NWInterface? = nil, queue: DispatchQueue) -> NWParameters {
        let tls = NWProtocolTLS.Options(), o = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(o, .TLSv13)
        sec_protocol_options_set_local_identity(o, me.secIdentity)
        sec_protocol_options_set_peer_authentication_required(o, true)
        sec_protocol_options_add_tls_application_protocol(o, "nuzeva/1")
        // Self-signed certificates are expected. Trust is decided by the pinned fingerprint after the handshake, never by this step.
        sec_protocol_options_set_verify_block(o, { _, _, done in done(true) }, queue)
        let tcp = NWProtocolTCP.Options(); tcp.enableKeepalive = true; tcp.keepaliveIdle = 20; tcp.noDelay = true
        let p = NWParameters(tls: tls, tcp: tcp)
        p.includePeerToPeer = false
        if let interface { p.requiredInterface = interface }
        return p
    }

    static let needsAllow = "macOS is not letting Nuzeva reach your network yet. Press Allow when macOS asks, or turn Nuzeva on in System Settings, Privacy & Security, Local Network. Then try again. No password is needed."
    func open(timeout: Double) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let once = Once()
            conn.stateUpdateHandler = { [conn] s in
                switch s {
                case .ready: once.run { c.resume() }
                case .failed(let e): once.run { c.resume(throwing: NuzevaError("Could not connect: \(e.localizedDescription)")) }
                case .cancelled: once.run { c.resume(throwing: NuzevaError("The connection closed.")) }
                default: break
                }
                _ = conn
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [conn] in once.run { let path = conn.currentPath, no = path?.unsatisfiedReason == .localNetworkDenied; conn.cancel(); c.resume(throwing: no ? NuzevaError(Self.needsAllow) : LinkTimeout(seconds: timeout, online: path?.status == .satisfied) as Error) } }
        }
        guard let m = conn.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { conn.cancel(); throw NuzevaError("The connection is not encrypted.") }
        var fp = ""
        sec_protocol_metadata_access_peer_certificate_chain(m.securityProtocolMetadata) { c in if fp.isEmpty { fp = NodeIdentity.fingerprint(sec_certificate_copy_ref(c).takeRetainedValue()) } }
        guard !fp.isEmpty else { conn.cancel(); throw NuzevaError("The other Mac showed no certificate.") }
        let k = Interfaces.kind(of: conn.currentPath)
        lock.withLock { [fp] in peer = fp; port = k }
    }
    public func close() { conn.cancel() }

    private func bytes(_ n: Int, timeout: Double) async throws -> Data {
        guard n > 0 else { return Data() }
        return try await withCheckedThrowingContinuation { c in
            let once = Once()
            conn.receive(minimumIncompleteLength: n, maximumLength: n) { d, _, _, e in
                once.run { if let d, d.count == n { c.resume(returning: d) } else { c.resume(throwing: NuzevaError(e?.localizedDescription ?? "The other Mac closed the connection.")) } }
            }
            if timeout > 0 { queue.asyncAfter(deadline: .now() + timeout) { [conn] in once.run { conn.cancel(); c.resume(throwing: NuzevaError("The other Mac stopped answering.")) } } }
        }
    }
    func receive(timeout: Double) async throws -> (WireHead, Data) {
        let n = try await bytes(4, timeout: timeout).reduce(0) { $0 << 8 | Int($1) }
        guard n > 1, n < 16_000_000 else { throw NuzevaError("The other Mac sent something unreadable.") }
        let h = try Coding.decoder.decode(WireHead.self, from: try await bytes(n, timeout: 60))
        guard h.size >= 0, h.size <= Self.maxBody else { throw NuzevaError("The other Mac sent a file part that is too large.") }
        return (h, try await bytes(h.size, timeout: 120))
    }
    func send(_ h: WireHead, _ body: Data) async throws {
        let head = try Coding.encoder.encode(h), n = head.count
        var d = Data([UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)]); d.append(head); d.append(body)
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            conn.send(content: d, completion: .contentProcessed { e in if let e { c.resume(throwing: NuzevaError("Sending failed: \(e.localizedDescription)")) } else { c.resume() } })
        }
    }
    /// One request at a time per connection.
    public func ask(_ m: LinkMessage, timeout: Double = 30) async throws -> LinkMessage {
        await gate.enter(); defer { gate.leave() }
        try await send(WireHead(op: m.op, args: m.args, ok: true, error: nil, size: m.body.count), m.body)
        let (h, body) = try await receive(timeout: timeout)
        guard h.ok else { throw NuzevaError(h.error ?? "The other Mac refused.") }
        return LinkMessage(h.op, h.args, body: body)
    }
}

final class Once: @unchecked Sendable { private let l = NSLock(); private var done = false; func run(_ f: () -> Void) { l.lock(); let go = !done; done = true; l.unlock(); if go { f() } } }

/// Runs one piece of work at a time. A caller that waited behind work which began after it asked does not run it again,
/// because that work already saw everything the caller wanted seen.
final class Turns: @unchecked Sendable {
    private let l = NSLock(), turn = NSLock(); private var begun = 0
    func share(_ f: () -> Void) {
        let asked = l.withLock { begun }
        turn.withLock { if l.withLock({ if begun > asked { return false }; begun += 1; return true }) { f() } }
    }
    func alone<T>(_ f: () throws -> T) rethrows -> T { try turn.withLock { l.withLock { begun += 1 }; return try f() } }
}

public final class AsyncGate: @unchecked Sendable {
    private let l = NSLock(); private var busy = false; private var line: [CheckedContinuation<Void, Never>] = []
    public init() {}
    public func enter() async { await withCheckedContinuation { c in l.lock(); if busy { line.append(c); l.unlock() } else { busy = true; l.unlock(); c.resume() } } }
    public func leave() { l.lock(); if line.isEmpty { busy = false; l.unlock() } else { let c = line.removeFirst(); l.unlock(); c.resume() } }
}
