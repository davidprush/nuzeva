import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaLibrary
import NuzevaYTT

/// The YTT page's actions. The work itself is in NuzevaYTT; this connects it to the running node.
extension Engine {
    public var yttService: YTTService? { store.map { YTTService(store: $0) } }
    /// Downloads and schedules run where the vault lives: the Primary, or a client while the Primary is away.
    public var yttRunsHere: Bool { isPrimary || !sync.connected }

    public func reloadYTT() { loadDesk(YTTSource.kind); loadDesk(YTTSettings.kind); loadDesk(YTTSavedSearch.kind) }

    /// Called once a minute from the engine loop, which also runs in "nuzeva serve".
    public func runYTTDue(now: Date) async {
        guard let y = yttService, !yttBusy else { return }
        try? await y.adoptLibraryChannels(channels)
        let notes = await y.runDue(now: now)
        if !notes.isEmpty { reloadYTT(); reindex() }
    }

    public func yttGrab(_ ref: String, _ o: YTTService.GrabOptions) async -> YTTOutcome {
        guard let y = yttService else { return YTTOutcome(ok: false, message: "Nuzeva is not set up yet.") }
        guard canWrite else { return YTTOutcome(ok: false, message: "The Primary is being moved. Try again in a moment.") }
        yttBusy = true; defer { yttBusy = false }
        let r = await y.grab(ref, o); reloadYTT(); reindex(); return r
    }
    public func yttRun(_ id: String? = nil) async -> YTTOutcome {
        guard let y = yttService else { return YTTOutcome(ok: false, message: "Nuzeva is not set up yet.") }
        yttBusy = true; defer { yttBusy = false }
        let r = id == nil ? await y.runAll() : await y.sync(id!); reloadYTT(); reindex(); return r
    }
    public func yttChange(_ f: @escaping @Sendable (YTTService) async throws -> Void) {
        guard let y = yttService else { return }
        attempt { try await f(y); await MainActor.run { self.reloadYTT() } }
    }

    /// Every transcript in the vault, read from disk so the list matches the adopted notes exactly.
    public func yttItems() async -> [(YTTItem, Transcript)] {
        guard let v = store?.vault else { return [] }
        let notes = visibleNotes.filter(\.isTranscript)
        return await Task.detached(priority: .userInitiated) {
            notes.compactMap { n -> (YTTItem, Transcript)? in
                guard let text = try? v.text(n.path) else { return nil }
                let t = Transcript(note: n, text: text)
                return (YTTSearch.item(note: n, text: text, lines: t.lines.count), t)
            }
        }.value
    }
}
