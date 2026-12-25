import SwiftUI
import NuzevaCore
import NuzevaBrain
import NuzevaLibrary
import NuzevaYTT

/// The YTT page: YouTube transcripts. Inbox and reader, Get transcript, followed channels with pause and resume,
/// schedules, advanced and saved searches, and Takeout import. Logic lives in NuzevaYTT.
struct YTTTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    enum Pane: String { case inbox, grab, schedules, search, advanced }
    @State private var panel = Pane(rawValue: ProcessInfo.processInfo.environment["NUZEVA_YTT"] ?? "") ?? .inbox
    @State private var all: [(YTTItem, Transcript)] = []
    @State private var scope = YTTInbox.all
    @State private var picked: String?
    @State private var jumpLine: Int?
    @State private var loaded = false

    var items: [YTTItem] { all.map(\.0) }
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("YTT").font(.mono(10.5, .semibold)).foregroundStyle(C.faint)
                Text("YouTube transcripts").font(.ui(15, .semibold)).foregroundStyle(C.text)
                Spacer(minLength: 6)
                Seg(items: [(Pane.inbox, "Inbox"), (.grab, "Get transcript"), (.schedules, "Schedules"), (.search, "Advanced search"), (.advanced, "Advanced")], pick: $panel)
                Pill(e.yttSettings.pausedAll ? "Paused" : "Active", e.yttSettings.pausedAll ? C.amber : C.green)
                if e.isPrimary { Pill(YTTDownloader.find() == nil ? "yt-dlp not found" : "yt-dlp ready", YTTDownloader.find() == nil ? C.amber : C.green) } else { Pill("runs on the Primary", C.sub) }
            }.padding(.horizontal, 2)
            Group {
                switch panel {
                case .inbox: inbox
                case .grab: grabView
                case .schedules: YTTSchedulesView()
                case .search: YTTSearchView(all: all, seed: $searchSeed) { path, line in picked = path; jumpLine = line; scope = YTTInbox.all; panel = .inbox }
                case .advanced: YTTAdvancedView(all: all) { f in searchSeed = f; panel = .search }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await load(); if let y = e.yttService, e.canWrite { try? await y.adoptLibraryChannels(e.channels); e.reloadYTT() } }
        .task { while !Task.isCancelled { await e.pullYTT(); try? await Task.sleep(nanoseconds: 5_000_000_000) } }
        .onChange(of: e.index.notes.count) { Task { await load() } }
    }
    @State var searchSeed: YTTFilters?
    func load() async { all = await e.yttItems(); loaded = true; if picked == nil || !items.contains(where: { $0.path == picked }) { picked = YTTInbox.scope(items, scope).first?.path } }

    // MARK: Inbox
    var inbox: some View {
        let rail = YTTInbox.rail(items, sources: e.yttSources), rows = YTTInbox.scope(items, scope)
        return Columns([
            Col("Sources", min: 210, weight: 0.45) { Stack([
                Stack.part(260, 1.4) { Panel("Inbox", "\(items.count) transcripts", pad: false) { Scroll { VStack(alignment: .leading, spacing: 0) {
                    railRow(rail.all)
                    if let o = rail.oneOff { railRow(o) }
                    if !rail.channels.isEmpty { Label2("Channels").padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 3) }
                    ForEach(rail.channels) { railRow($0) }
                    if !rail.playlists.isEmpty { Label2("Playlists").padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 3) }
                    ForEach(rail.playlists) { railRow($0) }
                } }.padding(4) } },
                // Taller minimum so at 900x600 the Channels list shows a channel's full failure note and its Pause / Run / Remove together.
                Stack.part(340, 1) { YTTChannelsPanel() }]) },
            Col("Transcripts", min: 260, weight: 0.7) { Panel("Transcripts", "\(rows.count)", pad: false) { VStack(spacing: 0) {
                YTTQuickDownload { Task { await load() } }
                Rule()
                if rows.isEmpty { Empty(loaded ? (items.isEmpty ? "No transcript notes yet" : "No transcripts for this selection yet") : "Reading transcripts\u{2026}", items.isEmpty ? "Sync a channel or grab a video." : "") }
                else { Scroll { ForEach(rows.prefix(600)) { it in Line(title: it.title, sub: "\(it.channel) \u{00B7} \(it.published.isEmpty ? Clock.day(it.added) : it.published)\(it.duration.isEmpty ? "" : " \u{00B7} " + it.duration)\(it.isOneOff ? " \u{00B7} one-off" : "")", dot: C.red, selected: it.path == picked) { picked = it.path; jumpLine = nil }; Rule() } }.padding(4) }
            } } },
            Col("Reader", min: 380, weight: 1.5, main: true) { YTTReader(pair: all.first { $0.0.path == picked }, line: jumpLine) }
        ])
    }
    func railRow(_ r: YTTRailEntry) -> some View { Line(title: r.label + (r.paused ? " \u{00B7} paused" : ""), trail: "\(r.count)", dot: r.scope == "playlist" ? C.purple : r.scope == "all" ? C.cyan : C.red, selected: scope == r.key, lines: 3) { scope = r.key; picked = YTTInbox.scope(items, scope).first?.path; jumpLine = nil } }

    var grabView: some View {
        Columns([
            Col("Get transcript", min: 380, weight: 1.2, main: true) { YTTGrabPanel { Task { await load() } } },
            Col("Followed", min: 300, weight: 1) { YTTChannelsPanel() }
        ])
    }
}

