import Foundation
import CryptoKit
import Security
import NuzevaCore

/// This Mac's own certificate. Kept in a private file (mode 600) so macOS never asks for a keychain password.
public struct NodeIdentity: @unchecked Sendable {
    public let id: String
    public let certificate: SecCertificate
    public let secIdentity: sec_identity_t
    public let fingerprint: String

    private struct Stored: Codable { var id: String, key: Data, cert: Data }

    public static func loadOrCreate(_ paths: AppPaths) throws -> NodeIdentity {
        try paths.ensure()
        let file = paths.file("identity.json")
        if let s = SafeFile.load(Stored.self, from: file) { return try NodeIdentity(id: s.id, key: P256.Signing.PrivateKey(rawRepresentation: s.key), cert: s.cert) }
        let key = P256.Signing.PrivateKey(), id = ULID.make()
        let cert = try selfSigned(key: key, name: "Nuzeva \(id)")
        try SafeFile.save(Stored(id: id, key: key.rawRepresentation, cert: cert), to: file, permissions: 0o600)
        return try NodeIdentity(id: id, key: key, cert: cert)
    }

    init(id: String, key: P256.Signing.PrivateKey, cert: Data) throws {
        self.id = id
        guard let c = SecCertificateCreateWithData(nil, cert as CFData) else { throw NuzevaError("This Mac's link certificate could not be read.") }
        let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrKeySizeInBits: 256]
        guard let k = SecKeyCreateWithData(key.x963Representation as CFData, attrs as CFDictionary, nil), let i = SecIdentityCreate(nil, c, k), let s = sec_identity_create(i) else { throw NuzevaError("This Mac's link key could not be opened.") }
        certificate = c; secIdentity = s
        fingerprint = Self.fingerprint(c)
    }
    public static func fingerprint(_ c: SecCertificate) -> String { Hash.sha256(SecCertificateCopyData(c) as Data) }
    /// Short groups that a person can compare.
    public static func pretty(_ fp: String) -> String { stride(from: 0, to: min(fp.count, 32), by: 4).map { i in String(fp.dropFirst(i).prefix(4)).uppercased() }.joined(separator: " ") }

    // A minimal X.509 v3 certificate in DER.
    private static func der(_ tag: UInt8, _ body: Data) -> Data {
        var d = Data([tag])
        if body.count < 128 { d.append(UInt8(body.count)) } else { var n = body.count, b: [UInt8] = []; while n > 0 { b.insert(UInt8(n & 255), at: 0); n >>= 8 }; d.append(0x80 | UInt8(b.count)); d.append(contentsOf: b) }
        return d + body
    }
    private static func seq(_ parts: Data...) -> Data { der(0x30, parts.reduce(Data(), +)) }
    static func selfSigned(key: P256.Signing.PrivateKey, name: String) throws -> Data {
        let ecdsa = seq(Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        let cn = seq(der(0x31, seq(Data([0x06, 0x03, 0x55, 0x04, 0x03]), der(0x0C, Data(name.utf8)))))
        func time(_ d: Date) -> Data { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyyMMddHHmmss'Z'"; return der(0x18, Data(f.string(from: d).utf8)) }
        var serial = Data((0..<16).map { _ in UInt8.random(in: 0...255) }); serial[0] = (serial[0] & 0x7F) | 0x40
        let tbs = seq(der(0xA0, der(0x02, Data([2]))), der(0x02, serial), ecdsa, cn, seq(time(Date().addingTimeInterval(-86400)), time(Date().addingTimeInterval(86400 * 365 * 20))), cn, key.publicKey.derRepresentation)
        let sig = try key.signature(for: tbs).derRepresentation
        return seq(tbs, ecdsa, der(0x03, Data([0]) + sig))
    }
}
