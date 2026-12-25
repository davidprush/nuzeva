import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaLibrary
import NuzevaLink
import NuzevaYTT

/// One thing to do with the queue. Clients send it to the Primary as it is.
public struct YTTAsk: Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case grab, run, runAll, test, retry, reset }
    public var kind: Kind
    /// A source id, or a video id for retry.
    public var id = ""
    public var url = "", options = YTTService.GrabOptions(), since: String?, only: Set<String>?
    public init(_ k: Kind, id: String = "") { kind = k; self.id = id }
}

/// The YTT page's actions. The work itself is in NuzevaYTT; this connects it to the running node.
extension Engine {
    public var yttService: YTTService? { yttCore }
    /// Every download runs on the Primary, so YouTube sees one Mac, one rate and one optional sign-in.
    public var yttRunsHere: Bool { isPrimary }

    func openYTT(_ s: DataStore) {
        let y = YTTService(store: s, transport: yttTransport, pace: yttPace, auth: { [paths] in .load(from: paths.file("ui.json")) }); yttCore = y; yttStatus = YTTStatus()
        Task { await y.onChange { [weak self] st in Task { @MainActor [weak self] in if let self, self.yttCore === y, self.isPrimary, st != self.yttStatus { self.yttStatus = st } } } }
    }
    func closeYTT() { if let y = yttCore { Task { await y.onChange(nil); await y.setHalted(true) } }; yttCore = nil; yttTickets = []; yttResults = [:] }

    public func reloadYTT() { loadDesk(YTTSource.kind); loadDesk(YTTSettings.kind); loadDesk(YTTSavedSearch.kind) }

    /// Called once a minute from the engine loop, which also runs in "nuzeva serve".
    public func runYTTDue(now: Date) async {
        guard let y = yttService, yttRunsHere, !yttDueRunning else { return }
        yttDueRunning = true; defer { yttDueRunning = false }
        await y.setHalted(false); try? await y.adoptLibraryChannels(channels)
        let notes = await y.runDue(now: now)
        if !notes.isEmpty { reloadYTT(); reindex() }
    }

    /// Does one thing with the queue, here or on the Primary.
    public func ytt(_ a: YTTAsk) async -> YTTOutcome {
        guard let y = yttService else { return YTTOutcome(ok: false, message: "Nuzeva is not set up yet.") }
        guard canWrite else { return YTTOutcome(ok: false, message: "The Primary is being moved. Try again in a moment.") }
        yttAsks += 1; yttBusy = true; defer { yttAsks -= 1; yttBusy = yttAsks > 0 }
        guard yttRunsHere else { return await askPrimaryYTT(a) }
        await y.setHalted(false)
        let r: YTTOutcome
        switch a.kind {
        case .grab: r = await y.grab(a.url, a.options)
        case .run: r = await y.sync(a.id, since: a.since)
        case .runAll: r = await y.runAll(only: a.only)
        case .test: r = await y.test(a.id)
        case .retry: r = await y.retry(a.id.isEmpty ? nil : a.id)
        case .reset: r = await y.resetCooldowns()
        }
        reloadYTT(); if !r.saved.isEmpty { reindex() }; return r
    }
    /// The Primary answers at once with a ticket, so a long run does not hold up the link. The result is collected when it is ready.
    private func askPrimaryYTT(_ a: YTTAsk) async -> YTTOutcome {
        guard sync.connected, let l = link else { return YTTOutcome(ok: false, message: "YouTube downloads run on the Primary, and the Primary cannot be reached now.") }
        do {
            let t = try await l.askPrimary(LinkMessage("ytt.do", body: try Coding.encoder.encode(a))).args["ticket"]?.string ?? ""; var missed = 0
            while true {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                do {
                    let r = try await l.askPrimary(LinkMessage("ytt.result", .object(["ticket": .string(t)]))); missed = 0
                    if r.args["done"]?.bool == true { await l.syncNow(); reloadYTT(); reindex(); await pullYTT(); return try Coding.decoder.decode(YTTOutcome.self, from: r.body) }
                } catch { missed += 1; if missed >= 5 { throw error } }
                await pullYTT()
            }
        } catch { let m = error.localizedDescription; return YTTOutcome(ok: false, message: m.contains("Unknown request") ? "The Primary runs an older Nuzeva. Update it, because YouTube downloads run there." : "The Primary did not finish this: \(m)") }
    }
    /// Copies the Primary's queue to this Mac's page.
    public func pullYTT() async {
        if yttRunsHere { if let s = await yttService?.status(), s != yttStatus { yttStatus = s }; return }
        guard sync.connected, let r = try? await link?.askPrimary(LinkMessage("ytt.status")), let s = try? Coding.decoder.decode(YTTStatus.self, from: r.body), s != yttStatus else { return }
        yttStatus = s
    }
    /// The Primary's side.
    func answerYTT(_ m: LinkMessage) async throws -> LinkMessage? {
        guard m.op.hasPrefix("ytt."), isPrimary else { return nil }
        switch m.op {
        case "ytt.do":
            let a = try Coding.decoder.decode(YTTAsk.self, from: m.body), t = UUID().uuidString; yttTickets.insert(t)
            Task { let r = await self.ytt(a); if self.yttTickets.contains(t) { self.yttResults[t] = r }; try? await Task.sleep(nanoseconds: 600_000_000_000); self.yttTickets.remove(t); self.yttResults[t] = nil }
            return LinkMessage("ok", .object(["ticket": .string(t)]))
        case "ytt.result":
            let t = m.args["ticket"]?.string ?? ""; guard yttTickets.contains(t) else { throw NuzevaError("That run is no longer known.") }
            guard let r = yttResults[t] else { return LinkMessage("ok", .object(["done": .bool(false)])) }
            return LinkMessage("ok", .object(["done": .bool(true)]), body: try Coding.encoder.encode(r))
        case "ytt.status": guard let y = yttService else { return nil }; return LinkMessage("ok", body: try Coding.encoder.encode(await y.status()))
        default: return nil
        }
    }

    public func yttGrab(_ ref: String, _ o: YTTService.GrabOptions) async -> YTTOutcome { var a = YTTAsk(.grab); a.url = ref; a.options = o; return await ytt(a) }
    public func yttRun(_ id: String? = nil, since: String? = nil) async -> YTTOutcome { var a = YTTAsk(id == nil ? .runAll : .run, id: id ?? ""); a.since = since; return await ytt(a) }
    /// The Library's channel sync. It runs the same sources through the same queue.
    @discardableResult public func syncTranscripts() async throws -> String {
        let on = channels.filter(\.enabled); guard !on.isEmpty, let y = yttService else { return "No channels" }
        try await y.adoptLibraryChannels(channels); reloadYTT()
        var a = YTTAsk(.runAll); a.only = Set(on.compactMap { YTRefs.parse($0.url, preferPlaylist: true).map { "\($0.kind.rawValue):\($0.id)" } })
        let r = await ytt(a); guard r.ok || !r.saved.isEmpty else { throw NuzevaError(r.message) }
        for var c in on { c.lastSync = Date(); put(c) }
        return r.message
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
