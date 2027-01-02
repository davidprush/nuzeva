import Foundation
import NuzevaCore

/// Settings that belong to this Mac only.
public struct LocalConfig: Codable, Sendable, Equatable {
    public var data: PlaceRef
    public var vault: PlaceRef
    public var wiki: PlaceRef?
    public var vaultAdopted: Bool
    public var keepAttachments = true
    public init(data: PlaceRef, vault: PlaceRef, wiki: PlaceRef? = nil, vaultAdopted: Bool) { self.data = data; self.vault = vault; self.wiki = wiki; self.vaultAdopted = vaultAdopted }
}

public struct StoreMarker: Codable, Sendable, Equatable { public var storeID: String, created: Date, version: Int }

public enum StoreState: Sendable, Equatable {
    case ready
    /// The drive is missing. Notes and desk data come from this Mac's last copy and cannot be changed.
    case readOnly(reason: String)
}

/// One consistent look at the store: which vault, whether it can be changed, and the settings that go with it. An operation takes one and
/// uses it to the end, so a drive that comes, goes or moves in the middle never mixes two places.
public struct StoreView: Sendable {
    public internal(set) var vault: Vault
    public internal(set) var state: StoreState
    public internal(set) var config: LocalConfig
    public let marker: StoreMarker
    let paths: AppPaths
    public var isReady: Bool { state == .ready }
    public var dataURL: URL { isReady ? (config.data.resolve() ?? URL(fileURLWithPath: config.data.path)) : paths.file("mirror") }
    public func requireWritable() throws { if case .readOnly(let why) = state { throw NuzevaError("\(why) Nuzeva is showing the last copy and will not change anything until the drive is back.") } }
}

/// Opens the data folder and vault, notices when a drive goes away, and keeps the last copy on the internal disk.
public final class DataStore: @unchecked Sendable {
    public let paths: AppPaths
    public let desk: DeskStore
    public let device: String
    public let mirrors: Bool
    /// Guards value and moving. Never held while a drive is searched or files are copied.
    private let lock = NSRecursiveLock()
    /// One drive check, and one mirror refresh, at a time.
    private let driveLock = NSLock(), mirrorLock = NSLock()
    private var value: StoreView, moving = false, detachFrozen = false

    public var view: StoreView { lock.withLock { value } }
    public var vault: Vault { view.vault }
    public var state: StoreState { view.state }
    public var config: LocalConfig { view.config }
    public var marker: StoreMarker { view.marker }

    public static func configFile(_ p: AppPaths) -> URL { p.file("store.json") }
    public static func exists(_ p: AppPaths) -> Bool { FileManager.default.fileExists(atPath: configFile(p).path) }

    /// Makes a new data folder. The vault is either a fresh one inside it or an existing folder that stays where it is.
    public static func create(paths: AppPaths, dataFolder: URL, adoptVault: URL? = nil, wiki: URL? = nil, device: String, starter: Bool = true) throws -> DataStore {
        try paths.ensure()
        let fm = FileManager.default
        try fm.createDirectory(at: dataFolder, withIntermediateDirectories: true)
        let markerURL = dataFolder.appendingPathComponent("nuzeva-store.json")
        if !fm.fileExists(atPath: markerURL.path) { try SafeFile.save(StoreMarker(storeID: ULID.make(), created: Date(), version: 1), to: markerURL) }
        let vaultURL = adoptVault ?? dataFolder.appendingPathComponent("Vault", isDirectory: true)
        if adoptVault == nil {
            let isNew = !fm.fileExists(atPath: vaultURL.path)
            try fm.createDirectory(at: vaultURL, withIntermediateDirectories: true)
            if isNew && starter { try Vault.createFresh(at: vaultURL) }
        }
        let config = LocalConfig(data: try PlaceRef(url: dataFolder), vault: try PlaceRef(url: vaultURL), wiki: try wiki.map { try PlaceRef(url: $0) }, vaultAdopted: adoptVault != nil)
        try SafeFile.save(config, to: configFile(paths))
        let store = try DataStore(paths: paths, device: device)
        if starter { try store.seedDesk() }
        return store
    }

