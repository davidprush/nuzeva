import AppKit
import SwiftUI
import NuzevaCore
import NuzevaStore
import NuzevaLink
import NuzevaLibrary
import NuzevaPortability

/// Gives NuzevaPortability what it needs from the running Nuzeva, and nothing more.
extension Engine {
    func portabilityService() throws -> Portability {
        guard let s = store else { throw NuzevaError("Nuzeva is not set up yet.") }
        let cfg = s.config, drives = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []).filter { $0.path != "/" }
        var roots = [paths.home, s.dataURL, s.vault.root, URL(fileURLWithPath: cfg.data.path), URL(fileURLWithPath: cfg.vault.path), FileManager.default.homeDirectoryForCurrentUser] + drives
        if let w = cfg.wiki { roots.append(URL(fileURLWithPath: w.path)) }; if !local.youtubeAuthFile.isEmpty { roots.append(URL(fileURLWithPath: local.youtubeAuthFile)) }
        let marks = MachineMarks.read(home: paths.home, names: [macName, MacInfo.current().name, Interfaces.hostName()], roots: roots, user: NSUserName())
        let role = !isPrimary ? "client" : (fleet?.devices.count ?? 1) > 1 ? "primary" : "standalone"
        let c = PortabilityContext(store: s, home: paths.home, prefs: try JSON.from(local), prefsWritable: prefsWritable, role: role, secretsUnlocked: unlocked, marks: marks, tabs: Set(Tab.allCases.map(\.rawValue)), models: Set(models.map(\.id)), browsers: YouTubeAuth.installedBrowsers(),
                                   build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? Nuzeva.build)
        return Portability(c) { [weak self] d in let e = self; try await MainActor.run { guard let self = e else { throw NuzevaError("Nuzeva is closing.") }; try self.takePrefs(d) } }
    }
    /// Imports a checked bundle, then lets every tab and every linked Mac see the result.
    @discardableResult public func importBundle(_ b: OpenBundle, _ mode: ImportMode, only: Set<String>, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> ImportBackup {
        guard canWrite else { throw NuzevaError(isPrimary ? "The data drive is not connected, so nothing can be imported right now." : "This Mac follows the Primary. Import on the Primary, or unlink this Mac first.") }
        let s = try portabilityService(), calm = link?.ledger.held.isEmpty ?? true
        defer { settle(calm) }
        return try await Task.detached(priority: .userInitiated) { try await s.apply(b, mode, only: only, progress: progress) }.value
    }
    @discardableResult public func undoImport(_ id: String) async throws -> ImportBackup {
        let s = try portabilityService(), calm = link?.ledger.held.isEmpty ?? true
        defer { settle(calm) }
        return try await Task.detached(priority: .userInitiated) { try await s.undo(id) }.value
    }
    private func settle(_ calm: Bool) {
        // Replace and Undo named how many notes go, so linked Macs follow without asking again. Notes that were missing before are still asked about.
        if isPrimary, calm { link?.confirmDeletions() }
        openWiki(); loadDesk(nil); reindex(); refreshSnapshots(); portability.refresh()
    }
}

/// What the Data & Backup panel and its sheets show.
@MainActor public final class PortabilityModel: ObservableObject {
    public struct LastExport: Codable, Sendable, Equatable { public var at: Date, name: String, text: String }
    private unowned let e: Engine
    @Published public private(set) var backups: [ImportBackup] = []
    @Published public private(set) var last: LastExport?
    @Published public private(set) var busy: Double?
    @Published public private(set) var working = ""
    // Export sheet
    @Published var exporting = false
    @Published var scope = ExportScope()
    @Published private(set) var summary: ExportSummary?
    @Published private(set) var exported: (url: URL, report: ExportReport)?
    // Import sheet
    @Published var bundle: OpenBundle?
    @Published private(set) var plan: ImportPlan?
    @Published var mode = ImportMode.merge { didSet { if mode != oldValue { replan() } } }
    @Published var picks: Set<String> = [] { didSet { if picks != oldValue { replan() } } }
    @Published var problem = ""
    /// What stopped the last export, one line for each item.
    @Published private(set) var blocked: [ExportBlocked.Item] = []
    /// Asks before Replace.
    @Published var sure = false
    /// The panels that ask for a file. Tests answer in their place.
    var askWhereToSave: () -> URL? = PortabilityModel.savePanel
    var askWhatToOpen: () -> URL? = { pickFolder("Choose a .nuzevabundle", files: true, folders: false) }
    private var turn = 0, waiting: URL?
    init(_ e: Engine) { self.e = e }

