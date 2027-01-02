import SwiftUI
import AppKit
import NuzevaCore
import NuzevaStore
import NuzevaLink

// MARK: - Settings Code Concealment (from macos-app-templates 0.1.2, SuitePairing/MaskedCodeView.swift)

private let nuzevaConcealedPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
private let nuzevaTransientPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

@MainActor
private final class ConcealedPasteboardCleaner {
    static let shared = ConcealedPasteboardCleaner()
    private struct Entry {
        let changeCount: Int
        let value: String
        var timer: DispatchSourceTimer?
    }
    private static let queue = DispatchQueue(label: "com.nuzeva.concealed-clipboard", qos: .utility)
    private var entries: [UUID: Entry] = [:]
    private var quitToken: NSObjectProtocol?

    private init() {
        quitToken = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { ConcealedPasteboardCleaner.shared.clearAll() }
        }
    }

    func copy(_ code: String, clearAfter delay: TimeInterval = 60) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(code, forType: .string)
        item.setData(Data(), forType: nuzevaConcealedPasteboardType)
        item.setData(Data(), forType: nuzevaTransientPasteboardType)
        pb.writeObjects([item])
        let cc = pb.changeCount
        let id = UUID()
        let timer = DispatchSource.makeTimerSource(flags: [], queue: Self.queue)
        timer.schedule(deadline: .now() + max(delay, 0), leeway: .milliseconds(50))
        timer.setEventHandler {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { ConcealedPasteboardCleaner.shared.finish(id) }
            }
        }
        entries[id] = Entry(changeCount: cc, value: code, timer: timer)
        timer.resume()
    }

    private func finish(_ id: UUID) {
        guard let e = entries.removeValue(forKey: id) else { return }
        e.timer?.cancel()
        Self.clearIfMatches(e)
    }

    private func clearAll() {
        let all = entries
        entries.removeAll()
        for (_, e) in all {
            e.timer?.cancel()
            Self.clearIfMatches(e)
        }
    }

    private static func clearIfMatches(_ e: Entry) {
        let pb = NSPasteboard.general
        guard pb.changeCount == e.changeCount, pb.string(forType: .string) == e.value else { return }
        pb.clearContents()
    }
}

/// Manages masking, reveal confirmation, 30-second auto-hide, window & app focus-loss hide (matching
/// macos-app-templates 0.1.2 MaskedCodeController), page-leave hide, and concealed clipboard copy.
/// Never logs any code.
@MainActor
public final class SettingsCodeController: ObservableObject {
    @Published public private(set) var isRevealed: Bool
    @Published public var showingRevealConfirmation = false
    @Published public private(set) var justCopied = false
    @Published public private(set) var lastHideReason: String?
    public let autoHideDelay: TimeInterval
    private var autoHideTask: Task<Void, Never>?
    private var copiedTask: Task<Void, Never>?

    public weak var hostWindow: NSWindow?
    private weak var confirmationWindow: NSWindow?
    private var handedFocusToConfirmation = false
    private var awaitingConfirmationDismissal = false

    public init(initiallyRevealed: Bool = false, autoHideDelay: TimeInterval = 30, lastHideReason: String? = nil) {
        self.isRevealed = initiallyRevealed
        self.autoHideDelay = autoHideDelay
        self.lastHideReason = lastHideReason
    }

    public func displayedText(for code: String) -> String {
        guard isRevealed else { return "\u{2022}\u{2022}\u{2022} \u{2022}\u{2022}\u{2022}" }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count == 6 { return "\(trimmed.prefix(3)) \(trimmed.suffix(3))" }
        return trimmed
    }

    public func accessibilityValue(for code: String) -> String {
        guard isRevealed else { return "hidden" }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.map(String.init).joined(separator: " ")
    }

    public func requestReveal() {
        guard !isRevealed else { return }
        confirmationWindow = nil
        handedFocusToConfirmation = false
        awaitingConfirmationDismissal = false
        lastHideReason = nil
        showingRevealConfirmation = true
    }

    public func cancelReveal() {
        if showingRevealConfirmation { awaitingConfirmationDismissal = true }
        showingRevealConfirmation = false
    }

    public func confirmReveal() {
        guard showingRevealConfirmation else { return }
        showingRevealConfirmation = false
        awaitingConfirmationDismissal = true
        lastHideReason = nil
        isRevealed = true
        scheduleAutoHide()
    }

    public func hide(reason: String? = nil) {
        let wasVisible = isRevealed
        showingRevealConfirmation = false
        isRevealed = false
        awaitingConfirmationDismissal = false
        handedFocusToConfirmation = false
        confirmationWindow = nil
        autoHideTask?.cancel()
        autoHideTask = nil
        if wasVisible, let reason { lastHideReason = reason }
    }