    public init(paths: AppPaths, device: String) throws {
        guard let config = SafeFile.load(LocalConfig.self, from: Self.configFile(paths)) else { throw NuzevaError("Nuzeva has not been set up on this Mac yet.") }
        self.paths = paths; self.device = device
        mirrors = config.data.path.hasPrefix("/Volumes/") || config.vault.path.hasPrefix("/Volumes/") || ProcessInfo.processInfo.environment["NUZEVA_MIRROR"] == "1"
        let mirror = paths.file("mirror")
        let known = SafeFile.load(StoreMarker.self, from: paths.file("marker.json"))
        let (data, vaultURL, why) = Self.locate(config, known: known)
        if let data, let vaultURL {
            let marker = SafeFile.load(StoreMarker.self, from: data.appendingPathComponent("nuzeva-store.json")) ?? known ?? StoreMarker(storeID: ULID.make(), created: Date(), version: 1)
            try? SafeFile.save(marker, to: paths.file("marker.json"))
            value = StoreView(vault: Vault(root: vaultURL, support: data, stampFile: paths.file("stamps.json"), device: device), state: .ready, config: config, marker: marker, paths: paths)
            desk = DeskStore(folder: data.appendingPathComponent("desk"), device: device)
        } else {
            value = StoreView(vault: Vault(root: mirror.appendingPathComponent("vault"), support: mirror, device: device), state: .readOnly(reason: why), config: config, marker: known ?? StoreMarker(storeID: "", created: Date(), version: 1), paths: paths)
            desk = DeskStore(folder: mirror.appendingPathComponent("desk"), device: device)
            desk.writable = false
        }
        // Restore detach freeze across restarts whenever an interrupted detach journal is still pending.
        if Self.pendingDetachJournal(paths) != nil {
            detachFrozen = true
            value.vault.writable = false
            desk.writable = false
        }
    }

    private static func locate(_ c: LocalConfig, known: StoreMarker?) -> (URL?, URL?, String) {
        guard let data = c.data.resolve() else { return (nil, nil, "The drive \u{201C}\(c.data.volumeName)\u{201D} is not connected.") }
        guard let m = SafeFile.load(StoreMarker.self, from: data.appendingPathComponent("nuzeva-store.json")) else { return (nil, nil, "The data folder at \(data.path) is missing its Nuzeva marker.") }
        if let known, known.storeID != m.storeID { return (nil, nil, "The folder at \(data.path) belongs to a different Nuzeva store.") }
        guard let v = c.vault.resolve() else { return (nil, nil, c.vault.volumeUUID == c.data.volumeUUID ? "The vault folder is missing." : "The drive \u{201C}\(c.vault.volumeName)\u{201D} is not connected.") }
        return (data, v, "")
    }

    public var isReady: Bool { view.isReady }
    public var dataURL: URL { view.dataURL }

    /// Call every few seconds. Returns true when the drive came or went. The drive is looked for without holding the lock the rest of
    /// the app reads through, and the answer counts only if nothing else changed the store meanwhile.
    public func checkDrive() -> Bool {
        driveLock.withLock {
            while true {
                let seen = view
                let (data, vaultURL, why) = Self.locate(seen.config, known: SafeFile.load(StoreMarker.self, from: paths.file("marker.json")))
                var next = seen; let folder: URL
                if let data, let vaultURL {
                    if seen.isReady, seen.vault.root.path == vaultURL.resolvingSymlinksInPath().standardizedFileURL.path { return false }
                    next.vault = Vault(root: vaultURL, support: data, stampFile: paths.file("stamps.json"), device: device)
                    next.state = .ready; folder = data.appendingPathComponent("desk")
                } else {
                    if !seen.isReady { return false }
                    let mirror = paths.file("mirror")
                    next.vault = Vault(root: mirror.appendingPathComponent("vault"), support: mirror, device: device)
                    next.state = .readOnly(reason: why); folder = mirror.appendingPathComponent("desk")
                }
                let done = lock.withLock { () -> Bool in
                    guard value.vault === seen.vault, value.config == seen.config else { return false }
                    next.vault.writable = !detachFrozen; value = next; desk.switchFolder(folder, writable: detachFrozen ? false : next.isReady)
                    return true
                }
                if done { return true }
            }
        }
    }

    public func save(_ text: String, to rel: String, expected: String?, from who: String? = nil) throws -> SaveOutcome {
        try requireWritable()
        let v = view
        return try v.vault.save(Data(text.utf8), to: rel, expected: expected, from: who)
    }

