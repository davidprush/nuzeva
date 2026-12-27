import Foundation
import NuzevaCore

public struct Device: Codable, Sendable, Identifiable, Equatable {
    public var id: String, info: MacInfo, fingerprint: String, addresses: [String], port: UInt16
    public var joined: Date, lastSeen: Date?, link: LinkKind?, notes: Int, waiting: Int, headless: Bool
    public init(id: String, info: MacInfo, fingerprint: String, addresses: [String], port: UInt16, joined: Date = Date(), headless: Bool = false) {
        self.id = id; self.info = info; self.fingerprint = fingerprint; self.addresses = addresses; self.port = port; self.joined = joined; notes = 0; waiting = 0; self.headless = headless
    }
    public var isOnline: Bool { lastSeen.map { Date().timeIntervalSince($0) < 25 } ?? false }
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
            if let own { if let i = mine.devices.firstIndex(where: { $0.id == me }) { mine.devices[i].addresses = own.addresses; mine.devices[i].info = own.info; mine.devices[i].port = own.port } }
        }
    }
}
