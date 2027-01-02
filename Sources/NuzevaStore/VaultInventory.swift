import Foundation
import NuzevaCore

/// One vault file's hash and size, used when verifying that remaining Macs hold a complete copy.
public struct VaultFileEntry: Codable, Sendable, Equatable {
    public var sha: String
    public var size: Int64
    public init(sha: String, size: Int64) { self.sha = sha; self.size = size }
}

/// Complete snapshot of the vault and SecondBrain desk data held by one Mac.
public struct VaultInventory: Codable, Sendable, Equatable {
    public var noteCount: Int
    public var fileCount: Int
    public var vaultBytes: Int64
    public var deskBytes: Int64
    public var deskRecordCount: Int
    public var filesDigest: String
    public var deskDigest: String
    public var deskContentDigest: String
    public var files: [String: VaultFileEntry]
    public var vaultWasAdopted: Bool
    public var wikiPath: String?

    public var totalBytes: Int64 { vaultBytes + deskBytes }

    enum CodingKeys: String, CodingKey {
        case noteCount, fileCount, vaultBytes, deskBytes, deskRecordCount
        case filesDigest, deskDigest, deskContentDigest, files, vaultWasAdopted, wikiPath
    }

    public init(
        noteCount: Int = 0,
        fileCount: Int = 0,
        vaultBytes: Int64 = 0,
        deskBytes: Int64 = 0,
        deskRecordCount: Int = 0,
        filesDigest: String = "",
        deskDigest: String = "",
        deskContentDigest: String = "",
        files: [String: VaultFileEntry] = [:],
        vaultWasAdopted: Bool = false,
        wikiPath: String? = nil
    ) {
        self.noteCount = noteCount
        self.fileCount = fileCount
        self.vaultBytes = vaultBytes
        self.deskBytes = deskBytes
        self.deskRecordCount = deskRecordCount
        self.filesDigest = filesDigest
        self.deskDigest = deskDigest
        self.deskContentDigest = deskContentDigest.isEmpty ? deskDigest : deskContentDigest
        self.files = files
        self.vaultWasAdopted = vaultWasAdopted
        self.wikiPath = wikiPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        noteCount = try c.decodeIfPresent(Int.self, forKey: .noteCount) ?? 0
        fileCount = try c.decodeIfPresent(Int.self, forKey: .fileCount) ?? 0
        vaultBytes = try c.decodeIfPresent(Int64.self, forKey: .vaultBytes) ?? 0
        deskBytes = try c.decodeIfPresent(Int64.self, forKey: .deskBytes) ?? 0
        deskRecordCount = try c.decodeIfPresent(Int.self, forKey: .deskRecordCount) ?? 0
        filesDigest = try c.decodeIfPresent(String.self, forKey: .filesDigest) ?? ""
        deskDigest = try c.decodeIfPresent(String.self, forKey: .deskDigest) ?? ""
        deskContentDigest = try c.decodeIfPresent(String.self, forKey: .deskContentDigest) ?? deskDigest
        files = try c.decodeIfPresent([String: VaultFileEntry].self, forKey: .files) ?? [:]
        vaultWasAdopted = try c.decodeIfPresent(Bool.self, forKey: .vaultWasAdopted) ?? false
        wikiPath = try c.decodeIfPresent(String.self, forKey: .wikiPath)
    }
}

/// Describes exactly which local folders will move and which will stay put during a self-detach.
public struct DetachMovePlan: Sendable, Equatable {
    public var dataPath: String
    public var vaultPath: String
    public var vaultIsAdopted: Bool
    public var adoptedVaultWillMove: Bool
    public var mirrorPath: String?
    public var wikiPath: String?

    public init(
        dataPath: String,
        vaultPath: String,
        vaultIsAdopted: Bool,
        adoptedVaultWillMove: Bool = false,
        mirrorPath: String? = nil,
        wikiPath: String? = nil
    ) {
        self.dataPath = dataPath
        self.vaultPath = vaultPath
        self.vaultIsAdopted = vaultIsAdopted
        self.adoptedVaultWillMove = adoptedVaultWillMove
        self.mirrorPath = mirrorPath
        self.wikiPath = wikiPath
    }