/// The download box above the inbox list: one video or playlist.
struct YTTQuickDownload: View {
    @EnvironmentObject var e: Engine
    let done: () -> Void
    @State private var ref = ""
    @State private var note: String?
    @State private var bad = false
    var body: some View { VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) { Field("Video or playlist URL", $ref) { go() }; Btn(e.yttBusy ? "Working" : "Download", .main) { go() }.disabled(e.yttBusy || ref.trimmed.isEmpty) }
        if let note { Small(note, bad ? C.red : C.sub) }
    }.padding(8) }
    func go() { let r = ref; guard !r.trimmed.isEmpty else { return }; Task { var o = YTTService.GrabOptions(); o.languages = e.yttSettings.languages; let x = await e.yttGrab(r, o); note = x.message; bad = !x.ok; if x.ok { ref = "" }; done() } }
}

/// Channels and playlists: add, Takeout import, pause / resume, run, test, backfill, remove, run now, retry and pause all.
struct YTTChannelsPanel: View {
    @EnvironmentObject var e: Engine
    @State private var add = ""
    @State private var note: String?
    @State private var tested: [String: YTTOutcome] = [:]
    @State private var testing = ""
    @State private var backfill = ""
    @State private var since = ""
    var body: some View { Panel("Channels", "\(e.yttSources.count) followed", pad: false) { VStack(alignment: .leading, spacing: 0) {
        // Takeout and Pause all sit in the body, not the header, so they stay fully visible when the column is narrow (900x600).
        Flow(gap: 4) { Btn("Takeout\u{2026}") { if let u = pickFolder("Choose a Google Takeout subscriptions.csv or .zip", files: true, folders: false) { Task { if let y = e.yttService { do { let r = try await y.importTakeout(u); note = r.message } catch { note = error.localizedDescription } }; e.reloadYTT() } } }; Btn(e.yttSettings.pausedAll ? "Resume all" : "Pause all") { let p = !e.yttSettings.pausedAll; e.yttChange { try await $0.setPausedAll(p) } }; YouTubeAuthButton() }.padding(.horizontal, 8).padding(.top, 8)
        VStack(alignment: .leading, spacing: 5) {
            // The Add button sits under the field, so the field gets the full width and its hint is readable in a narrow column (900x600).
            VStack(alignment: .leading, spacing: 5) { Field("URL, @handle or playlist", $add) { addOne() }.frame(maxWidth: .infinity); Btn("Add", .main) { addOne() }.disabled(add.trimmed.isEmpty) }
            Flow(gap: 4) {
                Btn(e.yttBusy ? "Running" : "Run now", .purple) { Task { note = await e.yttRun().message } }.disabled(e.yttBusy || e.yttSources.isEmpty)
                YTTQueueButtons { note = $0 }
            }
            Small("Last run \(e.yttSettings.lastRun.map { Clock.ago($0) } ?? "not yet")" + (e.yttStatus.waiting > 0 ? " \u{00B7} \(e.yttStatus.waiting) waiting" : ""))
            if let note { Small(note, C.sub) }
        }.padding(8)
        Rule()
        if e.yttSources.isEmpty { Empty("No channels yet", "Import a Takeout CSV or add a handle.") } else { Scroll { ForEach(e.yttSources) { s in row(s); Rule() } }.padding(4) }
    } } }