    /// Executes body under the store lock only when the store is ready and not detach-frozen,
    /// making the freeze check and the file write atomic with respect to setDetachFrozen.
    @discardableResult
    public func performIfWritable<T>(_ body: (URL) throws -> T) rethrows -> T? {
        try lock.withLock {
            guard value.isReady, !detachFrozen else { return nil }
            return try body(value.dataURL)
        }
    }

    public func requireWritable() throws {
        if lock.withLock({ detachFrozen }) {
            throw NuzevaError("Detach is in progress. Writes are paused until verification finishes.")
        }
        try view.requireWritable()
    }
    /// Freezes or unfreezes local vault and SecondBrain desk writes during detach verification and finalization.
    public func setDetachFrozen(_ frozen: Bool) {
        lock.withLock {
            detachFrozen = frozen
            value.vault.writable = !frozen
            desk.writable = frozen ? false : value.isReady
        }
    }
    public var isDetachFrozen: Bool { lock.withLock { detachFrozen } }

    /// Copies notes and desk data to the internal disk so they can still be read when the drive is away.
    public func refreshMirror(_ files: [String: FileStamp]) {
        let v = view
        guard mirrors, v.isReady, !isDetachFrozen, mirrorLock.try() else { return }
        defer { mirrorLock.unlock() }
        let fm = FileManager.default, root = paths.file("mirror/vault"), manifest = paths.file("mirror/files.json")
        var have = SafeFile.load([String: String].self, from: manifest) ?? [:]
        let notes = files.filter { VaultRules.isNote($0.key) }
        if notes.isEmpty, !have.isEmpty { return }
        for (rel, s) in notes where have[rel] != s.sha { if let d = try? v.vault.read(rel), (try? SafeFile.write(d, to: root.appendingPathComponent(rel))) != nil { have[rel] = s.sha } }
        for rel in have.keys where notes[rel] == nil { try? fm.removeItem(at: root.appendingPathComponent(rel)); have[rel] = nil }
        try? SafeFile.save(have, to: manifest)
        for f in (try? fm.contentsOfDirectory(at: v.dataURL.appendingPathComponent("desk"), includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" { if let d = try? Data(contentsOf: f) { try? SafeFile.write(d, to: paths.file("mirror/desk/\(f.lastPathComponent)")) } }
    }

    public func seedDesk() throws {
        if desk.all(Topic.self).isEmpty { try desk.put(StarterDesk.topics) }
        if desk.all(FeedSource.self).isEmpty { try desk.put(StarterDesk.feeds) }
        if desk.all(WatchSymbol.self).isEmpty { try desk.put(StarterDesk.watch) }
        if desk.all(Automation.self).isEmpty { try desk.put(StarterDesk.automations) }
        if desk.get(DeskPrefs.self, "main") == nil { try desk.put(DeskPrefs()) }
    }

    public func setWiki(_ url: URL?) throws { let ref = try url.map { try PlaceRef(url: $0) }; try change { $0.wiki = ref } }
    public func setKeepAttachments(_ on: Bool) throws { try change { $0.keepAttachments = on } }
    /// Settings change only once they are saved.
    private func change(_ f: (inout LocalConfig) -> Void) throws {
        try lock.withLock { var c = value.config; f(&c); try SafeFile.save(c, to: Self.configFile(paths)); value.config = c }
    }

    /// Copies the data folder (and a vault inside it) elsewhere, checks every file, then switches. The old copy stays.
    public func move(to parent: URL, progress: (Double) -> Void = { _ in }) throws {
        try lock.withLock { guard !moving else { throw NuzevaError("The data folder is already being moved.") }; moving = true }
        defer { lock.withLock { moving = false } }
        let at = view; try at.requireWritable()
        let fm = FileManager.default, from = at.dataURL
        let target = parent.appendingPathComponent("Nuzeva", isDirectory: true)
        guard !fm.fileExists(atPath: target.path) else { throw NuzevaError("\(target.path) already exists. Choose another place or rename that folder first.") }
        guard !(target.path + "/").hasPrefix(from.path + "/") else { throw NuzevaError("Choose a place outside the current data folder.") }
        let vaultInside = (at.vault.root.path + "/").hasPrefix(from.resolvingSymlinksInPath().path + "/")
        let files = try Self.listAll(from)
        let need = files.values.reduce(Int64(0)) { $0 + $1.size }
        if let free = VolumeInfo.of(parent)?.free, free < need + 200_000_000 { throw NuzevaError("There is not enough room there. \(Bytes.text(need)) is needed and \(Bytes.text(free)) is free.") }
        // Notes can be saved while the copy runs. Later passes bring only what changed since the pass before, until nothing did.
        var copied: [String: Listed] = [:]
        do {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            var again = try Self.carry(from, target, &copied, progress: progress), n = 1
            while again, n < 6 { again = try Self.carry(from, target, &copied); n += 1 }
            for f in Vault.paraFolders where vaultInside { try? fm.createDirectory(at: target.appendingPathComponent("Vault/\(f)"), withIntermediateDirectories: true) }
        } catch { try? fm.removeItem(at: target); throw error }
        let home = try PlaceRef(url: target)
        let inside = vaultInside ? try PlaceRef(url: target.appendingPathComponent(String(at.vault.root.path.dropFirst(from.resolvingSymlinksInPath().path.count + 1)))) : nil
        do { try lock.withLock {
            // The drive may have gone away, or come back elsewhere, during the copy.
            guard value.isReady, value.vault === at.vault else { throw NuzevaError("The data drive changed during the copy, so the data folder was not moved.") }
            var next = value
            next.config.data = home; if let inside { next.config.vault = inside }
            guard let root = next.config.vault.resolve() else { throw NuzevaError("The new vault folder could not be opened, so the data folder was not moved.") }
            next.vault = Vault(root: root, support: target, stampFile: paths.file("stamps.json"), device: device)
            try desk.carry(to: target.appendingPathComponent("desk")) { try SafeFile.save(next.config, to: Self.configFile(paths)) }
            value = next
        } } catch { try? fm.removeItem(at: target); throw error }
        // A save that began before the switch may have ended after it, in the old place.
        _ = try? Self.carry(from, target, &copied, late: true)
    }
    struct Listed: Equatable { var size: Int64, modified: Date }
    /// Brings to the new folder what differs from the last pass. Returns true when something did. In the late pass a file that was already
    /// changed in the new place stays as it is there, and desk records are left out because they moved with the switch.
    private static func carry(_ from: URL, _ to: URL, _ known: inout [String: Listed], late: Bool = false, progress: (Double) -> Void = { _ in }) throws -> Bool {
        let fm = FileManager.default, now = try listAll(from).filter { !late || !$0.key.hasPrefix("desk/") }
        let new = now.filter { known[$0.key] != $0.value }.keys.sorted(), gone = known.keys.filter { now[$0] == nil && !(late && $0.hasPrefix("desk/")) }
        func untouched(_ rel: String) -> Bool { !late || listed(to.appendingPathComponent(rel)) == known[rel] }
        for (i, rel) in new.enumerated() where untouched(rel) {
            let src = from.appendingPathComponent(rel), dst = to.appendingPathComponent(rel)
            do {
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.copyItem(at: src, to: dst)
                guard try Hash.file(src) == Hash.file(dst) else { throw NuzevaError("\(rel) did not copy correctly.") }
                known[rel] = now[rel]
            } catch {
                // Saved again or deleted during its own copy: the next pass takes it.
                guard listed(src) != now[rel] else { throw error }
                known[rel] = nil; try? fm.removeItem(at: dst)
            }
            progress(Double(i + 1) / Double(new.count))
        }
        for rel in gone where untouched(rel) { try? fm.removeItem(at: to.appendingPathComponent(rel)); known[rel] = nil }
        return !new.isEmpty || !gone.isEmpty
    }
    private static func listed(_ u: URL) -> Listed? {
        guard let v = try? URL(fileURLWithPath: u.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
        return Listed(size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate ?? .distantPast)
    }
    static func listAll(_ root: URL) throws -> [String: Listed] {
        var failed: Error?
        guard let w = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey], options: [.producesRelativePathURLs], errorHandler: { u, e in if FileManager.default.fileExists(atPath: u.path) { failed = e; return false }; return true }) else { return [:] }
        var out: [String: Listed] = [:]
        while let u = w.nextObject() as? URL {
            // A half-written neighbour that SafeFile is about to swap in.
            if u.lastPathComponent.hasPrefix(".nz-") { continue }
            do {
                let v = try u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
                if v.isRegularFile == true { out[u.relativePath] = Listed(size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate ?? .distantPast) }
            } catch { if FileManager.default.fileExists(atPath: u.path) { throw error } }
        }
        if let failed { throw failed }
        return out
    }
}
