import SwiftUI
import NuzevaCore
import NuzevaLibrary
import NuzevaYTT

/// Schedules: each followed channel and playlist has its own schedule, off until switched on.
struct YTTSchedulesView: View {
    @EnvironmentObject var e: Engine
    var body: some View { Columns([
        Col("Schedules", min: 520, weight: 1.6, main: true) { Panel("Schedules", "per channel and playlist \u{00B7} off by default", pad: false) {
            if e.yttSources.isEmpty { Empty("Schedules appear here once YTT follows a channel or playlist.") } else { Scroll { ForEach(e.yttSources) { s in YTTScheduleRow(source: s); Rule() } }.padding(6) } } },
        Col("Status", min: 260, weight: 0.6) { Panel("Schedule status", e.isPrimary ? "runs on this Primary" : "runs on the Primary") { VStack(alignment: .leading, spacing: 8) {
            Small(e.isPrimary ? "The Primary checks schedules every minute, including when it runs headless with nuzeva serve and no window is open." : "Schedules run on the Primary. Changes made here sync to it.")
            if e.yttSettings.pausedAll { Pill("All paused", C.amber) }
            ForEach(e.yttSources.filter(\.scheduleOn)) { s in Line(title: s.title, sub: YTTSchedule.summary(s), trail: s.paused ? "paused" : YTTSchedule.next(s, now: Date()).map { Clock.format($0, "EEE HH:mm") } ?? "\u{2014}", dot: s.paused ? C.amber : C.green, lines: 1) }
            if e.yttSources.filter(\.scheduleOn).isEmpty { Small("No schedule is switched on.") }
            Spacer(minLength: 0) } } }
    ]) }
}

struct YTTScheduleRow: View {
    @EnvironmentObject var e: Engine
    let source: YTTSource
    @State private var d: YTTSource?
    @State private var every = ""
    @State private var times = ""
    @State private var error: String?
    var x: YTTSource { d ?? source }
    var dirty: Bool { d != nil && d != source }
    var body: some View { VStack(alignment: .leading, spacing: 5) {
        HStack { Text(x.title).font(.ui(12.5, .semibold)).foregroundStyle(C.text).lineLimit(1); Spacer(); Pill(x.scope, x.isPlaylist ? C.purple : C.red); if x.paused { Pill("paused", C.amber) } }
        Flow(gap: 6) {
            Check("On", Binding(get: { x.scheduleOn }, set: { v in var n = x; n.scheduleOn = v; save(n) })).fixedSize()
            Picker("", selection: Binding(get: { x.mode }, set: { v in var n = x; n.mode = v; d = n })) { Text("Interval").tag("interval"); Text("Clock").tag("clock"); Text("Window").tag("window") }.labelsHidden().frame(width: 110).accessibilityLabel("Mode for \(x.title)")
            if x.mode == "window" {
                Field("08:00", bind(\.windowStart), mono: true).frame(width: 64); Small("to"); Field("22:00", bind(\.windowEnd), mono: true).frame(width: 64)
                Picker("", selection: Binding(get: { x.windowBy }, set: { v in var n = x; n.windowBy = v; d = n })) { Text("every").tag("every"); Text("at").tag("times") }.labelsHidden().frame(width: 80)
            }
            if x.mode == "interval" || (x.mode == "window" && x.windowBy != "times") { Field("minutes", $every, mono: true) { commit() }.frame(width: 80); Small("min") }
            else { Field("07:30, 18:00", $times, mono: true) { commit() }.frame(width: 150) }
            if x.mode != "interval" { Field("Time zone", bind(\.timezone), mono: true).frame(width: 170) }
            Btn("Save", .main) { commit() }.disabled(!dirty)
        }
        if x.mode != "interval" { HStack(spacing: 4) { ForEach(YTTDays.all, id: \.self) { day in let on = x.days.contains(day)
            Button { var n = x; if on { n.days.removeAll { $0 == day } } else { n.days.append(day) }; d = n } label: { Text(YTTDays.short[day] ?? day).font(.mono(9.5)).foregroundStyle(on ? C.blue : C.sub).padding(.horizontal, 6).frame(height: 20).background(on ? C.selected : C.tile).overlay(Rectangle().strokeBorder(C.border)) }.buttonStyle(.plain).accessibilityLabel("\(day) for \(x.title)").accessibilityValue(on ? "on" : "off") } }
            if x.days.isEmpty { Small("every day") } }
        Small("\(YTTSchedule.summary(x)) \u{00B7} next \(nextText(source))\(lastText(source))")
        if let error { Small(error, C.red) }
    }.padding(.vertical, 6).padding(.horizontal, 4)
        .onAppear { every = "\(source.everyMinutes)"; times = source.times.joined(separator: ", ") }
        .onChange(of: source) { if d == nil || d == source { d = nil; every = "\(source.everyMinutes)"; times = source.times.joined(separator: ", ") } }
    }
    func lastText(_ s: YTTSource) -> String { s.lastRun.map { " \u{00B7} last run \(Clock.ago($0)): \(s.lastNote)" } ?? "" }
    func nextText(_ s: YTTSource) -> String { YTTSchedule.next(s, now: Date()).map { Clock.format($0, "EEE d MMM HH:mm") } ?? "\u{2014}" }
    func bind(_ k: WritableKeyPath<YTTSource, String>) -> Binding<String> { Binding(get: { x[keyPath: k] }, set: { v in var n = x; n[keyPath: k] = v; d = n }) }
    func commit() {
        var n = x
        if let m = Int(every.trimmed) { n.everyMinutes = m } else if n.mode == "interval" { error = "Every must be a number of minutes."; return }
        if n.mode == "clock" || (n.mode == "window" && n.windowBy == "times") { guard let t = YTTSchedule.parseTimes(times) else { error = "Times must look like 07:30, 18:00."; return }; n.times = t }
        save(n)
    }
    func save(_ n: YTTSource) {
        switch YTTSchedule.check(n) {
        case .failure(let err): error = err.localizedDescription; d = n
        case .success(let ok): error = nil; d = nil; e.yttChange { _ = try await $0.saveSchedule(ok) }
        }
    }
}

