import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaMLX
import NuzevaConnect

/// The chosen model as the connection finder sees it. This Mac's model is used first, then the Primary's.
struct EngineSynthesizer: BrainSynthesizer {
    let engine: Engine
    func generate(system: String, prompt: String, max: Int) async throws -> (text: String, model: String) { let g = try await engine.generate(system: system, prompt: prompt, max: max); return (g.text, g.model) }
}

/// Connections. An analysis runs only when you press Analyze: nothing schedules it, and no other Mac can ask for it.
extension Engine {
    public var openInsights: [Insight] { insights.filter { $0.status != .dismissed } }
    /// News kept in memory, as items.
    private func newsItems() -> [BrainItem] { ranked.prefix(200).map { BrainItem(id: $0.story.url, kind: .news, title: $0.story.title, date: $0.story.published ?? Date(), text: $0.story.title + "\n" + $0.story.summary, folder: "") } }

    public func startAnalysis(useModel: Bool = true) { guard analysisJob == nil else { return }; analysis = AnalysisProgress(done: 0, total: 0, stage: "Reading the Brain"); analysisJob = Task { do { _ = try await analyze(useModel: useModel) } catch is CancellationError { analysisNote = "Stopped. Nothing was changed." } catch { say(error.localizedDescription, bad: true) }; analysis = nil; analysisJob = nil } }
    public func stopAnalysis() { analysisJob?.cancel() }

    @discardableResult func analyze(useModel: Bool = true) async throws -> AnalysisResult {
        let s = try need(), ix = index, news = newsItems(), rules = connectionRules, file = paths.file("connections.sqlite"), find = search
        var model: EngineSynthesizer?
        if useModel { if answerer != nil || answerModel != nil { model = EngineSynthesizer(engine: self) } else if await primaryModel() != nil { model = EngineSynthesizer(engine: self) } }
        // Cancelling must reach the reading as well, which runs away from the main thread.
        let read = Task.detached(priority: .utility) { () throws -> ConnectionGraph in
            let items = BrainItems.make(ix, extra: news), stop = { Task.isCancelled }
            let f = try CandidateIndex(file).update(items, cancelled: stop)
            let close = rules.contains { $0.type == .closeInMeaning && $0.enabled } ? (find?.suggestedPairs(ix, minimum: 0.55, limit: 200) ?? []).map { ($0.0, $0.1, Double($0.2)) } : []
            return try ConnectionGraph(items, f.features, rules: rules, close: close, cancelled: stop)
        }
        let g = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
        let r = try await Synthesis.run(g, rules: rules, with: model) { p in await MainActor.run { self.analysis = p } }
        try Task.checkCancellation()
        // A note may have been made secret while this ran.
        let secret = secretPaths, ok = r.insights.filter { Insights.unreadable([$0], secret: secret).isEmpty }
        let x = Insights.settle(ok, stored: s.desk.all(Insight.self)); try s.desk.put(x.put); for d in x.drop { try forget(d, s) }; loadDesk(Insight.kind)
        analysisNote = "\(r.items) items read, \(r.clusters) groups, \(x.put.count) connections. " + (r.model.isEmpty ? "No model was used." : "Written by \(r.model)." + (r.discarded > 0 ? " \(r.discarded) dropped because a quote did not match its source." : "")) + (r.problem.map { " \($0)" } ?? ""); return r
    }

    private var secretPaths: Set<String> { Set(index.notes.values.filter { $0.privacy == .secret }.map(\.path)) }
    /// Empties a record before it is deleted, so its quotes do not stay behind in the desk file or on another Mac.
    private func forget(_ i: Insight, _ s: DataStore) throws { var e = i; e.title = ""; e.conclusion = ""; e.why = ""; e.items = []; e.evidence = []; try s.desk.put(e); try s.desk.delete(Insight.self, i.id) }
    /// Findings that quote a note which has become secret are removed.
    func dropUnreadableInsights() { guard canWrite, let s = store, s.isReady else { return }; let l = Insights.unreadable(insights, secret: secretPaths); guard !l.isEmpty else { return }; for i in l { try? forget(i, s) }; loadDesk(Insight.kind) }

    public func dismiss(_ i: Insight) { var i = i; i.status = .dismissed; put(i) }
    /// Writes a new note that links to its sources. The notes it cites are not touched.
    @discardableResult public func saveInsight(_ i: Insight) throws -> String {
        let s = try need(); if i.status == .saved, !i.notePath.isEmpty, s.vault.exists(i.notePath) { return i.notePath }
        guard Insights.unreadable([i], secret: secretPaths).isEmpty else { throw NuzevaError("This cites a note that is secret now, so it cannot be saved.") }
        let p = try save(Insights.note(i), to: s.vault.newPath(folder: Insights.folder, title: i.title), expected: nil); var i = i; i.status = .saved; i.notePath = p; try s.desk.put(i); loadDesk(Insight.kind); return p
    }

    // MARK: Rules
    public func moveRule(_ r: ConnectionRule, up: Bool) { let l = ConnectionRules.move(r.id, up: up, in: connectionRules); guard !l.isEmpty else { return }; attempt { try need().desk.put(l) }; loadDesk(ConnectionRule.kind) }
    public func addRule(_ text: String) throws { let t = text.trimmed; guard t.count > 5 else { throw NuzevaError("Write what to look for in a few words.") }; put(ConnectionRule(name: t.clipped(40), type: .customLens, priority: 75, minStrength: 0.5, text: t)) }
    /// Forgets every change to the built-in rules. Rules you wrote stay.
    public func resetRules() { for r in ConnectionRules.builtIn { delete(r) } }
}