    /// Handles NSWindow.didResignKeyNotification following macos-app-templates 0.1.2:
    /// - Hides a revealed code when the Settings window loses key focus.
    /// - Does NOT cancel an open "Show this code?" confirmation when the host window hands focus to its sheet/alert.
    public func windowDidResignKey(_ window: NSWindow?) {
        guard isRevealed || showingRevealConfirmation || awaitingConfirmationDismissal else { return }
        guard let window else {
            hide(reason: "Hidden because the window lost focus.")
            return
        }

        // The confirmation dialog itself is closing after Show or Cancel.
        if let confirmationWindow, window === confirmationWindow {
            self.confirmationWindow = nil
            awaitingConfirmationDismissal = false
            return
        }

        // Ignore unrelated windows resigning key.
        if let hostWindow, window !== hostWindow {
            if (showingRevealConfirmation || awaitingConfirmationDismissal),
               window.isSheet || window is NSPanel,
               window.sheetParent === hostWindow || window.parent === hostWindow {
                awaitingConfirmationDismissal = false
            }
            return
        }

        // Host window handing focus to the confirmation alert/sheet as it opens (code is still masked).
        if showingRevealConfirmation, hostWindow == nil || window === hostWindow {
            if let sheet = window.attachedSheet {
                confirmationWindow = sheet
                return
            }
            if let modal = NSApp?.modalWindow, modal !== window {
                confirmationWindow = modal
                return
            }
            if !handedFocusToConfirmation && window === hostWindow {
                handedFocusToConfirmation = true
                return
            }
            hide()
            return
        }

        // Fallback when the confirmation sheet/panel closes right after Show or Cancel.
        if showingRevealConfirmation || awaitingConfirmationDismissal, window !== hostWindow,
           window.isSheet || window is NSPanel,
           hostWindow == nil || window.sheetParent === hostWindow || window.parent === hostWindow {
            awaitingConfirmationDismissal = false
            return
        }

        hide(reason: "Hidden because the window lost focus.")
    }

    /// Records the alert/sheet window that takes key focus when the reveal confirmation opens.
    public func windowDidBecomeKey(_ window: NSWindow?) {
        guard let window else { return }
        if showingRevealConfirmation, window !== hostWindow,
           window.isSheet || window is NSPanel || (hostWindow != nil && (window.sheetParent === hostWindow || hostWindow?.attachedSheet === window)) {
            confirmationWindow = window
        }
    }

    public func copyConcealed(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ConcealedPasteboardCleaner.shared.copy(trimmed, clearAfter: 60)
        justCopied = true
        copiedTask?.cancel()
        copiedTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.justCopied = false
        }
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        let delay = autoHideDelay
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide(reason: "Hidden automatically after 30 seconds.")
        }
    }
}

private struct SettingsCodeHostWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class ReaderView: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }

    func makeNSView(context: Context) -> ReaderView {
        let v = ReaderView()
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {
        nsView.onWindow = onWindow
        onWindow(nsView.window)
    }
}

// MARK: - Scintora Suite Visual Tokens for Settings › Vault & Mirrors

private enum SuiteStyle {
    static func cardBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.14, green: 0.15, blue: 0.18).opacity(0.92) : Color.white.opacity(0.94)
    }
    static func surfaceBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.96, green: 0.96, blue: 0.97)
    }
    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.10)
    }
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.04, green: 0.52, blue: 1.0) : Color(red: 0.0, green: 0.48, blue: 1.0)
    }
    static func ok(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.19, green: 0.82, blue: 0.35) : Color(red: 0.16, green: 0.65, blue: 0.27)
    }
    static func warn(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.62, blue: 0.04) : Color(red: 0.80, green: 0.47, blue: 0.0)
    }
    static func danger(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1.0, green: 0.27, blue: 0.23) : Color(red: 0.84, green: 0.16, blue: 0.14)
    }
    static func primaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.95, green: 0.95, blue: 0.97) : Color(red: 0.11, green: 0.11, blue: 0.12)
    }
    static func secondaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.63, green: 0.65, blue: 0.70) : Color(red: 0.42, green: 0.43, blue: 0.46)
    }
}

/// Settings-only masked pairing code view following the Scintora / macos-app-templates 0.1.2 standard.
public struct SettingsMaskedCodeView: View {
    public let code: String
    @ObservedObject public var controller: SettingsCodeController
    public var onRenew: (() -> Void)?
    @Environment(\.colorScheme) private var scheme

    public init(code: String, controller: SettingsCodeController, onRenew: (() -> Void)? = nil) {
        self.code = code
        self.controller = controller
        self.onRenew = onRenew
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Group {
                    if controller.isRevealed {
                        Text(controller.displayedText(for: code))
                            .textSelection(.enabled)
                    } else {
                        Text(controller.displayedText(for: code))
                            .textSelection(.disabled)
                    }
                }
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .foregroundStyle(SuiteStyle.primaryText(scheme))
                .accessibilityLabel("Pairing code")
                .accessibilityValue(controller.accessibilityValue(for: code))

                Spacer(minLength: 4)

                if controller.isRevealed {
                    suiteButton("Hide", role: .secondary) { controller.hide() }
                } else {
                    suiteButton("Reveal", role: .secondary) { controller.requestReveal() }
                }

                suiteButton(controller.justCopied ? "Copied" : "Copy", role: .primary) {
                    controller.copyConcealed(code)
                }

                if let onRenew {
                    suiteButton("New code", role: .secondary) {
                        controller.hide()
                        onRenew()
                    }
                }
            }