/// Advanced search: channel, date, duration, source, language, tags, phrase / boolean / field, saved searches.
struct YTTSearchView: View {
    @EnvironmentObject var e: Engine
    let all: [(YTTItem, Transcript)]
    @Binding var seed: YTTFilters?
    let open: (String, Int?) -> Void
    @State private var f = YTTFilters()
    @State private var dmin = ""
    @State private var dmax = ""
    @State private var tagText = ""
    @State private var saveName = ""
    @State private var hits: [YTTHit] = []
    @State private var ran = false
    var channels: [String] { Array(Set(all.map(\.0.channel))).sorted() }
    var body: some View { Columns([
        Col("Advanced search", min: 420, weight: 1.3, main: true) { Panel("Advanced search", "channel, date, duration, source, language, tags, phrase / boolean / field", pad: false) { VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Field("Phrase, AND / OR / NOT, or field: title:official", $f.query) { run() }
                Flow(gap: 6) {
                    Picker("", selection: $f.channel) { Text("All channels").tag(""); ForEach(channels, id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(width: 170).accessibilityLabel("Channel")
                    Field("From YYYY-MM-DD", $f.dateFrom, mono: true).frame(width: 130); Field("To YYYY-MM-DD", $f.dateTo, mono: true).frame(width: 130)
                    Field("Min sec", $dmin, mono: true).frame(width: 70); Field("Max sec", $dmax, mono: true).frame(width: 70)
                    Field("Source (yt-dlp-auto)", $f.source).frame(width: 150); Field("Language", $f.language, mono: true).frame(width: 80); Field("Tags (comma)", $tagText).frame(width: 120)
                    Picker("", selection: $f.sort) { Text("Sort by date").tag("date"); Text("Sort by relevance").tag("relevance") }.labelsHidden().frame(width: 150).accessibilityLabel("Sort")
                    Btn("Search", .main) { run() }; Btn("Clear") { f = YTTFilters(); dmin = ""; dmax = ""; tagText = ""; hits = []; ran = false }
                }
                HStack(spacing: 6) { Field("Save this search as\u{2026}", $saveName).frame(maxWidth: 260); Btn("Save search") { let n = saveName; let g = current(); e.yttChange { try await $0.saveSearch(n, g) }; saveName = "" }.disabled(saveName.trimmed.isEmpty) }
            }.padding(8)
            Rule()
            if !ran { Empty("Set filters and search", "\(all.count) transcripts can be searched.") }
            else if hits.isEmpty { Empty("No transcripts match those filters.") }
            else { Scroll { ForEach(hits) { h in Line(title: h.item.title, sub: "\(h.item.channel) \u{00B7} \(h.item.published)\(h.line.flatMap { i in h.item.lines > 0 ? all.first { $0.0.path == h.item.path }?.1.lines.first { $0.id == i }?.stamp : nil }.map { " \u{00B7} " + $0 } ?? "") \u{00B7} \(h.snippet.clipped(120))", dot: C.red) { open(h.item.path, h.line) }; Rule() } }.padding(4) }
        } } },
        Col("Saved searches", min: 240, weight: 0.5) { savedPanel }
    ]).onAppear { takeSeed() }.onChange(of: seed) { takeSeed() } }
    var savedPanel: some View { Panel("Saved searches", "\(e.yttSearches.count)", pad: false) {
        if e.yttSearches.isEmpty { Empty("No saved searches yet", "Save one from Advanced search.") } else { Scroll { ForEach(e.yttSearches) { s in
            VStack(alignment: .leading, spacing: 3) { Line(title: s.name, sub: s.filters.summary, dot: C.cyan, lines: 2)
                HStack(spacing: 4) { Btn("Run", .main) { f = s.filters; dmin = s.filters.durationMinS.map(String.init) ?? ""; dmax = s.filters.durationMaxS.map(String.init) ?? ""; tagText = s.filters.tags.joined(separator: ","); run() }; Btn("Delete", .danger) { e.yttChange { try await $0.deleteSearch(s.id) } } }.padding(.horizontal, 7).padding(.bottom, 5) }
            Rule() } }.padding(4) } } }
    func takeSeed() { if let g = seed { f = g; dmin = g.durationMinS.map(String.init) ?? ""; dmax = g.durationMaxS.map(String.init) ?? ""; tagText = g.tags.joined(separator: ","); seed = nil; run() } }
    func current() -> YTTFilters { var g = f; g.durationMinS = Int(dmin.trimmed); g.durationMaxS = Int(dmax.trimmed); g.tags = tagText.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }; return g }
    func run() { hits = YTTSearch.run(all, filters: current()); ran = true }
}