    public var foldersToMove: [(label: String, path: String)] {
        var out: [(String, String)] = [("Data folder", dataPath)]
        if vaultIsAdopted && adoptedVaultWillMove {
            out.append(("Adopted vault", vaultPath))
        }
        if let mirrorPath {
            out.append(("Internal mirror copy", mirrorPath))
        }
        return out
    }

    public var foldersStayingPut: [(label: String, path: String)] {
        var out: [(String, String)] = []
        if vaultIsAdopted && !adoptedVaultWillMove {
            out.append(("Adopted vault (kept in place)", vaultPath))
        }
        if let wikiPath {
            out.append(("Offline Wikipedia library (stays put)", wikiPath))
        }
        return out
    }
}

/// One planned folder move recorded in the detach journal so an interrupted detach can be resumed or rolled back.
public enum DetachStepState: String, Codable, Sendable, Equatable {
    case pending
    case moving
    case moved
}

public struct DetachJournalStep: Codable, Sendable, Equatable {
    public var kind: String
    public var sourcePath: String
    public var destinationPath: String
    public var moved: Bool
    public var state: DetachStepState
    public init(kind: String, sourcePath: String, destinationPath: String, moved: Bool = false, state: DetachStepState? = nil) {
        self.kind = kind
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        let resolved = state ?? (moved ? .moved : .pending)
        self.state = resolved
        self.moved = resolved == .moved
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        sourcePath = try c.decode(String.self, forKey: .sourcePath)
        destinationPath = try c.decode(String.self, forKey: .destinationPath)
        let decodedMoved = try c.decodeIfPresent(Bool.self, forKey: .moved) ?? false
        let decodedState = try c.decodeIfPresent(DetachStepState.self, forKey: .state) ?? (decodedMoved ? .moved : .pending)
        state = decodedState
        moved = decodedState == .moved || decodedMoved
    }
}

/// Persistent journal saved while moving local folders during detach, enabling safe resume or rollback after interruption.
public struct DetachJournal: Codable, Sendable, Equatable {
    public var startedAt: Date
    public var deviceID: String
    public var holdingFolderPath: String
    public var originalDataPath: String
    public var originalVaultPath: String
    public var vaultWasAdopted: Bool
    public var verifiedPeerIDs: [String]
    public var noteCount: Int
    public var fileCount: Int
    public var totalBytes: Int64
    public var filesDigest: String
    public var deskDigest: String
    public var deskContentDigest: String
    public var steps: [DetachJournalStep]
    public var preDetachFleetData: Data?
    public var wasPrimary: Bool
    public var rollbackToken: String?

    public var movedCount: Int { steps.filter { $0.moved || $0.state == .moved }.count }
    public var remainingCount: Int { steps.count - movedCount }

    public init(
        startedAt: Date,
        deviceID: String,
        holdingFolderPath: String,
        originalDataPath: String,
        originalVaultPath: String,
        vaultWasAdopted: Bool,
        verifiedPeerIDs: [String],
        noteCount: Int,
        fileCount: Int,
        totalBytes: Int64,
        filesDigest: String,
        deskDigest: String,
        deskContentDigest: String,
        steps: [DetachJournalStep],
        preDetachFleetData: Data? = nil,
        wasPrimary: Bool = false,
        rollbackToken: String? = nil
    ) {
        self.startedAt = startedAt
        self.deviceID = deviceID
        self.holdingFolderPath = holdingFolderPath
        self.originalDataPath = originalDataPath
        self.originalVaultPath = originalVaultPath
        self.vaultWasAdopted = vaultWasAdopted
        self.verifiedPeerIDs = verifiedPeerIDs
        self.noteCount = noteCount
        self.fileCount = fileCount
        self.totalBytes = totalBytes
        self.filesDigest = filesDigest
        self.deskDigest = deskDigest
        self.deskContentDigest = deskContentDigest
        self.steps = steps
        self.preDetachFleetData = preDetachFleetData
        self.wasPrimary = wasPrimary
        self.rollbackToken = rollbackToken
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        holdingFolderPath = try c.decode(String.self, forKey: .holdingFolderPath)
        originalDataPath = try c.decode(String.self, forKey: .originalDataPath)
        originalVaultPath = try c.decode(String.self, forKey: .originalVaultPath)
        vaultWasAdopted = try c.decode(Bool.self, forKey: .vaultWasAdopted)
        verifiedPeerIDs = try c.decode([String].self, forKey: .verifiedPeerIDs)
        noteCount = try c.decode(Int.self, forKey: .noteCount)
        fileCount = try c.decode(Int.self, forKey: .fileCount)
        totalBytes = try c.decode(Int64.self, forKey: .totalBytes)
        filesDigest = try c.decode(String.self, forKey: .filesDigest)
        deskDigest = try c.decode(String.self, forKey: .deskDigest)
        deskContentDigest = try c.decode(String.self, forKey: .deskContentDigest)
        steps = try c.decode([DetachJournalStep].self, forKey: .steps)
        preDetachFleetData = try c.decodeIfPresent(Data.self, forKey: .preDetachFleetData)
        wasPrimary = try c.decodeIfPresent(Bool.self, forKey: .wasPrimary) ?? false
        rollbackToken = try c.decodeIfPresent(String.self, forKey: .rollbackToken)
    }
}