    /// Title and status, then the full last note, which wraps without a line limit, then the buttons. The buttons wrap to a second line in a
    /// narrow column, so none is ever cut off, and scrolled to the end the bottom of the list is always whole buttons.
    func row(_ s: YTTSource) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Line(title: s.title, sub: "\(s.scope)\(s.paused ? " \u{00B7} paused" : "")", dot: s.paused ? C.amber : C.red, lines: 2)
            if !s.lastNote.isEmpty { VStack(alignment: .leading, spacing: 4) {
                let bot = YouTubeFetch.noteIsBotCheck(s.lastNote) || e.yttStatus.botChecked(s.id)
                // Notes from build 22 and earlier can hold yt-dlp's own words. They are shown as Nuzeva's explanation.
                Text(YouTubeFetch.isBotCheck(s.lastNote) ? YouTubeFetch.botCheckMessage : s.lastNote).font(.ui(11)).foregroundStyle(s.lastNote.hasPrefix("Failed") ? C.red : bot ? C.amber : C.sub).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityLabel("Last result: \(s.lastNote)")
                if bot { YouTubeAuthButton(title: "Configure YouTube Auth\u{2026}", kind: .main) }
            }.padding(.horizontal, 7).padding(.bottom, 2) }
            if let t = tested[s.id] { VStack(alignment: .leading, spacing: 2) { Small(t.message, t.ok ? C.green : C.amber); ForEach(Array(t.steps.enumerated()), id: \.offset) { Small($0.element, C.faint) } }.padding(.horizontal, 7).padding(.bottom, 2) }
            Flow(gap: 4) {
                Btn(s.paused ? "Resume" : "Pause") { let p = !s.paused; e.yttChange { try await $0.setPaused(s.id, p) } }
                Btn("Run") { Task { note = await e.yttRun(s.id).message } }.disabled(e.yttBusy)
                Btn(testing == s.id ? "Testing\u{2026}" : "Test this channel") { testing = s.id; Task { tested[s.id] = await e.ytt(YTTAsk(.test, id: s.id)); testing = "" } }.disabled(e.yttBusy)
                Btn("Backfill\u{2026}") { backfill = backfill == s.id ? "" : s.id; if since.isEmpty { since = Clock.day(Date().addingTimeInterval(-7 * 86400)) } }
                Btn("Remove", .danger) { e.yttChange { try await $0.unfollow(s.id) } }
            }.padding(.horizontal, 7).padding(.top, 1).padding(.bottom, backfill == s.id ? 2 : 8)
            if backfill == s.id { VStack(alignment: .leading, spacing: 4) {
                Small("Get every video published since")
                HStack(spacing: 4) { Field("YYYY-MM-DD", $since, mono: true).frame(width: 110); Btn("Start", .main) { let d = since.trimmed; backfill = ""; Task { note = await e.yttRun(s.id, since: d).message } }.disabled(e.yttBusy || Clock.date(since) == nil) }
            }.padding(.horizontal, 7).padding(.bottom, 8) }
        }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
    func addOne() { let r = add; guard !r.trimmed.isEmpty else { return }; Task { if let y = e.yttService { do { let s = try await y.follow(r); note = "Following \(s.title)." ; add = "" } catch { note = error.localizedDescription } }; e.reloadYTT() } }
}

/// Retry now and Reset cool-downs, for the whole queue.
struct YTTQueueButtons: View {
    @EnvironmentObject var e: Engine
    let done: (String) -> Void
    var body: some View {
        Btn("Retry now") { Task { done(await e.ytt(YTTAsk(.retry)).message) } }.disabled(e.yttBusy || !e.yttStatus.jobs.contains { $0.state == .waiting || $0.gaveUp }).help("Tries every waiting video now")
        Btn("Reset cool-downs") { Task { done(await e.ytt(YTTAsk(.reset)).message) } }.help("Ends the rests that follow YouTube's refusals")
    }
}

