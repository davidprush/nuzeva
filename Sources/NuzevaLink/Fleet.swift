import Foundation
import NuzevaCore

public struct Device: Codable, Sendable, Identifiable, Equatable {
    public var id: String, info: MacInfo, fingerprint: String, addresses: [String], port: UInt16
    public var joined: Date, lastSeen: Date?, link: LinkKind?, notes: Int, waiting: Int, headless: Bool
    public var holdsVault: Bool
    public var fileCount: Int
    public var vaultBytes: Int64
    public var deskBytes: Int64
    public var vaultDigest: String
    public var deskDigest: String

    public init(id: String, info: MacInfo, fingerprint: String, addresses: [String], port: UInt16, joined: Date = Date(), headless: Bool = false) {
        self.id = id; self.info = info; self.fingerprint = fingerprint; self.addresses = addresses; self.port = port; self.joined = joined; notes = 0; waiting = 0; self.headless = headless
        self.holdsVault = true; self.fileCount = 0; self.vaultBytes = 0; self.deskBytes = 0; self.vaultDigest = ""; self.deskDigest = ""
    }

    enum CodingKeys: String, CodingKey {
        case id, info, fingerprint, addresses, port, joined, lastSeen, link, notes, waiting, headless
        case holdsVault, fileCount, vaultBytes, deskBytes, vaultDigest, deskDigest
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        info = try c.decode(MacInfo.self, forKey: .info)
        fingerprint = try c.decode(String.self, forKey: .fingerprint)
        addresses = try c.decode([String].self, forKey: .addresses)
        port = try c.decode(UInt16.self, forKey: .port)
        joined = try c.decode(Date.self, forKey: .joined)
        lastSeen = try c.decodeIfPresent(Date.self, forKey: .lastSeen)
        link = try c.decodeIfPresent(LinkKind.self, forKey: .link)
        notes = try c.decodeIfPresent(Int.self, forKey: .notes) ?? 0
        waiting = try c.decodeIfPresent(Int.self, forKey: .waiting) ?? 0
        headless = try c.decodeIfPresent(Bool.self, forKey: .headless) ?? false
        holdsVault = try c.decodeIfPresent(Bool.self, forKey: .holdsVault) ?? true
        fileCount = try c.decodeIfPresent(Int.self, forKey: .fileCount) ?? 0
        vaultBytes = try c.decodeIfPresent(Int64.self, forKey: .vaultBytes) ?? 0
        deskBytes = try c.decodeIfPresent(Int64.self, forKey: .deskBytes) ?? 0
        vaultDigest = try c.decodeIfPresent(String.self, forKey: .vaultDigest) ?? ""
        deskDigest = try c.decodeIfPresent(String.self, forKey: .deskDigest) ?? ""
    }

    public var isOnline: Bool { lastSeen.map { Date().timeIntervalSince($0) < 25 } ?? false }
    public var totalBytes: Int64 { vaultBytes + deskBytes }
    public var preferredAddress: String { Interfaces.preferredHost(from: addresses) ?? "" }
}

/// Which Macs belong together and which one is Primary. The highest epoch wins, so two Macs never both stay Primary.
public struct Fleet: Codable, Sendable, Equatable {
    public var epoch: Int, primaryID: String, devices: [Device]
    /// The last epoch at which a Mac took over without copying from the old Primary first.
    public var forcedEpoch: Int
    public init(me: Device) { epoch = 1; primaryID = me.id; devices = [me]; forcedEpoch = 0 }
    public var primary: Device? { devices.first { $0.id == primaryID } }
    public func beats(_ o: Fleet) -> Bool { epoch != o.epoch ? epoch > o.epoch : primaryID < o.primaryID }
}

public final class FleetStore: @unchecked Sendable {
    private let file: URL, lock = NSRecursiveLock()
    private var value: Fleet, changed: (@Sendable () -> Void)?
    public let me: String
    public var onChange: (@Sendable () -> Void)? { get { lock.withLock { changed } } set { lock.withLock { changed = newValue } } }
    public init(_ paths: AppPaths, me: Device) {
        file = paths.file("fleet.json"); self.me = me.id
        value = SafeFile.load(Fleet.self, from: file) ?? Fleet(me: me)
        if let i = value.devices.firstIndex(where: { $0.id == me.id }) {
            value.devices[i].info = me.info; value.devices[i].addresses = me.addresses; value.devices[i].port = me.port; value.devices[i].fingerprint = me.fingerprint; value.devices[i].headless = me.headless
        } else { value = Fleet(me: me) }
        try? SafeFile.save(value, to: file, permissions: 0o600)
    }
    public var fleet: Fleet { lock.withLock { value } }
    public var isPrimary: Bool { fleet.primaryID == me }
    public func edit(_ f: (inout Fleet) -> Void) {
        let changed = lock.withLock { () -> Bool in
            let before = value; f(&value)
            guard before != value else { return false }
            try? SafeFile.save(value, to: file, permissions: 0o600); return true
        }
        if changed { onChange?() }
    }
    public func device(fingerprint: String) -> Device? { fleet.devices.first { $0.fingerprint == fingerprint } }
    /// Takes the Primary's list but keeps this Mac's own entry correct.
    public func adopt(_ f: Fleet) {
        edit { mine in
            let own = mine.devices.first { $0.id == me }
            mine = f
            if let own {
                if let i = mine.devices.firstIndex(where: { $0.id == me }) {
                    mine.devices[i].addresses = own.addresses
                    mine.devices[i].info = own.info
                    mine.devices[i].port = own.port
                    mine.devices[i].holdsVault = own.holdsVault
                    if own.notes > 0 && mine.devices[i].notes == 0 { mine.devices[i].notes = own.notes }
                    if own.totalBytes > 0 && mine.devices[i].totalBytes == 0 {
                        mine.devices[i].fileCount = own.fileCount
                        mine.devices[i].vaultBytes = own.vaultBytes
                        mine.devices[i].deskBytes = own.deskBytes
                        mine.devices[i].vaultDigest = own.vaultDigest
                        mine.devices[i].deskDigest = own.deskDigest
                    }
                }
            }
        }
    }
}