/// Machine-readable proof written inside the holding folder after a verified detach.
public struct DetachReceipt: Codable, Sendable, Equatable {
    public var detachedAt: Date
    public var deviceID: String
    public var originalDataPath: String
    public var originalVaultPath: String
    public var vaultWasAdopted: Bool
    public var movedAdoptedVault: Bool
    public var verifiedPeerIDs: [String]
    public var noteCount: Int
    public var fileCount: Int
    public var totalBytes: Int64
    public var filesDigest: String
    public var deskDigest: String
    public var deskContentDigest: String
}

public extension DataStore {
    static func detachJournalFile(_ paths: AppPaths) -> URL { paths.file("detach-journal.json") }
    static func pendingDetachJournal(_ paths: AppPaths) -> DetachJournal? {
        SafeFile.load(DetachJournal.self, from: detachJournalFile(paths))
    }

    /// Durably records the server-issued CSPRNG rollback token in the active pending detach journal.
    static func saveDetachJournalRollbackToken(paths: AppPaths, token: String) throws {
        guard !token.isEmpty else { return }
        let journalFile = detachJournalFile(paths)
        guard var journal = SafeFile.load(DetachJournal.self, from: journalFile) else { return }
        journal.rollbackToken = token
        try SafeFile.saveDurable(journal, to: journalFile, permissions: 0o600)
    }

    /// Computes which local folders will move and which stay in place for a self-detach.
    func detachMovePlan(moveAdoptedVault: Bool = false) -> DetachMovePlan {
        let v = view
        let fm = FileManager.default
        let dataDir = v.dataURL.resolvingSymlinksInPath().standardizedFileURL
        let vaultDir = v.vault.root.resolvingSymlinksInPath().standardizedFileURL
        let vaultInsideData = vaultDir.path == dataDir.path || vaultDir.path.hasPrefix(dataDir.path + "/")
        let isAdoptedExternal = v.config.vaultAdopted && !vaultInsideData
        let mirrorURL = paths.file("mirror")
        let mirrorPath = fm.fileExists(atPath: mirrorURL.path) ? mirrorURL.path : nil
        let wikiPath = v.config.wiki?.resolve()?.path ?? v.config.wiki?.path
        return DetachMovePlan(
            dataPath: dataDir.path,
            vaultPath: vaultDir.path,
            vaultIsAdopted: isAdoptedExternal,
            adoptedVaultWillMove: isAdoptedExternal && moveAdoptedVault,
            mirrorPath: mirrorPath,
            wikiPath: wikiPath
        )
    }

