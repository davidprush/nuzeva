import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaFeeds
import NuzevaHazards
import NuzevaMarkets
import NuzevaLibrary

extension Engine {
    /// Rules run on the Primary only, so nothing fires twice.
    func runDue(now: Date) async { for a in automations where a.isDue(now: now) && (a.action != .writeBrief || worldIsIn(now)) { await run(a, now: now) } }

    /// The first brief after a start waits for news and hazards, up to a minute.
    private func worldIsIn(_ now: Date) -> Bool { (world.storiesAt != nil && world.hazardsAt != nil) || now.timeIntervalSince(openedAt) > 60 }
    public func run(_ rule: Automation, now: Date = Date()) async {
        guard setRules(rule.id, true) else { return }; defer { _ = setRules(rule.id, false) }
        var a = rule; a.lastRun = now
        func fresh(_ ids: [String]) -> Set<String> { let new = Set(ids).subtracting(a.seen); a.seen = Array((ids + a.seen).prefix(400)); return new }
        do {
            switch a.action {
            case .refreshNews: await refreshNews(); a.lastNote = "\(world.stories.count) stories, \(world.feedsOK.count) of \(feeds.filter(\.enabled).count) feeds"
            case .breakingNews:
                let words = a.words.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let hits = ranked.map(\.story).filter { s in words.isEmpty ? Ranker.isBreaking(s, now: now) : words.contains { s.title.lowercased().contains($0) } }, new = fresh(hits.map(\.url))
                for s in hits.filter({ new.contains($0.url) }).prefix(3) { post(s.title, s.source, level: "warn", link: s.url) }; a.lastNote = "\(new.count) new"
            case .writeBrief: try await writeBrief(model: !local.modelsOnRequestOnly && answerModel != nil); a.lastNote = "Brief written"
            case .saveHistory: try saveHistory(note: ""); a.lastNote = "Saved"
            case .priceMove:
                await refreshQuotes(); let limit = a.threshold <= 0 ? 2 : a.threshold, only = Set(a.words.uppercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
                let hits = world.quotes.filter { abs($0.percent) >= limit && (only.isEmpty || only.contains($0.symbol)) }, new = fresh(hits.map { "\($0.symbol)-\(Clock.day(now))" })
                for q in hits where new.contains("\(q.symbol)-\(Clock.day(now))") { post("\(label(q.symbol)) moved \(Fmt.percent(q.percent))", "Now \(Fmt.price(q.price))", level: "warn", link: "MARKETS") }; a.lastNote = "\(new.count) new"
            case .reminder: post(a.message.isEmpty ? a.name : a.message, ""); a.lastNote = "Sent"
            case .quake, .volcano, .storm:
                if (world.hazardsAt.map { now.timeIntervalSince($0) } ?? 9999) > 240 { await refreshHazards() }
                let kind: HazardKind = a.action == .quake ? .quake : a.action == .volcano ? .volcano : .storm
                let hits = world.hazards.filter { h in h.kind == kind && now.timeIntervalSince(h.at) < 86400 * 2 && HazardFetcher.inRegion(h, a.region) && (kind == .quake ? (h.magnitude ?? 0) >= a.threshold : kind == .storm ? (h.windKt ?? 0) >= a.threshold : h.severity >= .elevated) }, new = fresh(hits.map(\.id))
                for h in hits.filter({ new.contains($0.id) }).prefix(4) { post("\(h.measure.uppercased()) \(h.title)", "\(HazardSource.all.first { $0.id == h.source }?.name ?? h.source), \(Clock.ago(h.at))", level: h.severity == .severe ? "bad" : "warn", link: "GLOBE") }; a.lastNote = "\(new.count) new"
            case .autoArchive:
                let hits = ranked.filter { $0.score >= (a.threshold <= 0 ? 10 : a.threshold) }.prefix(5), new = fresh(hits.map(\.story.url)); for r in hits where new.contains(r.story.url) && !saved.contains(where: { $0.url == r.story.url }) { try saveStory(r.story) }; a.lastNote = "\(new.count) saved"
            case .transcriptSync: a.lastNote = try await syncTranscripts()
            case .snapshot: try await snapshot("nightly"); a.lastNote = "Verified"
            }
        } catch { a.lastNote = "Failed: \(error.localizedDescription)" }
        // The rule may have been edited while it ran, so only the results are written.
        if var cur = store?.desk.get(Automation.self, a.id) { cur.lastRun = a.lastRun; cur.lastNote = a.lastNote; cur.seen = a.seen; put(cur) }
    }

    public func hazardLines(_ n: Int = 4) -> [String] { world.hazards.filter { $0.severity >= .elevated && Date().timeIntervalSince($0.at) < 86400 * 3 }.sorted { ($0.severity, $0.at) > ($1.severity, $1.at) }.prefix(n).map { "\($0.measure) \($0.title)" } }
    /// The plain brief always works. With a model, only the opening text is rewritten and it says which model wrote it.
    public func writeBrief(model: Bool) async throws {
        _ = try need()
        let q = watch.prefix(5).compactMap { w in quote(w.id).map { "\(label(w.id)) \(Fmt.price($0.price)) (\(Fmt.percent($0.percent)))" } }
        var b = BriefBuilder.plain(top: ranked, hazards: hazardLines(), quotes: q, tasks: openTasks.prefix(5).map(\.title), notes: visibleNotes.filter { !$0.isTranscript && $0.privacy != .secret }.prefix(3).map(\.title), name: prefs.displayName)
        if model {
            let facts = b.sections.map { "\($0.title):\n" + $0.items.map { "- \($0)" }.joined(separator: "\n") }.joined(separator: "\n\n")
            let g = try await generate(system: "You write a short morning brief in plain English. Use only the facts given. Do not add anything else. Four or five sentences. No lists, no headings.", prompt: facts, max: 260); b.text = g.text; b.origin = "mlx:\(g.model)"
        }
        put(b)
    }
    public func saveHistory(note: String) throws { let s = try need(); try s.desk.put(HistoryEntry(brief: brief?.text ?? "", headlines: ranked.prefix(12).map { SavedHeadline(title: $0.story.title, url: $0.story.url, source: $0.story.source) }, note: note)); loadDesk("history") }

    @discardableResult public func syncTranscripts() async throws -> String {
        guard let tool = YtDlp.find() else { throw NuzevaError("yt-dlp is not on this Mac. Install it with Homebrew, or import caption files instead.") }
        let on = channels.filter(\.enabled); guard !on.isEmpty else { return "No channels" }
        var n = 0, bad = 0, have = Set(index.notes.values.filter(\.isTranscript).compactMap { FrontMatter(text($0.path)).string("video_id") })
        for var c in on {
            do {
                for v in try await YtDlp.fetch(c.url, tool: tool, skip: have) { if let s = store, try TranscriptNotes.save(TranscriptNotes.note(id: v.id, title: v.title, channel: v.channel, published: v.published, duration: v.duration, origin: v.auto ? "yt-dlp-auto" : "yt-dlp", lines: v.lines), id: v.id, title: v.title, channel: v.channel, vault: s.vault, have: have) != nil { n += 1; have.insert(v.id) } }
                c.lastSync = Date(); put(c)
            } catch { bad += 1; if on.count == 1 { throw error } }
        }
        reindex(); return "\(n) new" + (bad > 0 ? ", \(bad) channels failed" : "")
    }
    public func importCaptions(_ u: URL, channel: String) throws -> String {
        let l = Captions.parse(try String(contentsOf: u, encoding: .utf8)); guard !l.isEmpty else { throw NuzevaError("No caption lines were found in \(u.lastPathComponent).") }
        let t = u.deletingPathExtension().lastPathComponent, id = "file-\(Hash.sha256(Data(t.utf8)).prefix(10))", s = try need()
        let have = Set(index.notes.values.filter(\.isTranscript).compactMap { FrontMatter(text($0.path)).string("video_id") })
        guard let p = try TranscriptNotes.save(TranscriptNotes.note(id: id, title: t, channel: channel, published: Clock.day(), duration: l.last?.seconds ?? 0, origin: "file", lines: l), id: id, title: t, channel: channel, vault: s.vault, have: have) else { throw NuzevaError("\(t) is already in the library.") }
        reindex(); return p
    }
}
