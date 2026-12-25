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

/// Opens the data folder and vault, notices when a drive goes away, and keeps the last copy on the internal disk.
public final class DataStore: @unchecked Sendable {
    public let paths: AppPaths
    public private(set) var config: LocalConfig
    public private(set) var marker: StoreMarker
    public private(set) var vault: Vault
    public let desk: DeskStore
    public private(set) var state: StoreState = .ready
    public let device: String
    public let mirrors: Bool
    private let lock = NSRecursiveLock()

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
        self.paths = paths; self.config = config; self.device = device
        mirrors = config.data.path.hasPrefix("/Volumes/") || config.vault.path.hasPrefix("/Volumes/") || ProcessInfo.processInfo.environment["NUZEVA_MIRROR"] == "1"
        let mirror = paths.file("mirror")
        let known = SafeFile.load(StoreMarker.self, from: paths.file("marker.json"))
        let (data, vaultURL, why) = Self.locate(config, known: known)
        if let data, let vaultURL {
            marker = SafeFile.load(StoreMarker.self, from: data.appendingPathComponent("nuzeva-store.json")) ?? known ?? StoreMarker(storeID: ULID.make(), created: Date(), version: 1)
            try? SafeFile.save(marker, to: paths.file("marker.json"))
            vault = Vault(root: vaultURL, support: data, stampFile: paths.file("stamps.json"), device: device)
            desk = DeskStore(folder: data.appendingPathComponent("desk"), device: device)
        } else {
            marker = known ?? StoreMarker(storeID: "", created: Date(), version: 1)
            vault = Vault(root: mirror.appendingPathComponent("vault"), support: mirror, device: device)
            desk = DeskStore(folder: mirror.appendingPathComponent("desk"), device: device)
            desk.writable = false
            state = .readOnly(reason: why)
        }
    }

    private static func locate(_ c: LocalConfig, known: StoreMarker?) -> (URL?, URL?, String) {
        guard let data = c.data.resolve() else { return (nil, nil, "The drive \u{201C}\(c.data.volumeName)\u{201D} is not connected.") }
        guard let m = SafeFile.load(StoreMarker.self, from: data.appendingPathComponent("nuzeva-store.json")) else { return (nil, nil, "The data folder at \(data.path) is missing its Nuzeva marker.") }
        if let known, known.storeID != m.storeID { return (nil, nil, "The folder at \(data.path) belongs to a different Nuzeva store.") }
        guard let v = c.vault.resolve() else { return (nil, nil, c.vault.volumeUUID == c.data.volumeUUID ? "The vault folder is missing." : "The drive \u{201C}\(c.vault.volumeName)\u{201D} is not connected.") }
        return (data, v, "")
    }

    public var isReady: Bool { state == .ready }
    public var dataURL: URL { isReady ? (config.data.resolve() ?? URL(fileURLWithPath: config.data.path)) : paths.file("mirror") }

    /// Call every few seconds. Returns true when the drive came or went.
    public func checkDrive() -> Bool {
        lock.withLock {
            let (data, vaultURL, why) = Self.locate(config, known: SafeFile.load(StoreMarker.self, from: paths.file("marker.json")))
            if let data, let vaultURL {
                if state == .ready, vault.root.path == vaultURL.resolvingSymlinksInPath().standardizedFileURL.path { return false }
                vault = Vault(root: vaultURL, support: data, stampFile: paths.file("stamps.json"), device: device)
                desk.switchFolder(data.appendingPathComponent("desk")); desk.writable = true
                state = .ready
                return true
            }
            if state != .ready { return false }
            let mirror = paths.file("mirror")
            desk.writable = false
            vault = Vault(root: mirror.appendingPathComponent("vault"), support: mirror, device: device)
            desk.switchFolder(mirror.appendingPathComponent("desk"))
            state = .readOnly(reason: why)
            return true
        }
    }

    public func save(_ text: String, to rel: String, expected: String?, from who: String? = nil) throws -> SaveOutcome {
        try requireWritable()
        return try vault.save(Data(text.utf8), to: rel, expected: expected, from: who)
    }
    public func requireWritable() throws { if case .readOnly(let why) = state { throw NuzevaError("\(why) Nuzeva is showing the last copy and will not change anything until the drive is back.") } }

    /// Copies notes and desk data to the internal disk so they can still be read when the drive is away.
    public func refreshMirror(_ files: [String: FileStamp]) {
        guard mirrors, isReady else { return }
        let fm = FileManager.default, root = paths.file("mirror/vault"), manifest = paths.file("mirror/files.json")
        var have = SafeFile.load([String: String].self, from: manifest) ?? [:]
        let notes = files.filter { VaultRules.isNote($0.key) }
        if notes.isEmpty, !have.isEmpty { return }
        for (rel, s) in notes where have[rel] != s.sha { if let d = try? vault.read(rel), (try? SafeFile.write(d, to: root.appendingPathComponent(rel))) != nil { have[rel] = s.sha } }
        for rel in have.keys where notes[rel] == nil { try? fm.removeItem(at: root.appendingPathComponent(rel)); have[rel] = nil }
        try? SafeFile.save(have, to: manifest)
        for f in (try? fm.contentsOfDirectory(at: desk.folder, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" { if let d = try? Data(contentsOf: f) { try? SafeFile.write(d, to: paths.file("mirror/desk/\(f.lastPathComponent)")) } }
    }

    public func seedDesk() throws {
        if desk.all(Topic.self).isEmpty { try desk.put(StarterDesk.topics) }
        if desk.all(FeedSource.self).isEmpty { try desk.put(StarterDesk.feeds) }
        if desk.all(WatchSymbol.self).isEmpty { try desk.put(StarterDesk.watch) }
        if desk.all(Automation.self).isEmpty { try desk.put(StarterDesk.automations) }
        if desk.get(DeskPrefs.self, "main") == nil { try desk.put(DeskPrefs()) }
    }

    public func setWiki(_ url: URL?) throws { config.wiki = try url.map { try PlaceRef(url: $0) }; try SafeFile.save(config, to: Self.configFile(paths)) }
    public func setKeepAttachments(_ on: Bool) throws { config.keepAttachments = on; try SafeFile.save(config, to: Self.configFile(paths)) }

    /// Copies the data folder (and a vault inside it) elsewhere, checks every file, then switches. The old copy stays.
    public func move(to parent: URL, progress: (Double) -> Void = { _ in }) throws {
        try requireWritable()
        let fm = FileManager.default, from = dataURL
        let target = parent.appendingPathComponent("Nuzeva", isDirectory: true)
        guard !fm.fileExists(atPath: target.path) else { throw NuzevaError("\(target.path) already exists. Choose another place or rename that folder first.") }
        guard !(target.path + "/").hasPrefix(from.path + "/") else { throw NuzevaError("Choose a place outside the current data folder.") }
        let vaultInside = (vault.root.path + "/").hasPrefix(from.resolvingSymlinksInPath().path + "/")
        let files = try Self.listAll(from)
        let need = files.reduce(Int64(0)) { $0 + $1.size }
        if let free = VolumeInfo.of(parent)?.free, free < need + 200_000_000 { throw NuzevaError("There is not enough room there. \(Bytes.text(need)) is needed and \(Bytes.text(free)) is free.") }
        do {
            for (i, f) in files.enumerated() {
                let src = from.appendingPathComponent(f.rel), dst = target.appendingPathComponent(f.rel)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: dst)
                guard try Hash.file(src) == Hash.file(dst) else { throw NuzevaError("\(f.rel) did not copy correctly.") }
                progress(Double(i + 1) / Double(max(1, files.count)))
            }
            for f in Vault.paraFolders where vaultInside { try? fm.createDirectory(at: target.appendingPathComponent("Vault/\(f)"), withIntermediateDirectories: true) }
        } catch { try? fm.removeItem(at: target); throw error }
        try lock.withLock {
            var c = config
            c.data = try PlaceRef(url: target)
            if vaultInside { c.vault = try PlaceRef(url: target.appendingPathComponent(String(vault.root.path.dropFirst(from.resolvingSymlinksInPath().path.count + 1)))) }
            try SafeFile.save(c, to: Self.configFile(paths)); config = c
            vault = Vault(root: c.vault.resolve()!, support: target, stampFile: paths.file("stamps.json"), device: device)
            desk.switchFolder(target.appendingPathComponent("desk"))
        }
    }
    static func listAll(_ root: URL) throws -> [(rel: String, size: Int64)] {
        var failed: Error?
        guard let w = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.producesRelativePathURLs], errorHandler: { _, e in failed = e; return false }) else { return [] }
        var out: [(String, Int64)] = []
        while let u = w.nextObject() as? URL { let v = try u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]); if v.isRegularFile == true { out.append((u.relativePath, Int64(v.fileSize ?? 0))) } }
        if let failed { throw failed }
        return out
    }
}