    /// Counts notes, vault bytes, and SecondBrain desk data bytes on this Mac.
    /// Pass `includeFiles: true` to include every file's SHA-256 and byte size.
    /// Pass `freshHashes: true` for detach verification so every file's SHA-256 is recomputed fresh from disk.
    func inventory(includeFiles: Bool = false, freshHashes: Bool = false) throws -> VaultInventory {
        let v = view
        let scanned = try v.vault.scan(fresh: freshHashes)
        var notes = 0
        var vBytes: Int64 = 0
        var map: [String: VaultFileEntry] = [:]
        if includeFiles { map.reserveCapacity(scanned.count) }
        for (path, stamp) in scanned {
            if VaultRules.isNote(path) { notes += 1 }
            vBytes += stamp.size
            if includeFiles { map[path] = VaultFileEntry(sha: stamp.sha, size: stamp.size) }
        }
        let dBytes = Self.directoryBytes(desk.folder)
        let liveDesk = desk.everything().filter { !$0.deleted }.count
        let wikiPath = v.config.wiki?.resolve()?.path ?? v.config.wiki?.path
        return VaultInventory(
            noteCount: notes,
            fileCount: scanned.count,
            vaultBytes: vBytes,
            deskBytes: dBytes,
            deskRecordCount: liveDesk,
            filesDigest: Vault.digest(scanned.mapValues(\.sha)),
            deskDigest: desk.digest(),
            deskContentDigest: desk.contentDigest(),
            files: map,
            vaultWasAdopted: v.config.vaultAdopted,
            wikiPath: wikiPath
        )
    }

    private static func directoryBytes(_ dir: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return 0 }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = fm.enumerator(at: dir, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        while let item = walker.nextObject() as? URL {
            let rv = try? item.resourceValues(forKeys: keys)
            guard rv?.isRegularFile == true, rv?.isSymbolicLink != true else { continue }
            total += Int64(rv?.fileSize ?? 0)
        }
        return total
    }