    private var lastFile: URL { e.paths.file("last-export.json") }
    func refresh() {
        guard let s = try? e.portabilityService() else { return }
        last = (try? Data(contentsOf: lastFile)).flatMap { try? Coding.decoder.decode(LastExport.self, from: $0) }
        Task.detached { let l = s.backups(); await MainActor.run { if l != self.backups { self.backups = l } } }
    }
    var newest: ImportBackup? { backups.first }
    /// Called when the data is open. An import that stopped halfway is offered for undo.
    func opened() {
        refresh(); if let u = waiting { waiting = nil; open(u) }
        guard !e.headless, let s = try? e.portabilityService() else { return }
        Task.detached { if s.backups().contains(where: { $0.state == .applying }) { await MainActor.run { self.e.say("An import did not finish. Undo it in Settings, under Data & Backup.", bad: true) } } }
    }

    // MARK: Export
    func startExport() {
        scope = ExportScope(); summary = nil; exported = nil; problem = ""; blocked = []; exporting = true
        do { let s = try e.portabilityService(); Task.detached { let r = Result { try s.summary() }; await MainActor.run { switch r { case .success(let x): self.summary = x; case .failure(let x): self.problem = x.localizedDescription } } } } catch { problem = error.localizedDescription }
    }
    func chooseAndExport() { if let u = askWhereToSave() { export(to: u) } }
    private static func savePanel() -> URL? {
        let p = NSSavePanel(); p.nameFieldStringValue = Portability.fileName(); p.canCreateDirectories = true; p.message = "The bundle is not encrypted. Keep it somewhere private."; p.prompt = "Export"
        guard p.runModal() == .OK, var u = p.url else { return nil }; if u.pathExtension.lowercased() != "nuzevabundle" { u.appendPathExtension("nuzevabundle") }
        return u
    }
    func export(to u: URL) {
        guard busy == nil else { return }; problem = ""; blocked = []; busy = 0; working = "Exporting"; let want = scope
        do {
            let s = try e.portabilityService()
            Task.detached { let r = Result { try s.export(want, to: u) { p in Task { @MainActor in if self.busy != nil { self.busy = p } } } }
                await MainActor.run { self.busy = nil
                    switch r { case .success(let x): self.exported = (u, x); self.last = LastExport(at: Date(), name: u.lastPathComponent, text: x.text); try? SafeFile.save(self.last!, to: self.lastFile); case .failure(let x as ExportBlocked): self.problem = x.title; self.blocked = x.items; case .failure(let x): self.problem = x.localizedDescription } } }
        } catch { busy = nil; problem = error.localizedDescription }
    }

    // MARK: Import
    func chooseAndOpen() { if let u = askWhatToOpen() { open(u) } }
    /// Checks a bundle and shows what it would do. Writes nothing.
    public func open(_ u: URL) {
        guard e.store != nil else { waiting = u; return }; guard busy == nil else { return }
        if !e.isPrimary { e.say("This Mac follows the Primary. Import on the Primary, or unlink this Mac first.", bad: true); return }
        busy = 0; working = "Checking the bundle"; problem = ""
        Task.detached { let r = Result { try OpenBundle(u) }
            await MainActor.run { self.busy = nil
                switch r { case .success(let b): self.plan = nil; self.picks = Set(Portability.categories(b)); self.mode = ProcessInfo.processInfo.environment["NUZEVA_IMPORT_MODE"] == "replace" ? .replace : .merge; self.exporting = false; self.bundle = b; self.replan()
                case .failure(let x): self.e.say(x.localizedDescription, bad: true) } } }
    }
    private func replan() {
        guard let b = bundle else { return }; turn += 1; let t = turn, m = mode, only = picks
        do { let s = try e.portabilityService(); Task.detached { let r = Result { try s.plan(b, m, only: only) }; await MainActor.run { guard t == self.turn else { return }; switch r { case .success(let p): self.plan = p; self.problem = ""; case .failure(let x): self.plan = nil; self.problem = x.localizedDescription } } } } catch { problem = error.localizedDescription }
    }
    func close() { bundle = nil; plan = nil; problem = ""; sure = false }
    /// The sheet's main button. Merge starts at once, Replace asks first.
    func confirm() { if mode == .replace { sure = true } else { apply() } }
    func apply() {
        guard let b = bundle, busy == nil else { return }; busy = 0; working = "Importing"; problem = ""; let m = mode, only = picks
        Task { do { let r = try await e.importBundle(b, m, only: only) { p in Task { @MainActor in if self.busy != nil { self.busy = p } } }; busy = nil; close(); e.say(r.text) } catch { busy = nil; problem = error.localizedDescription } }
    }
    func undo(_ x: ImportBackup) {
        guard busy == nil else { return }; busy = 0.5; working = "Undoing the import"
        Task { do { _ = try await e.undoImport(x.id); e.say("The import was undone. Notes, desk items and settings are as they were before it.") } catch { e.say(error.localizedDescription, bad: true) }; busy = nil }
    }
    func forget(_ x: ImportBackup) { e.attempt { try self.e.portabilityService().forget(x.id); self.refresh(); self.e.refreshSnapshots() } }
}