            if controller.isRevealed {
                Text("Shown temporarily. Hides automatically after 30 seconds, when this window loses focus, or when you leave Settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(SuiteStyle.warn(scheme))
            } else if let reason = controller.lastHideReason {
                Text(reason)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SuiteStyle.warn(scheme))
            } else {
                Text("Code stays hidden until you press Reveal and confirm. Copy works while hidden and clears after 60 seconds.")
                    .font(.system(size: 11))
                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SuiteStyle.surfaceBg(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SuiteStyle.border(scheme), lineWidth: 1))
        .background(SettingsCodeHostWindowReader { window in controller.hostWindow = window }.frame(width: 0, height: 0))
        .alert(
            "Show this code?",
            isPresented: Binding(
                get: { controller.showingRevealConfirmation },
                set: { if !$0 { controller.cancelReveal() } }
            )
        ) {
            Button("Cancel", role: .cancel) { controller.cancelReveal() }
            Button("Show") { controller.confirmReveal() }
        } message: {
            Text("The pairing code will stay visible for 30 seconds and hide immediately if this window loses focus or you leave Settings.")
        }
        .onDisappear { controller.hide() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            controller.windowDidResignKey(note.object as? NSWindow)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            controller.windowDidBecomeKey(note.object as? NSWindow)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            controller.hide(reason: "Hidden because Nuzeva lost focus.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            controller.hide()
        }
    }
}

// MARK: - View Model

@MainActor
public final class VaultMirrorsViewModel: ObservableObject {
    public enum AddTab: String, CaseIterable {
        case showCode = "Show code"
        case joinMac = "Join a Mac"
    }

    @Published public var holders: [MirrorHolder]
    @Published public var detachPhase: DetachPhase
    @Published public var isPrimary: Bool
    @Published public var pairCode: String?
    @Published public var localAddress: String
    @Published public var showingAddMirror: Bool
    @Published public var addTab: AddTab
    @Published public var joinAddress: String
    @Published public var joinCode: String
    @Published public var joinError: String?
    @Published public var joinBusy: Bool = false
    @Published public var confirmDetachTarget: MirrorHolder?
    @Published public var movePlan: DetachMovePlan?
    @Published public var moveAdoptedVault: Bool
    @Published public var pendingJournal: DetachJournal?
    @Published public var journalMessage: String?
    @Published public var codeController: SettingsCodeController

    private var cancelFlag = false
    private var detachTask: Task<Void, Never>?

    public init(
        holders: [MirrorHolder] = [],
        detachPhase: DetachPhase = .idle,
        isPrimary: Bool = true,
        pairCode: String? = nil,
        localAddress: String = "",
        showingAddMirror: Bool = false,
        addTab: AddTab = .showCode,
        joinAddress: String = "",
        joinCode: String = "",
        confirmDetachTarget: MirrorHolder? = nil,
        movePlan: DetachMovePlan? = nil,
        moveAdoptedVault: Bool = false,
        pendingJournal: DetachJournal? = nil,
        codeInitiallyRevealed: Bool = false,
        codeHideReason: String? = nil
    ) {
        self.holders = holders
        self.detachPhase = detachPhase
        self.isPrimary = isPrimary
        self.pairCode = pairCode
        self.localAddress = localAddress
        self.showingAddMirror = showingAddMirror
        self.addTab = addTab
        self.joinAddress = joinAddress
        self.joinCode = joinCode
        self.confirmDetachTarget = confirmDetachTarget
        self.movePlan = movePlan
        self.moveAdoptedVault = moveAdoptedVault
        self.pendingJournal = pendingJournal
        self.codeController = SettingsCodeController(initiallyRevealed: codeInitiallyRevealed, lastHideReason: codeHideReason)
    }

    public var activeHolderCount: Int { holders.filter(\.holdsVault).count }
    public var totalNotesAcrossPrimary: Int { holders.first(where: \.isPrimary)?.noteCount ?? holders.first?.noteCount ?? 0 }
    public var totalBytesAcrossPrimary: Int64 { holders.first(where: \.isPrimary)?.totalBytes ?? holders.first?.totalBytes ?? 0 }

    /// Explains why Detach is disabled for a holder, or nil if Detach is allowed.
    public func detachDisabledReason(for holder: MirrorHolder) -> String? {
        guard holder.holdsVault else { return "Does not hold the vault." }
        guard activeHolderCount > 1 else { return "Last Mac holding the vault." }
        switch detachPhase {
        case .freezingAndDraining, .stoppingSync, .verifying, .rechecking, .removingLocalCopy:
            return "Detach in progress."
        default: break
        }
        if !isPrimary && holder.isPrimary && !holder.isCurrentMac {
            return "Detach Primary on that Mac, or move Primary first."
        }
        if !isPrimary && !holder.isCurrentMac {
            return "Detach other Macs from the Primary."
        }
        return nil
    }