    /// Moves this Mac's local copy to a dated holding folder using a crash-safe durable journal
    /// (temp file -> fsync -> atomic rename -> directory fsync) with explicit pending -> moving -> moved states.
    /// When `commitJournal` is false, the journal remains on disk until `commitDetachJournal(paths:)` is called
    /// after fleet handover/leave succeeds, so rollback can restore folders while the Mac is still linked.
    @discardableResult
    func moveLocalCopyToHoldingFolder(
        deviceID: String,
        verifiedPeers: [String],
        inventory: VaultInventory,
        moveAdoptedVault: Bool = false,
        holdingParent: URL? = nil,
        preDetachFleetData: Data? = nil,
        wasPrimary: Bool = false,
        rollbackToken: String? = nil,
        commitJournal: Bool = true,
        beforeStep: ((DetachJournalStep) throws -> Void)? = nil,
        afterMoveBeforeJournalMark: ((DetachJournalStep) throws -> Void)? = nil,
        beforeFinalize: ((DetachJournal) throws -> Void)? = nil
    ) throws -> URL {
        let v = view
        let fm = FileManager.default
        let dataDir = v.dataURL.resolvingSymlinksInPath().standardizedFileURL
        let vaultDir = v.vault.root.resolvingSymlinksInPath().standardizedFileURL
        let stamp = Clock.format(Date(), "yyyyMMdd-HHmmss")
        let shortID = String(ULID.make().suffix(6)).lowercased()
        let folderName = "detached-\(stamp)-\(shortID)"

        let preferredParent = holdingParent ?? paths.file("DetachedCopies")
        try fm.createDirectory(at: preferredParent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let holding = preferredParent.appendingPathComponent(folderName, isDirectory: true)
        try fm.createDirectory(at: holding, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        SafeFile.syncDirectory(preferredParent)

        var steps: [DetachJournalStep] = []
        if fm.fileExists(atPath: dataDir.path) {
            steps.append(DetachJournalStep(kind: "data", sourcePath: dataDir.path, destinationPath: holding.appendingPathComponent("Data", isDirectory: true).path))
        }
        let vaultInsideData = vaultDir.path == dataDir.path || vaultDir.path.hasPrefix(dataDir.path + "/")
        if !vaultInsideData, moveAdoptedVault, fm.fileExists(atPath: vaultDir.path) {
            steps.append(DetachJournalStep(kind: "adopted-vault", sourcePath: vaultDir.path, destinationPath: holding.appendingPathComponent("Vault", isDirectory: true).path))
        }
        let mirrorDir = paths.file("mirror")
        if fm.fileExists(atPath: mirrorDir.path) {
            steps.append(DetachJournalStep(kind: "mirror", sourcePath: mirrorDir.path, destinationPath: holding.appendingPathComponent("Mirror", isDirectory: true).path))
        }

        var journal = DetachJournal(
            startedAt: Date(),
            deviceID: deviceID,
            holdingFolderPath: holding.path,
            originalDataPath: dataDir.path,
            originalVaultPath: vaultDir.path,
            vaultWasAdopted: v.config.vaultAdopted,
            verifiedPeerIDs: verifiedPeers,
            noteCount: inventory.noteCount,
            fileCount: inventory.fileCount,
            totalBytes: inventory.totalBytes,
            filesDigest: inventory.filesDigest,
            deskDigest: inventory.deskDigest,
            deskContentDigest: inventory.deskContentDigest,
            steps: steps,
            preDetachFleetData: preDetachFleetData,
            wasPrimary: wasPrimary,
            rollbackToken: rollbackToken
        )
        let journalFile = Self.detachJournalFile(paths)
        try SafeFile.saveDurable(journal, to: journalFile, permissions: 0o600)

        for i in journal.steps.indices {
            if let beforeStep { try beforeStep(journal.steps[i]) }
            journal.steps[i].state = .moving
            journal.steps[i].moved = false
            try SafeFile.saveDurable(journal, to: journalFile, permissions: 0o600)

            let src = URL(fileURLWithPath: journal.steps[i].sourcePath)
            let dst = URL(fileURLWithPath: journal.steps[i].destinationPath)
            if fm.fileExists(atPath: src.path) {
                try Self.moveReversibly(from: src, to: dst)
            }
            if let afterMoveBeforeJournalMark { try afterMoveBeforeJournalMark(journal.steps[i]) }

            journal.steps[i].state = .moved
            journal.steps[i].moved = true
            try SafeFile.saveDurable(journal, to: journalFile, permissions: 0o600)
        }

        if let beforeFinalize { try beforeFinalize(journal) }
        if commitJournal {
            try Self.finalizeJournal(journal, journalFile: journalFile)
        }
        return holding
    }

    /// Commits a completed detach journal by writing detach-receipt.json durably and removing detach-journal.json.
    static func commitDetachJournal(paths: AppPaths) throws {
        let journalFile = detachJournalFile(paths)
        guard let journal = SafeFile.load(DetachJournal.self, from: journalFile) else { return }
        try finalizeJournal(journal, journalFile: journalFile)
    }

    /// Resumes an interrupted detach recorded in `detach-journal.json`, inspecting actual filesystem state for
    /// every step so crashes before move, after .moving, after rename before .moved, or mid cross-volume copy all
    /// converge cleanly to a complete holding folder and receipt.
    @discardableResult
    static func resumeInterruptedDetach(paths: AppPaths, commitJournal: Bool = true) throws -> URL {
        let journalFile = detachJournalFile(paths)
        guard var journal = SafeFile.load(DetachJournal.self, from: journalFile) else {
            throw NuzevaError("No interrupted detach journal was found.")
        }
        let fm = FileManager.default
        let holding = URL(fileURLWithPath: journal.holdingFolderPath, isDirectory: true)
        try fm.createDirectory(at: holding, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for i in journal.steps.indices {
            let src = URL(fileURLWithPath: journal.steps[i].sourcePath)
            let dst = URL(fileURLWithPath: journal.steps[i].destinationPath)
            let srcExists = fm.fileExists(atPath: src.path)
            let dstExists = fm.fileExists(atPath: dst.path)

            if srcExists && dstExists {
                try fm.removeItem(at: dst)
                SafeFile.syncDirectory(dst.deletingLastPathComponent())
                journal.steps[i].state = .moving
                journal.steps[i].moved = false
                try SafeFile.saveDurable(journal, to: journalFile, permissions: 0o600)
                try moveReversibly(from: src, to: dst)
            } else if srcExists && !dstExists {
                journal.steps[i].state = .moving
                journal.steps[i].moved = false
                try SafeFile.saveDurable(journal, to: journalFile, permissions: 0o600)
                try moveReversibly(from: src, to: dst)
            }
            journal.steps[i].state = .moved
            journal.steps[i].moved = true
            try SafeFile.saveDurable(journal, to: journalFile, permissions: 0o600)
        }
        if commitJournal {
            try finalizeJournal(journal, journalFile: journalFile)
        }
        return holding
    }

    /// Rolls back an interrupted detach recorded in `detach-journal.json`, inspecting actual filesystem state
    /// for every step (including steps that crashed after rename and before the journal recorded .moved) so
    /// every moved folder is restored to its original path with zero data loss.
    static func rollbackInterruptedDetach(paths: AppPaths) throws {
        let journalFile = detachJournalFile(paths)
        guard var journal = SafeFile.load(DetachJournal.self, from: journalFile) else {
            throw NuzevaError("No interrupted detach journal was found.")
        }
        let fm = FileManager.default
        for i in journal.steps.indices.reversed() {
            let src = URL(fileURLWithPath: journal.steps[i].sourcePath)
            let dst = URL(fileURLWithPath: journal.steps[i].destinationPath)
            let srcExists = fm.fileExists(atPath: src.path)
            let dstExists = fm.fileExists(atPath: dst.path)

            if dstExists && !srcExists {
                try fm.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
                try moveReversibly(from: dst, to: src)
            } else if srcExists && dstExists {
                try fm.removeItem(at: dst)
                SafeFile.syncDirectory(dst.deletingLastPathComponent())
            }
            journal.steps[i].state = .pending
            journal.steps[i].moved = false
            try SafeFile.saveDurable(journal, to: journalFile, permissions: 0o600)
        }
        let holding = URL(fileURLWithPath: journal.holdingFolderPath, isDirectory: true)
        let receipt = holding.appendingPathComponent("detach-receipt.json")
        if fm.fileExists(atPath: receipt.path) {
            try? fm.removeItem(at: receipt)
        }
        if let items = try? fm.contentsOfDirectory(atPath: holding.path), items.isEmpty {
            try? fm.removeItem(at: holding)
            SafeFile.syncDirectory(holding.deletingLastPathComponent())
        }
        try? fm.removeItem(at: journalFile)
        SafeFile.syncDirectory(journalFile.deletingLastPathComponent())
    }

    private static func finalizeJournal(_ journal: DetachJournal, journalFile: URL) throws {
        let holding = URL(fileURLWithPath: journal.holdingFolderPath, isDirectory: true)
        let movedAdopted = journal.steps.contains { $0.kind == "adopted-vault" && ($0.moved || $0.state == .moved) }
        let receipt = DetachReceipt(
            detachedAt: Date(),
            deviceID: journal.deviceID,
            originalDataPath: journal.originalDataPath,
            originalVaultPath: journal.originalVaultPath,
            vaultWasAdopted: journal.vaultWasAdopted,
            movedAdoptedVault: movedAdopted,
            verifiedPeerIDs: journal.verifiedPeerIDs,
            noteCount: journal.noteCount,
            fileCount: journal.fileCount,
            totalBytes: journal.totalBytes,
            filesDigest: journal.filesDigest,
            deskDigest: journal.deskDigest,
            deskContentDigest: journal.deskContentDigest
        )
        try SafeFile.saveDurable(receipt, to: holding.appendingPathComponent("detach-receipt.json"), permissions: 0o600)
        try? FileManager.default.removeItem(at: journalFile)
        SafeFile.syncDirectory(journalFile.deletingLastPathComponent())
    }

    private static func moveReversibly(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        do {
            try fm.moveItem(at: src, to: dst)
            SafeFile.syncDirectory(src.deletingLastPathComponent())
            SafeFile.syncDirectory(dst.deletingLastPathComponent())
        } catch {
            try fm.copyItem(at: src, to: dst)
            SafeFile.syncDirectory(dst.deletingLastPathComponent())
            try fm.removeItem(at: src)
            SafeFile.syncDirectory(src.deletingLastPathComponent())
        }
    }
}
