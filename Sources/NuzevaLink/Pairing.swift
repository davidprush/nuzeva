import Foundation
import CryptoKit
import NuzevaCore

/// The six digits another Mac types. Saved so a headless Primary shows the same code in every terminal and after a restart.
/// A code works once, and a wrong try replaces it.
public final class PairingDesk: @unchecked Sendable {
    public struct Code: Codable, Sendable, Equatable { public var digits: String, made: Date, expires: Date?
        public var isValid: Bool { expires.map { $0 > Date() } ?? true } }
    private let file: URL
    private let lock = NSLock()
    private var failures: [Date] = []
    private var busyUntil = Date.distantPast
    public init(_ paths: AppPaths) { file = paths.file("pairing.json") }

    public func current() -> Code? { lock.withLock { SafeFile.load(Code.self, from: file) }.flatMap { $0.isValid ? $0 : nil } }
    @discardableResult public func renew(ttl: TimeInterval?) -> Code {
        var g = SystemRandomNumberGenerator()
        let previous = lock.withLock { SafeFile.load(Code.self, from: file)?.digits }
        var digits = String(format: "%06d", Int.random(in: 0..<1_000_000, using: &g))
        // A replacement code must differ from the one it replaces, so a wrong try always changes the displayed code.
        while previous == digits {
            digits = String(format: "%06d", Int.random(in: 0..<1_000_000, using: &g))
        }
        let c = Code(digits: digits, made: Date(), expires: ttl.map { Date().addingTimeInterval($0) })
        lock.withLock { try? SafeFile.save(c, to: file, permissions: 0o600) }
        return c
    }
    public func close() { lock.withLock { try? FileManager.default.removeItem(at: file) } }

    /// One Mac pairs at a time.
    func begin() throws -> Code {
        guard let c = current() else { throw NuzevaError("No pairing code is open on that Mac. Show a code there first.") }
        try lock.withLock {
            failures.removeAll { $0 < Date().addingTimeInterval(-600) }
            if failures.count >= 5 { throw NuzevaError("Too many wrong codes. Wait ten minutes and try again.") }
            if busyUntil > Date() { throw NuzevaError("Another Mac is pairing right now. Try again in a moment.") }
            busyUntil = Date().addingTimeInterval(20)
        }
        return c
    }
    func finish(success: Bool) {
        let old = lock.withLock { () -> Code? in busyUntil = .distantPast; if !success { failures.append(Date()) }; return SafeFile.load(Code.self, from: file) }
        if success, old?.expires != nil { close() } else { renew(ttl: old?.expires.map { max(60, $0.timeIntervalSince(old!.made)) }) }
    }
    func release() { lock.withLock { busyUntil = .distantPast } }
}

/// Proves both Macs know the same six digits without sending them, one bit at a time, tied to both certificates.
/// Each side commits before the other reveals, so someone in the middle has about a one in a million chance and learns
/// too little to try again, because the code changes after a failure. This is the passkey method Bluetooth uses.
enum PairProof {
    static let rounds = 20
    static func bit(_ code: String, _ i: Int) -> Int { ((Int(code) ?? 0) >> i) & 1 }
    static func nonce() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString() }
    static func commit(side: String, client: String, server: String, round: Int, bit: Int, nonce: String) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: Data("nuzeva-pair-1|\(side)|\(client)|\(server)|\(round)|\(bit)".utf8), using: SymmetricKey(data: Data(nonce.utf8)))).base64EncodedString()
    }

    /// Client side. Throws when the digits differ or someone is in the middle.
    static func run(on ch: Channel, code: String, me: String) async throws {
        let server = ch.peerFingerprint
        for i in 0..<rounds {
            let b = bit(code, i), n = nonce()
            let theirs = try await ch.ask(LinkMessage("pair.commit", .object(["round": .number(Double(i)), "commit": .string(commit(side: "C", client: me, server: server, round: i, bit: b, nonce: n))])), timeout: 10).args["commit"]?.string ?? ""
            let r = try await ch.ask(LinkMessage("pair.reveal", .object(["nonce": .string(n)])), timeout: 10).args["nonce"]?.string ?? ""
            guard !theirs.isEmpty, theirs == commit(side: "S", client: me, server: server, round: i, bit: b, nonce: r) else { throw NuzevaError("The code did not match. Read the new code on the Primary and type that one.") }
        }
    }
    /// Server side, kept per connection.
    final class Session: @unchecked Sendable {
        let code: String, client: String, server: String
        var round = 0, theirs = "", mine = "", passed = false
        init(code: String, client: String, server: String) { self.code = code; self.client = client; self.server = server }
        func commit(_ a: JSON) throws -> JSON {
            guard a["round"]?.int == round, round < rounds, theirs.isEmpty, let c = a["commit"]?.string, !c.isEmpty else { throw NuzevaError("Pairing got out of step. Start again.") }
            theirs = c; mine = nonce()
            return .object(["commit": .string(PairProof.commit(side: "S", client: client, server: server, round: round, bit: bit(code, round), nonce: mine))])
        }
        func reveal(_ a: JSON) throws -> JSON {
            guard !theirs.isEmpty, let n = a["nonce"]?.string, theirs == PairProof.commit(side: "C", client: client, server: server, round: round, bit: bit(code, round), nonce: n) else { throw NuzevaError("The code did not match. Read the new code on the Primary and type that one.") }
            theirs = ""; round += 1; passed = round == rounds
            return .object(["nonce": .string(mine)])
        }
    }
}