    public func canDetach(_ holder: MirrorHolder) -> Bool {
        detachDisabledReason(for: holder) == nil
    }

    public func syncFromEngine(_ e: Engine) {
        isPrimary = e.isPrimary
        if let link = e.link {
            holders = link.mirrorHolders()
            localAddress = Interfaces.preferredHost(from: Interfaces.reachableNames()) ?? ""
        } else {
            holders = []
        }
        if let store = e.store {
            movePlan = store.detachMovePlan(moveAdoptedVault: moveAdoptedVault)
            pendingJournal = DataStore.pendingDetachJournal(store.paths)
        }
        pairCode = e.pairCode?.digits
    }

    public func startDetach(_ holder: MirrorHolder, using link: NodeLink, onDone: @escaping () -> Void) {
        let shouldMoveAdopted = holder.isCurrentMac ? moveAdoptedVault : false
        confirmDetachTarget = nil
        cancelFlag = false
        let targetID = holder.id
        detachTask?.cancel()
        detachTask = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await link.detachMac(
                    targetID,
                    moveAdoptedVault: shouldMoveAdopted,
                    shouldCancel: { [weak self] in
                        MainActor.assumeIsolated { self?.cancelFlag ?? false }
                    },
                    progress: { [weak self] phase in
                        Task { @MainActor in self?.detachPhase = phase }
                    }
                )
                self.holders = link.mirrorHolders()
                self.pendingJournal = DataStore.pendingDetachJournal(link.store.paths)
                onDone()
            } catch let err as DetachError {
                switch err {
                case .cancelled:
                    self.detachPhase = .cancelled(macName: holder.name)
                case .rejoinFailed(let reason):
                    self.detachPhase = .rejoinFailed(macName: holder.name, reason: reason)
                    self.holders = link.mirrorHolders()
                    onDone()
                default:
                    self.detachPhase = .blocked(macName: holder.name, reason: err.localizedDescription)
                }
                self.pendingJournal = DataStore.pendingDetachJournal(link.store.paths)
            } catch {
                self.detachPhase = .blocked(macName: holder.name, reason: error.localizedDescription)
                self.pendingJournal = DataStore.pendingDetachJournal(link.store.paths)
            }
        }
    }

    public func cancelDetach() {
        cancelFlag = true
        detachTask?.cancel()
    }
}

// MARK: - Settings › Vault & Mirrors Section View

/// Reusable standalone view for Settings › Vault & Mirrors (also used for headless Retina 2x renders).
public struct VaultMirrorsSectionView: View {
    @ObservedObject public var model: VaultMirrorsViewModel
    public var nearby: [NearbyMac]
    public var staticFields: Bool
    public var onSyncNow: () -> Void
    public var onOpenCode: () -> Void
    public var onJoinMirror: (NearbyMac?, String, String) -> Void
    public var onStartDetach: (MirrorHolder) -> Void
    public var onCancelDetach: () -> Void
    public var onResumeJournal: () -> Void
    public var onRollbackJournal: () -> Void
    @Environment(\.colorScheme) private var scheme