/// Advanced: source health, queue detail and saved searches.
struct YTTAdvancedView: View {
    @EnvironmentObject var e: Engine
    let all: [(YTTItem, Transcript)]
    let apply: (YTTFilters) -> Void
    var body: some View { let items = all.map(\.0), rail = YTTInbox.rail(items, sources: e.yttSources)
        Columns([
            Col("Source health", min: 380, weight: 1.2, main: true) { Panel("Source health", "notes per channel and playlist", pad: false) { VStack(spacing: 0) {
                HStack { Label2("Source").frame(maxWidth: .infinity, alignment: .leading); Label2("Notes").frame(width: 60, alignment: .trailing); Label2("State").frame(width: 90, alignment: .trailing) }.padding(.horizontal, 10).padding(.vertical, 5); Rule()
                let rows = rail.channels + rail.playlists
                if rows.isEmpty { Empty("No channels or playlists yet", "Add one in Channels.") } else { Scroll { ForEach(rows) { r in let s = e.yttSources.first { ($0.isPlaylist ? "playlist:" : "channel:") + ($0.isPlaylist ? $0.key : $0.title) == r.key }
                    HStack { Text(r.label).font(.ui(12.5)).foregroundStyle(C.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading); Text("\(r.count)").font(.mono(11)).foregroundStyle(C.sub).frame(width: 60, alignment: .trailing)
                        Text(s == nil ? "not followed" : s!.paused ? "paused" : s!.scheduleOn ? "scheduled" : "followed").font(.mono(10.5)).foregroundStyle(s?.paused == true ? C.amber : C.sub).frame(width: 90, alignment: .trailing) }.padding(.horizontal, 10).padding(.vertical, 5)
                    Rule() } } }
            } } },
            Col("Queue", min: 280, weight: 0.8) { Panel("Queue detail", e.yttSettings.pausedAll ? "paused" : e.yttBusy ? "running" : "idle") { VStack(alignment: .leading, spacing: 8) {
                HStack { Label2("State"); Text(e.yttBusy ? "running" : e.yttSettings.pausedAll ? "paused" : "idle").font(.ui(12.5)).foregroundStyle(C.text) }
                HStack { Label2("yt-dlp"); Text(YTTDownloader.find()?.path ?? "not found").font(.mono(11)).foregroundStyle(C.sub).lineLimit(1) }
                HStack { Label2("Last run"); Text(e.yttSettings.lastRun.map { Clock.ago($0) } ?? "No run yet").font(.ui(12.5)).foregroundStyle(C.sub) }
                if !e.yttSettings.lastNote.isEmpty { Small(e.yttSettings.lastNote) }
                Rule(); Label2("Schedules waiting")
                let due = e.yttSources.filter(\.scheduleOn)
                if due.isEmpty { Small("No schedule is switched on.") } else { ForEach(due) { s in Line(title: s.title, sub: YTTSchedule.summary(s), trail: YTTSchedule.next(s, now: Date()).map { Clock.format($0, "EEE HH:mm") } ?? "\u{2014}", lines: 1) } }
                Rule(); Label2("Last results")
                let ran = e.yttSources.filter { $0.lastRun != nil }
                if ran.isEmpty { Small("Nothing has run yet.") } else { ForEach(ran) { s in Line(title: s.title, sub: s.lastNote, trail: "\(s.lastCount) new", trailColor: s.lastNote.hasPrefix("Failed") ? C.red : C.faint, lines: 1) } }
                Spacer(minLength: 0) } } },
            Col("Saved searches", min: 240, weight: 0.6) { Panel("Saved searches", "\(e.yttSearches.count)", pad: false) {
                if e.yttSearches.isEmpty { Empty("No saved searches yet", "Save one from Advanced search.") } else { Scroll { ForEach(e.yttSearches) { s in HStack { Line(title: s.name, sub: s.filters.summary, dot: C.cyan, lines: 2); Btn("Run") { apply(s.filters) }.padding(.trailing, 6) }; Rule() } }.padding(4) } } }
        ]) }
}