/// Reader: details, Watch, and timestamped lines that open the video at that time.
struct YTTReader: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    let pair: (YTTItem, Transcript)?
    let line: Int?
    @State private var find = ""
    var body: some View { Panel("Reader", pair?.0.channel ?? "", trailing: { if pair != nil { Field("Find in transcript", $find).frame(width: 150) } }) {
        if let (it, t) = pair { let lines = find.trimmed.isEmpty ? t.lines : t.lines.filter { $0.text.localizedCaseInsensitiveContains(find.trimmed) }
            VStack(alignment: .leading, spacing: 8) {
                Text(t.title).font(.ui(17, .semibold)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true)
                Flow { Pill(it.channel, C.red); if !it.duration.isEmpty { Pill(it.duration) }; if !it.published.isEmpty { Pill(it.published) }; if !it.source.isEmpty { Pill(it.source) }; if !it.language.isEmpty { Pill(it.language, C.cyan) }; if it.isOneOff { Pill("one-off", C.purple) }; Pill("\(t.lines.count) lines") }
                ScrollViewReader { r in ScrollView { LazyVStack(alignment: .leading, spacing: 0) { ForEach(lines) { l in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Button { if let u = t.watchURL { openURL(u + (u.contains("?") ? "&" : "?") + "t=\(l.seconds)s") } } label: { Text(l.stamp).font(.mono(11)).foregroundStyle(C.cyan) }.buttonStyle(.plain).help("Watch from here")
                        Text(l.text).font(.ui(13)).foregroundStyle(C.text).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 5).padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading).background(line == l.id ? C.selected : .clear).id(l.id)
                } } }.onAppear { jump(r) }.onChange(of: line) { jump(r) }.onChange(of: it.path) { jump(r) } }
                HStack { if let u = t.watchURL { Btn("Watch on YouTube", .main) { openURL(u) } }; Btn("Show in Library") { nav.transcript = it.path; nav.tab = .library }; Btn("Open as note") { nav.note = it.path; nav.folder = String(it.path.split(separator: "/").first ?? ""); nav.tab = .brain }; Btn("Ask about it", .purple) { nav.askSeed = "What is said in \(t.title)?"; nav.tab = .assistant } }
            }
        } else { Empty("Select a transcript to see its details.") }
    } }
    func jump(_ r: ScrollViewProxy) { if let line { r.scrollTo(line, anchor: .center) } }
}

/// Get transcript: one-off video or playlist with first N, languages and optional follow.
struct YTTGrabPanel: View {
    @EnvironmentObject var e: Engine
    let done: () -> Void
    @State private var url = ""
    @State private var first = "5"
    @State private var langs = "en"
    @State private var follow = false
    @State private var note: String?
    @State private var bad = false
    @State private var recent: [YTTItem] = []
    var body: some View { Panel("Get transcript", "one-off, no subscription") { VStack(alignment: .leading, spacing: 10) {
        VStack(alignment: .leading, spacing: 4) { Label2("Video or playlist URL"); Field("https://www.youtube.com/watch?v=\u{2026}", $url) { go() } }
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) { Label2("First N (playlist)"); Field("5", $first, mono: true).frame(width: 90) }
            VStack(alignment: .leading, spacing: 4) { Label2("Languages"); Field("en, es", $langs, mono: true).frame(width: 140) }
        }
        Check("Follow this playlist or channel", $follow)
        HStack { Btn(e.yttBusy ? "Getting\u{2026}" : "Get transcript", .main, small: false) { go() }.disabled(e.yttBusy || url.trimmed.isEmpty) }
        if let note { Text(note).font(.ui(12.5)).foregroundStyle(bad ? C.red : C.green).fixedSize(horizontal: false, vertical: true) }
        Small("Saved under 30 Resources/YouTube/One-Off in the same note format as your other transcripts, once per video. A playlist or channel grab takes its first N videos. If YouTube refuses, the video stays in the queue and is tried again. Whisper is not used.")
        Rule()
        Label2("Retrieval")
        HStack { Small("Newest videos checked per scheduled run"); Field("50", Binding(get: { "\(e.yttSettings.newest)" }, set: { v in if let n = Int(v) { e.yttChange { y in try await y.setSettings { $0.newest = n } } } }), mono: true).frame(width: 70) }
        Spacer(minLength: 0)
    } } }
    func go() {
        let r = url; guard !r.trimmed.isEmpty else { return }
        Task { var o = YTTService.GrabOptions(); o.first = Int(first) ?? 5; o.follow = follow; o.languages = langs.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
            let x = await e.yttGrab(r, o); note = x.message; bad = !x.ok; if x.ok, !x.saved.isEmpty { url = "" }; done() }
    }
}