    public init(
        model: VaultMirrorsViewModel,
        nearby: [NearbyMac] = [],
        staticFields: Bool = false,
        onSyncNow: @escaping () -> Void = {},
        onOpenCode: @escaping () -> Void = {},
        onJoinMirror: @escaping (NearbyMac?, String, String) -> Void = { _, _, _ in },
        onStartDetach: @escaping (MirrorHolder) -> Void = { _ in },
        onCancelDetach: @escaping () -> Void = {},
        onResumeJournal: @escaping () -> Void = {},
        onRollbackJournal: @escaping () -> Void = {}
    ) {
        self.model = model
        self.nearby = nearby
        self.staticFields = staticFields
        self.onSyncNow = onSyncNow
        self.onOpenCode = onOpenCode
        self.onJoinMirror = onJoinMirror
        self.onStartDetach = onStartDetach
        self.onCancelDetach = onCancelDetach
        self.onResumeJournal = onResumeJournal
        self.onRollbackJournal = onRollbackJournal
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            if let journal = model.pendingJournal {
                interruptedJournalBanner(journal)
            }
            detachBanner
            if let target = model.confirmDetachTarget {
                detachConfirmationCard(target)
            }
            holdersList
            if model.showingAddMirror {
                addMirrorCard
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SuiteStyle.cardBg(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SuiteStyle.border(scheme), lineWidth: 1))
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Vault & Mirrors")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                    suitePill("\(model.activeHolderCount) Mac\(model.activeHolderCount == 1 ? "" : "s")", SuiteStyle.accent(scheme))
                }
                Text("Vault and SecondBrain data \u{00B7} \(model.totalNotesAcrossPrimary) notes \u{00B7} \(Bytes.text(model.totalBytesAcrossPrimary))")
                    .font(.system(size: 11))
                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
            }
            Spacer(minLength: 6)
            suiteButton("Sync", role: .secondary) { onSyncNow() }
            suiteButton(model.showingAddMirror ? "Done" : "Add mirror", role: .primary) {
                model.showingAddMirror.toggle()
                if model.showingAddMirror && model.isPrimary && model.pairCode == nil {
                    onOpenCode()
                }
            }
        }
    }

    private func interruptedJournalBanner(_ j: DetachJournal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(SuiteStyle.warn(scheme)).frame(width: 8, height: 8).padding(.top, 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Interrupted detach found")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                    Text("\(j.movedCount) of \(j.steps.count) folder\(j.steps.count == 1 ? "" : "s") moved to \((j.holdingFolderPath as NSString).lastPathComponent). Writes stay frozen until you resume moving the remaining folder\(j.remainingCount == 1 ? "" : "s") or roll back to restore everything and re-link.")
                        .font(.system(size: 11))
                        .foregroundStyle(SuiteStyle.secondaryText(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                suiteButton("Roll back", role: .secondary) { onRollbackJournal() }
                suiteButton("Resume detach", role: .primary) { onResumeJournal() }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SuiteStyle.warn(scheme).opacity(scheme == .dark ? 0.14 : 0.08)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SuiteStyle.warn(scheme).opacity(0.4), lineWidth: 1))
    }

    private func detachConfirmationCard(_ target: MirrorHolder) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(target.isCurrentMac ? "Detach this Mac (\(target.name))?" : "Detach \(target.name) from the fleet?")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(SuiteStyle.primaryText(scheme))

            if target.isCurrentMac {
                Text("Nuzeva will freeze writes, drain in-flight sync, verify fresh SHA-256 hashes and SecondBrain contents on every remaining Mac, recheck this Mac, notify the Primary, and move local folders to a dated holding folder.")
                    .font(.system(size: 11))
                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                if let basePlan = model.movePlan {
                    let plan = DetachMovePlan(
                        dataPath: basePlan.dataPath,
                        vaultPath: basePlan.vaultPath,
                        vaultIsAdopted: basePlan.vaultIsAdopted,
                        adoptedVaultWillMove: basePlan.vaultIsAdopted && model.moveAdoptedVault,
                        mirrorPath: basePlan.mirrorPath,
                        wikiPath: basePlan.wikiPath
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Folders that will move to the dated holding folder:")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(SuiteStyle.primaryText(scheme))
                        ForEach(plan.foldersToMove, id: \.path) { item in
                            HStack(spacing: 6) {
                                Text("\u{2192}")
                                    .foregroundStyle(SuiteStyle.danger(scheme))
                                Text("\(item.label):")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(SuiteStyle.primaryText(scheme))
                                Text(item.path)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        if !plan.foldersStayingPut.isEmpty {
                            Text("Folders that stay where they are:")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(SuiteStyle.primaryText(scheme))
                                .padding(.top, 3)
                            ForEach(plan.foldersStayingPut, id: \.path) { item in
                                HStack(spacing: 6) {
                                    Text("\u{2713}")
                                        .foregroundStyle(SuiteStyle.ok(scheme))
                                    Text("\(item.label):")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                                    Text(item.path)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(SuiteStyle.secondaryText(scheme))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                        }
                        if plan.vaultIsAdopted {
                            if staticFields {
                                HStack(spacing: 8) {
                                    Text("Also move adopted vault to the holding folder (off by default to keep external vaults in place)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                                    Spacer(minLength: 6)
                                    ZStack(alignment: model.moveAdoptedVault ? .trailing : .leading) {
                                        Capsule()
                                            .fill(model.moveAdoptedVault ? SuiteStyle.accent(scheme) : SuiteStyle.border(scheme).opacity(2.2))
                                            .frame(width: 28, height: 16)
                                        Circle()
                                            .fill(Color.white)
                                            .frame(width: 12, height: 12)
                                            .padding(2)
                                    }
                                }
                                .padding(.top, 4)
                            } else {
                                Toggle(isOn: $model.moveAdoptedVault) {
                                    Text("Also move adopted vault to the holding folder (off by default to keep external vaults in place)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                                }
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .padding(.top, 4)
                            }
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(SuiteStyle.cardBg(scheme)))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(SuiteStyle.border(scheme), lineWidth: 1))
                }
            } else {
                let routeNote = model.isPrimary
                    ? "This Primary will fetch \(target.name)'s live fresh inventory, verify every remaining Mac holds all of \(target.name)'s vault files and SecondBrain contents, and unlink \(target.name) from the fleet."
                    : "This request routes through the Primary, which verifies \(target.name)'s live fresh inventory against every remaining Mac and unlinks \(target.name) from the fleet."
                Text("\(routeNote) Files on \(target.name)'s own disk stay untouched.")
                    .font(.system(size: 11))
                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                suiteButton("Cancel", role: .secondary) { model.confirmDetachTarget = nil }
                suiteButton(target.isCurrentMac ? "Verify & Detach This Mac" : "Verify & Unlink \(target.name)", role: .destructive) {
                    onStartDetach(target)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SuiteStyle.danger(scheme).opacity(scheme == .dark ? 0.12 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SuiteStyle.danger(scheme).opacity(0.35), lineWidth: 1))
    }

    @ViewBuilder
    private var detachBanner: some View {
        switch model.detachPhase {
        case .idle:
            EmptyView()
        case .freezingAndDraining(let name):
            statusBox(tint: SuiteStyle.accent(scheme), title: "Freezing writes and draining sync on \(name)\u{2026}", detail: "Pausing local vault and SecondBrain writes and waiting for any in-flight sync round to finish.", showCancel: true)
        case .stoppingSync(let name):
            statusBox(tint: SuiteStyle.accent(scheme), title: "Stopping sync on \(name)\u{2026}", detail: "Waiting for active sync to pause before checking remaining Macs.", showCancel: true)
        case .verifying(let name, let checked, let total):
            statusBox(tint: SuiteStyle.accent(scheme), title: "Verifying remaining Macs before detaching \(name)", detail: "Checked \(checked) of \(total) remaining Mac\(total == 1 ? "" : "s") (fresh SHA-256 hashes, byte sizes, note counts, and SecondBrain contents).", showCancel: true)
        case .stillVerifyingOnPrimary(let name, let primaryName):
            statusBox(tint: SuiteStyle.accent(scheme), title: "Still verifying on \(primaryName)\u{2026}", detail: "Waiting for \(primaryName) to finish verifying \(name). Checking fleet status automatically until it resolves.", showCancel: true)
        case .rechecking(let name):
            statusBox(tint: SuiteStyle.accent(scheme), title: "Final recheck on \(name)\u{2026}", detail: "Re-verifying local fresh SHA-256 and SecondBrain contents immediately before finalizing.", showCancel: true)
        case .removingLocalCopy(let name):
            statusBox(tint: SuiteStyle.accent(scheme), title: "Moving local copy for \(name)\u{2026}", detail: "All remaining Macs verified complete. Recording journal and moving local folders to a dated holding folder.", showCancel: false)
        case .completed(let name, let folder, let peers):
            let whereText = folder.map { " Local copy moved to \($0.lastPathComponent)." } ?? " Unlinked from the fleet; files on \(name) stayed intact."
            statusBox(tint: SuiteStyle.ok(scheme), title: "\(name) detached safely", detail: "Verified complete on \(peers.joined(separator: ", ")).\(whereText)", showCancel: false)
        case .blocked(let name, let reason):
            statusBox(tint: SuiteStyle.danger(scheme), title: "Detach blocked for \(name)", detail: reason, showCancel: false)
        case .rejoinFailed(let name, let reason):
            rejoinFailedBanner(macName: name, reason: reason)
        case .cancelled(let name):
            statusBox(tint: SuiteStyle.warn(scheme), title: "Detach cancelled for \(name)", detail: "Writes unfrozen and sync resumed. No local files were removed.", showCancel: false)
        }
    }

    private func rejoinFailedBanner(macName: String, reason: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(SuiteStyle.danger(scheme)).frame(width: 8, height: 8).padding(.top, 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Could not re-link \(macName) automatically")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                    Text("\(reason) Pair this Mac again with a six-digit code to resume syncing.")
                        .font(.system(size: 11))
                        .foregroundStyle(SuiteStyle.secondaryText(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                suiteButton("Re-pair Mac", role: .primary) {
                    model.showingAddMirror = true
                    model.addTab = .joinMac
                }
                suiteButton("Dismiss", role: .secondary) {
                    model.detachPhase = .idle
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SuiteStyle.danger(scheme).opacity(scheme == .dark ? 0.14 : 0.08)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SuiteStyle.danger(scheme).opacity(0.4), lineWidth: 1))
    }

    private func statusBox(tint: Color, title: String, detail: String, showCancel: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(tint).frame(width: 8, height: 8).padding(.top, 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SuiteStyle.primaryText(scheme))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if showCancel {
                suiteButton("Cancel", role: .secondary) { onCancelDetach() }
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(scheme == .dark ? 0.14 : 0.08)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }

    private var holdersList: some View {
        VStack(spacing: 6) {
            if model.holders.isEmpty {
                Text("No Macs linked yet. This Mac holds the vault and SecondBrain data.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            } else {
                ForEach(model.holders) { h in
                    holderRow(h)
                }
            }
            if model.activeHolderCount <= 1 {
                Text("At least one Mac must hold the vault and SecondBrain data. Add a mirror before detaching.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !model.isPrimary {
                Text("Detach other Macs from the Primary. To detach the Primary itself, open Settings on that Mac or move Primary first.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func holderRow(_ h: MirrorHolder) -> some View {
        let disabledReason = model.detachDisabledReason(for: h)
        let allowed = disabledReason == nil
        return HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(h.isOnline ? SuiteStyle.ok(scheme) : SuiteStyle.warn(scheme))
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(h.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                    if h.isPrimary { suitePill("Primary", SuiteStyle.accent(scheme)) }
                    if h.isCurrentMac { suitePill("This Mac", SuiteStyle.ok(scheme)) }
                    if !h.isOnline { suitePill("Offline", SuiteStyle.warn(scheme)) }
                    if !model.isPrimary && !h.isPrimary && !h.isCurrentMac {
                        suitePill("Via Primary", SuiteStyle.secondaryText(scheme))
                    }
                }
                HStack(spacing: 8) {
                    Text("\(h.noteCount) notes")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                    Text("\u{00B7}")
                        .foregroundStyle(SuiteStyle.secondaryText(scheme))
                    Text("\(Bytes.text(h.totalBytes)) total")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(SuiteStyle.primaryText(scheme))
                    Text("(Vault \(Bytes.text(h.vaultBytes)), SecondBrain \(Bytes.text(h.deskBytes)))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(SuiteStyle.secondaryText(scheme))
                        .lineLimit(1)
                }
                if !h.address.isEmpty {
                    Text(h.address)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(SuiteStyle.secondaryText(scheme))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let reason = disabledReason, !h.isCurrentMac && h.isPrimary {
                    Text(reason)
                        .font(.system(size: 10))
                        .foregroundStyle(SuiteStyle.warn(scheme))
                }
            }

            Spacer(minLength: 6)

            suiteButton("Detach", role: .destructive) {
                model.confirmDetachTarget = h
            }
            .disabled(!allowed)
            .opacity(allowed ? 1.0 : 0.45)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SuiteStyle.surfaceBg(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SuiteStyle.border(scheme), lineWidth: 1))
    }

    private var addMirrorCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Add a Mac as a mirror")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SuiteStyle.primaryText(scheme))
                Spacer()
                suiteSegments(items: VaultMirrorsViewModel.AddTab.allCases, selection: $model.addTab)
            }

            if model.addTab == .showCode {
                if !model.isPrimary {
                    Text("This Mac is currently a mirror client. Open Settings \u{203A} Vault & Mirrors on the Primary Mac to generate a pairing code.")
                        .font(.system(size: 11))
                        .foregroundStyle(SuiteStyle.secondaryText(scheme))
                } else {
                    if !model.localAddress.isEmpty {
                        HStack(spacing: 6) {
                            Text("Address")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(SuiteStyle.secondaryText(scheme))
                            Text(model.localAddress)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(SuiteStyle.primaryText(scheme))
                                .textSelection(.enabled)
                        }
                    }
                    if let code = model.pairCode, !code.isEmpty {
                        SettingsMaskedCodeView(code: code, controller: model.codeController, onRenew: onOpenCode)
                    } else {
                        HStack {
                            Text("Generate a one-time six-digit code to add another Mac as a mirror.")
                                .font(.system(size: 11))
                                .foregroundStyle(SuiteStyle.secondaryText(scheme))
                            Spacer()
                            suiteButton("Create code", role: .primary) { onOpenCode() }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    if !nearby.isEmpty {
                        ForEach(nearby) { mac in
                            HStack {
                                Text(mac.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(SuiteStyle.primaryText(scheme))
                                Text(mac.link.rawValue)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(SuiteStyle.secondaryText(scheme))
                                Spacer()
                                suiteButton("Link", role: .secondary) {
                                    onJoinMirror(mac, "", model.joinCode)
                                }
                                .disabled(model.joinCode.filter(\.isNumber).count != 6 || model.joinBusy)
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        if staticFields {
                            staticField(placeholder: "Tailscale name or LAN host", text: model.joinAddress)
                            staticField(placeholder: "6-digit code", text: model.joinCode)
                                .frame(width: 110)
                        } else {
                            TextField("Tailscale name or LAN host", text: $model.joinAddress)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                            TextField("6-digit code", text: $model.joinCode)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 110)
                        }
                        suiteButton(model.joinBusy ? "Linking\u{2026}" : "Link mirror", role: .primary) {
                            onJoinMirror(nil, model.joinAddress, model.joinCode)
                        }
                        .disabled(model.joinAddress.trimmed.isEmpty || model.joinCode.filter(\.isNumber).count != 6 || model.joinBusy)
                    }
                    if let err = model.joinError, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(SuiteStyle.danger(scheme))
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SuiteStyle.surfaceBg(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SuiteStyle.border(scheme), lineWidth: 1))
    }

    private func staticField(placeholder: String, text: String) -> some View {
        Text(text.isEmpty ? placeholder : text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(text.isEmpty ? SuiteStyle.secondaryText(scheme).opacity(0.75) : SuiteStyle.primaryText(scheme))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(SuiteStyle.cardBg(scheme)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(SuiteStyle.border(scheme), lineWidth: 1))
    }

    private func suitePill(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(scheme == .dark ? 0.18 : 0.12)))
    }

    private func suiteSegments(items: [VaultMirrorsViewModel.AddTab], selection: Binding<VaultMirrorsViewModel.AddTab>) -> some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let on = selection.wrappedValue == item
                Button { selection.wrappedValue = item } label: {
                    Text(item.rawValue)
                        .font(.system(size: 10.5, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.white : SuiteStyle.secondaryText(scheme))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on ? SuiteStyle.accent(scheme) : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(SuiteStyle.cardBg(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(SuiteStyle.border(scheme), lineWidth: 1))
    }
}

private enum SuiteBtnRole { case primary, secondary, destructive }

@ViewBuilder
private func suiteButton(_ title: String, role: SuiteBtnRole, action: @escaping () -> Void) -> some View {
    SuiteButtonView(title: title, role: role, action: action)
}

private struct SuiteButtonView: View {
    let title: String
    let role: SuiteBtnRole
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(fg)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(bg))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var fg: Color {
        switch role {
        case .primary: return .white
        case .secondary: return SuiteStyle.primaryText(scheme)
        case .destructive: return SuiteStyle.danger(scheme)
        }
    }
    private var bg: Color {
        switch role {
        case .primary: return SuiteStyle.accent(scheme)
        case .secondary: return SuiteStyle.cardBg(scheme)
        case .destructive: return SuiteStyle.danger(scheme).opacity(scheme == .dark ? 0.14 : 0.08)
        }
    }
    private var stroke: Color {
        switch role {
        case .primary: return SuiteStyle.accent(scheme)
        case .secondary: return SuiteStyle.border(scheme)
        case .destructive: return SuiteStyle.danger(scheme).opacity(0.45)
        }
    }
}

/// Live Settings › Vault & Mirrors panel bound to Engine.
struct VaultMirrorsPanel: View {
    @EnvironmentObject var e: Engine
    @StateObject private var model = VaultMirrorsViewModel()

    var body: some View {
        VaultMirrorsSectionView(
            model: model,
            nearby: e.nearby,
            onSyncNow: {
                Task {
                    e.link?.refreshOwnInventory()
                    await e.link?.syncNow()
                    e.reindex()
                    model.syncFromEngine(e)
                }
            },
            onOpenCode: {
                e.showCode()
                model.syncFromEngine(e)
            },
            onJoinMirror: { mac, addr, code in
                model.joinError = nil
                model.joinBusy = true
                Task {
                    do {
                        try await e.link?.join(mac, address: addr.trimmed, code: code)
                        await e.link?.syncNow()
                        e.reindex()
                        model.joinCode = ""
                        model.joinAddress = ""
                        model.syncFromEngine(e)
                    } catch {
                        model.joinError = error.localizedDescription
                    }
                    model.joinBusy = false
                }
            },
            onStartDetach: { holder in
                guard let link = e.link else { return }
                model.startDetach(holder, using: link) {
                    e.reindex()
                    model.syncFromEngine(e)
                }
            },
            onCancelDetach: {
                model.cancelDetach()
            },
            onResumeJournal: {
                guard let store = e.store else { return }
                Task { @MainActor in
                    do {
                        let holding: URL
                        if let link = e.link {
                            holding = try await link.resumeInterruptedDetach()
                        } else {
                            holding = try DataStore.resumeInterruptedDetach(paths: store.paths)
                        }
                        model.pendingJournal = nil
                        model.detachPhase = .completed(macName: e.link?.info.name ?? "This Mac", holdingFolder: holding, verifiedPeers: [])
                        model.syncFromEngine(e)
                    } catch {
                        model.detachPhase = .blocked(macName: e.link?.info.name ?? "This Mac", reason: error.localizedDescription)
                    }
                }
            },
            onRollbackJournal: {
                guard let store = e.store else { return }
                Task { @MainActor in
                    do {
                        if let link = e.link {
                            try await link.rollbackInterruptedDetach()
                        } else {
                            try DataStore.rollbackInterruptedDetach(paths: store.paths)
                        }
                        model.pendingJournal = nil
                        model.detachPhase = .cancelled(macName: e.link?.info.name ?? "This Mac")
                        e.reindex()
                        model.syncFromEngine(e)
                    } catch let err as DetachError {
                        if case .rejoinFailed(let reason) = err {
                            model.pendingJournal = nil
                            model.detachPhase = .rejoinFailed(macName: e.link?.info.name ?? "This Mac", reason: reason)
                            e.reindex()
                            model.syncFromEngine(e)
                        } else {
                            model.detachPhase = .blocked(macName: e.link?.info.name ?? "This Mac", reason: err.localizedDescription)
                        }
                    } catch {
                        model.detachPhase = .blocked(macName: e.link?.info.name ?? "This Mac", reason: error.localizedDescription)
                    }
                }
            }
        )
        .onAppear {
            e.link?.refreshOwnInventory()
            model.syncFromEngine(e)
        }
        .onChange(of: e.fleet) { _, _ in model.syncFromEngine(e) }
        .onChange(of: e.pairCode) { _, _ in model.syncFromEngine(e) }
        .onChange(of: e.sync) { _, _ in model.syncFromEngine(e) }
    }
}
