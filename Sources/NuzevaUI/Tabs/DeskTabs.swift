import SwiftUI
import Charts
import NuzevaCore
import NuzevaBrain
import NuzevaFeeds
import NuzevaMarkets

struct NewsTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var hours = 24.0
    @State private var q = ""
    @State private var only = "all"
    @State private var article: [String: [String]] = [:]
    @State private var why: [String: String] = [:]
    @State private var word = ""
    @State private var list = "boost"
    @State private var topic = ""
    var rows: [RankedStory] { let now = Date(); return e.ranked.filter { r in (r.story.published.map { now.timeIntervalSince($0) <= hours * 3600 } ?? (hours > 24)) && (q.trimmed.isEmpty || "\(r.story.title) \(r.story.summary) \(r.story.source)".localizedCaseInsensitiveContains(q.trimmed)) && (only == "all" || (only == "saved" ? e.saved.contains { $0.url == r.story.url } : r.hits.contains(only))) } }
    var body: some View { let l = rows, r = l.first { $0.id == nav.story } ?? e.ranked.first { $0.id == nav.story } ?? l.first
        Columns([
            Col("Stories", min: 320, weight: 1, main: true) { Panel("Stories", "\(l.count) of \(e.world.stories.count)", pad: false, trailing: { Seg(items: [(6, "6 h"), (24, "24 h"), (72, "3 d")], pick: $hours); Btn(e.refreshing.contains("news") ? "Updating" : "Refresh") { Task { await e.refreshNews() } } }) { VStack(spacing: 0) {
                HStack { Field("Filter stories", $q); Menu(only == "all" ? "All topics" : only.capitalized) { Button("All topics") { only = "all" }; Button("Saved") { only = "saved" }; Divider(); ForEach(e.topics) { t in Button(t.name) { only = t.name } } }.menuStyle(.borderlessButton).font(.ui(11)).fixedSize() }.padding(8); Rule()
                if l.isEmpty { Empty(e.refreshing.contains("news") ? "Fetching feeds\u{2026}" : "No stories match", e.world.storiesAt == nil ? "The first fetch takes a few seconds." : "") } else { Scroll { ForEach(l.prefix(400)) { x in Line(title: x.story.title, sub: "\(x.story.source)\(x.alsoFrom.isEmpty ? "" : " +\(x.alsoFrom.count)") \u{00B7} \(Clock.ago(x.story.published))\(x.hits.isEmpty ? "" : " \u{00B7} \(x.hits.prefix(2).joined(separator: ", "))")", trail: "\(x.percent)", dot: NuzevaFeedsBreaking(x.story) ? C.amber : C.blue, trailColor: C.cyan, selected: x.id == r?.id) { nav.story = x.id }; Rule() } }.padding(.horizontal, 4) } } } },
            Col("Reader", min: 380, weight: 1.5, main: true) { Panel("Reader", r?.story.source ?? "", trailing: { if let r { let v = e.votes.first { $0.id == r.id }?.vote ?? 0; Btn(v > 0 ? "\u{2713} More like this" : "More like this") { e.vote(r.story, 1) }; Btn(v < 0 ? "\u{2713} Less" : "Less") { e.vote(r.story, -1) } } }) { if let r { reader(r) } else { Empty("Pick a story") } } },
            Col("Brief", min: 280, weight: 0.8) { Stack([
                Stack.part(300, 1.4) { Panel("Morning brief", e.brief.map { Clock.ago($0.at) } ?? "", trailing: { if let b = e.brief { Pill(b.origin.hasPrefix("mlx") ? "MLX" : "Assembled", b.origin.hasPrefix("mlx") ? C.purple : C.sub) } }) { VStack(alignment: .leading, spacing: 8) { Scroll { if let b = e.brief { VStack(alignment: .leading, spacing: 9) { Text(b.text).font(.ui(12.5)).foregroundStyle(C.text).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); ForEach(b.sections.filter { !$0.items.isEmpty }) { s in Label2(s.title); ForEach(s.items, id: \.self) { i in Text("\u{2022} \(i)").font(.ui(11.5)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true) } }; if b.origin.hasPrefix("mlx:") { Small("Written by \(b.origin.dropFirst(4)). Check it against the list.") } } } else { Empty("No brief yet", "It is put together at 08:00, or press a button.") } }
                    if !e.modelBusy.isEmpty { Small(e.modelBusy + "\u{2026}", C.purple) }
                    HStack { Btn("Assemble") { e.attempt { try await e.writeBrief(model: false) } }; Btn("Write with MLX", .purple) { e.attempt { try await e.writeBrief(model: true) } }.disabled(!e.modelBusy.isEmpty) } } } },
                Stack.part(270, 1) { Panel("Ranking", "no model used") { Scroll { VStack(alignment: .leading, spacing: 6) {
                    ForEach(e.topics) { t in HStack(spacing: 6) { Text(t.name).font(.ui(11.5)).foregroundStyle(C.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading); Slider(value: Binding(get: { t.weight }, set: { var x = t; x.weight = $0; e.put(x) }), in: 0...10, step: 1).controlSize(.mini).frame(width: 90).accessibilityLabel("Weight for \(t.name)"); Text("\(Int(t.weight))").font(.mono(10)).foregroundStyle(C.faint).frame(width: 16); Button { e.delete(t) } label: { Image(systemName: "xmark").font(.ui(9)).foregroundStyle(C.faint) }.buttonStyle(.plain).accessibilityLabel("Remove \(t.name)") } }
                    HStack { Field("New topic", $topic) { addTopic() }; Btn("Add") { addTopic() } }; Rule()
                    Seg(items: [("boost", "Boost"), ("block", "Block"), ("host", "Sites off")], pick: $list); HStack { Field(list == "host" ? "example.com" : "Word", $word) { addWord() }; Btn("Add") { addWord() } }
                    Flow { ForEach(words, id: \.self) { w in Button { drop(w) } label: { Pill("\(w) \u{00D7}", list == "boost" ? C.green : C.red) }.buttonStyle(.plain) } }
                } } } }]) }
        ]).onAppear { if nav.story == nil { nav.story = l.first?.id } }
    }
    var words: [String] { list == "boost" ? e.prefs.boostWords : list == "block" ? e.prefs.blockWords : e.prefs.blockedHosts }
    func addTopic() { let t = topic.trimmed; guard !t.isEmpty, !e.topics.contains(where: { $0.name.lowercased() == t.lowercased() }) else { return }; e.put(Topic(name: t)); topic = "" }
    func addWord() { let w = word.trimmed.lowercased(); guard !w.isEmpty, !words.contains(w) else { return }; e.setPrefs { p in if list == "boost" { p.boostWords.append(w) } else if list == "block" { p.blockWords.append(w) } else { p.blockedHosts.append(w) } }; word = "" }
    func drop(_ w: String) { e.setPrefs { p in p.boostWords.removeAll { $0 == w && list == "boost" }; p.blockWords.removeAll { $0 == w && list == "block" }; p.blockedHosts.removeAll { $0 == w && list == "host" } } }
    func reader(_ r: RankedStory) -> some View { let s = r.story; return VStack(alignment: .leading, spacing: 10) {
        Scroll { VStack(alignment: .leading, spacing: 10) {
            Text(s.title).font(.ui(20, .semibold)).foregroundStyle(C.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Flow { Pill(s.source, C.blue); if let p = s.published { Pill(Clock.format(p, "MMM d, HH:mm")) }; if let c = s.country.flatMap({ Gazetteer.shared.byCode[$0]?.name }) { Button { nav.country = s.country; nav.tab = .map } label: { Pill(c, C.cyan) }.buttonStyle(.plain) }; ForEach(r.hits, id: \.self) { Pill($0, C.purple) }; Pill("Score \(String(format: "%.1f", r.score))") }
            if !r.alsoFrom.isEmpty { Small("Also reported by \(r.alsoFrom.joined(separator: ", ")).") }
            if let a = article[s.url] { ForEach(a.indices, id: \.self) { Text(a[$0]).font(.ui(13.5)).foregroundStyle(C.text).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } } else { Text(s.summary.isEmpty ? "This feed sends the headline only." : s.summary).font(.ui(13.5)).foregroundStyle(C.text).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); if let w = why[s.url] { Small(w, C.amber) } }
        } }
        HStack { Btn("Read here", .main) { Task { do { article[s.url] = try await e.article(s) } catch { why[s.url] = error.localizedDescription } } }.disabled(article[s.url] != nil); Btn("Open the site") { openURL(s.url) }; Btn(e.saved.contains { $0.url == s.url } ? "Saved" : "Save to Brain", .purple) { e.attempt("Saved to your inbox.") { try e.saveStory(s, text: article[s.url]?.joined(separator: "\n\n")) } }.disabled(e.saved.contains { $0.url == s.url }); Btn("Ask about it") { nav.askSeed = s.title; nav.tab = .assistant } }
    } }
}

struct MarketsTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var add = ""
    @State private var range = ChartRange.month
    @State private var chart: Quote?
    @State private var note = ""
    @State private var loading = false
    @State private var qty = ""
    @State private var hSym = ""
    @State private var aSym = ""
    @State private var aPrice = ""
    @State private var above = true
    var body: some View { let s = nav.symbol ?? e.watch.first?.id ?? "", q = chart?.symbol == s ? chart : e.quote(s), p = Portfolio.sum(e.holdings, cash: e.prefs.cash, quotes: e.world.quotes)
        Columns([
            Col("Watchlist", min: 290, weight: 0.7) { Panel("Watchlist", e.world.quotesAt.map { Clock.ago($0) } ?? "", pad: false, trailing: { Btn(e.refreshing.contains("quotes") ? "Updating" : "Refresh") { Task { await e.refreshQuotes() } } }) { VStack(spacing: 0) { HStack { Field("Add a symbol, like AAPL", $add, mono: true) { addSymbol() }; Btn("Add") { addSymbol() } }.padding(8); Rule(); Scroll { ForEach(e.watch) { w in QuoteRow(symbol: w.id, selected: w.id == s) { nav.symbol = w.id }.contextMenu { Button("Move up") { shift(w, -1) }; Button("Move down") { shift(w, 1) }; Button("Remove") { e.delete(w) } }; Rule() } }.padding(.horizontal, 4) } } },
            Col("Chart", min: 420, weight: 1.7, main: true) { Stack([
                Stack.part(330, 1.6) { Panel(e.label(s), s, trailing: { Seg(items: ChartRange.allCases.map { ($0, $0.label) }, pick: $range) }) { if let q { VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { Text(Fmt.price(q.price)).font(.mono(24, .semibold)).foregroundStyle(C.text); Text("\(q.change >= 0 ? "+" : "")\(Fmt.price(q.change)) (\(Fmt.percent(q.percent)))").font(.mono(12.5)).foregroundStyle(q.percent >= 0 ? C.green : C.red); Spacer(); if let o = q.open { Pill(o ? "Open" : "Closed", o ? C.green : C.sub) }; Pill(MarketSource.all.first { $0.id == q.source }?.name ?? q.source) }
                    PriceChart(points: q.points, up: (q.points.last?.close ?? 0) >= (q.points.first?.close ?? 0)); Small("Prices can be delayed. This is not advice.") } } else { Empty(loading ? "Loading\u{2026}" : "No price for \(s)", e.world.quotesFailed[s] ?? "") } } },
                Stack.part(180, 1) { HStack(spacing: 8) {
                    Panel("News behind this", pad: false) { let w = e.label(s).split(separator: " ").first.map(String.init) ?? s, l = e.ranked.filter { "\($0.story.title) \($0.story.summary)".range(of: "\\b\(NSRegularExpression.escapedPattern(for: w))\\b", options: [.regularExpression, .caseInsensitive]) != nil }; if l.isEmpty { Empty("No stories mention \(w)") } else { Scroll { ForEach(l.prefix(12)) { r in Line(title: r.story.title, sub: "\(r.story.source) \u{00B7} \(Clock.ago(r.story.published))") { nav.story = r.id; nav.tab = .news } } } } }
                    Panel("Your notes", pad: false, trailing: { Btn("New note", .purple) { e.attempt { nav.open(note: try e.newNote("\(e.label(s)) notes", folder: "20 Areas", tags: ["markets"]), e) } } }) { let k = e.label(s), l = e.visibleNotes.filter { "\($0.title) \($0.excerpt)".localizedCaseInsensitiveContains(k) || $0.tags.contains(s.lowercased()) }; if l.isEmpty { Empty("No notes on \(k)") } else { Scroll { ForEach(l.prefix(12)) { n in Line(title: n.title, sub: Clock.ago(n.updated), dot: C.purple, lines: 1) { nav.open(note: n.path, e) } } } } } } }]) },
            Col("Holdings", min: 270, weight: 0.7) { Stack([
                Stack.part(300, 1.3) { Panel("Holdings", e.holdings.isEmpty ? "" : "\(Fmt.price(p.value))", trailing: { if !e.holdings.isEmpty { Text(Fmt.percent(p.dayPercent)).font(.mono(11)).foregroundStyle(p.dayPercent >= 0 ? C.green : C.red) } }) { VStack(alignment: .leading, spacing: 8) {
                    if e.holdings.isEmpty { Empty("No holdings", "Type what you own. It stays on your Macs.") } else { Scroll { ForEach(p.shares) { x in VStack(alignment: .leading, spacing: 3) { HStack { Text(x.label).font(.mono(11, .medium)).foregroundStyle(C.text); Spacer(); Text("\(Fmt.price(x.value))  \(Int((x.part * 100).rounded()))%").font(.mono(10.5)).foregroundStyle(C.sub) }; GeometryReader { g in Capsule().fill(C.button).frame(width: max(2, g.size.width * x.part)) }.frame(height: 3) }.padding(.vertical, 4).contextMenu { Button("Remove") { e.holdings.filter { $0.symbol == x.label }.forEach { e.delete($0) } } } }; if !p.unpriced.isEmpty { Small("No price for \(p.unpriced.joined(separator: ", ")), so it is left out.", C.amber) } } }
                    HStack { Field("Symbol", $hSym, mono: true); Field("Amount", $qty, mono: true) { addHolding() }; Btn("Add") { addHolding() } } } } },
                Stack.part(230, 1) { Panel("Price alerts", "\(e.alerts.filter { $0.firedAt == nil }.count) set") { VStack(alignment: .leading, spacing: 8) { if e.alerts.isEmpty { Empty("No alerts") } else { Scroll { ForEach(e.alerts) { a in HStack { Dot(color: a.firedAt == nil ? C.blue : C.amber); Text("\(a.symbol) \(a.above ? "above" : "below") \(Fmt.price(a.price))").font(.mono(11)).foregroundStyle(C.text); Spacer(); if let f = a.firedAt { Text("hit \(Clock.ago(f))").font(.mono(10)).foregroundStyle(C.amber) }; Btn("Remove") { e.delete(a) } }.padding(.vertical, 3) } } }
                    HStack { Field("Symbol", $aSym, mono: true); Seg(items: [(true, "Above"), (false, "Below")], pick: $above) }; HStack { Field("Price", $aPrice, mono: true) { addAlert() }; Btn("Set alert") { addAlert() } } } } }]) }
        ]).task(id: "\(s)\(range.rawValue)\(e.world.quotesAt?.timeIntervalSince1970 ?? 0)") { guard !s.isEmpty else { return }; if range == .month, let c = e.quote(s) { chart = c; return }; loading = true; chart = try? await MarketFetcher().quote(s, range: range, sources: e.prefs.marketSources); loading = false }
    }
    func sym(_ s: String) -> String? { let u = s.trimmed.uppercased(); guard MarketFetcher.valid(u) else { e.say("That is not a symbol.", bad: true); return nil }; return u }
    func addSymbol() { guard let s = sym(add), !e.watch.contains(where: { $0.id == s }) else { return }; e.put(WatchSymbol(symbol: s, order: (e.watch.map(\.order).max() ?? 0) + 1)); add = ""; nav.symbol = s; Task { await e.refreshQuotes() } }
    func shift(_ w: WatchSymbol, _ d: Int) { var l = e.watch; guard let i = l.firstIndex(of: w), l.indices.contains(i + d) else { return }; l.swapAt(i, i + d); for (n, x) in l.enumerated() where x.order != n { var y = x; y.order = n; e.put(y) } }
    func addHolding() { guard let s = sym(hSym), let n = Double(qty.replacingOccurrences(of: ",", with: "")), n > 0 else { return }; e.put(Holding(symbol: s, quantity: n)); hSym = ""; qty = ""; Task { await e.refreshQuotes() } }
    func addAlert() { guard let s = sym(aSym.isEmpty ? nav.symbol ?? "" : aSym), let n = Double(aPrice.replacingOccurrences(of: ",", with: "")), n > 0 else { return }; e.put(PriceAlert(symbol: s, above: above, price: n)); aPrice = ""; Task { await e.refreshQuotes() } }
}
struct PriceChart: View { let points: [PricePoint], up: Bool
    var body: some View { let v = points.map(\.close), lo = v.min() ?? 0, hi = v.max() ?? 1, pad = max((hi - lo) * 0.08, hi * 0.001), c = up ? C.green : C.red
        Chart(points, id: \.t) { p in AreaMark(x: .value("Day", p.t), yStart: .value("Low", lo - pad), yEnd: .value("Price", p.close)).foregroundStyle(LinearGradient(colors: [c.opacity(0.28), c.opacity(0.02)], startPoint: .top, endPoint: .bottom)); LineMark(x: .value("Day", p.t), y: .value("Price", p.close)).foregroundStyle(c).lineStyle(StrokeStyle(lineWidth: 1.6)) }
            .chartYScale(domain: (lo - pad)...(hi + pad)).chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisGridLine().foregroundStyle(C.grid); AxisValueLabel(format: .dateTime.month(.abbreviated).day()).font(.mono(9.5)).foregroundStyle(C.faint) } }.chartYAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisGridLine().foregroundStyle(C.grid); AxisValueLabel().font(.mono(9.5)).foregroundStyle(C.faint) } } } }

struct DayTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var week = 0
    @State private var new = ""
    @State private var priority = "none"
    @State private var repeats = "once"
    @State private var evTitle = ""
    @State private var evDate = Date()
    @State private var rule: Automation?
    var days: [Date] { let c = Calendar.current, s = c.dateInterval(of: .weekOfYear, for: Date())!.start; return (0..<7).map { c.date(byAdding: .day, value: $0 + week * 7, to: s)! } }
    var body: some View {
        Columns([
            Col("Tasks", min: 290, weight: 0.8) { Stack([
                Stack.part(340, 2) { Panel("Tasks", "\(e.openTasks.count) open") { VStack(alignment: .leading, spacing: 8) { Field("Add a task", $new) { addTask() }; HStack { Seg(items: [("none", "\u{2013}"), ("low", "Low"), ("medium", "Med"), ("high", "High")], pick: $priority); Seg(items: [("once", "Once"), ("daily", "Daily"), ("weekly", "Weekly")], pick: $repeats) }
                    Scroll { let nt = e.visibleNotes.filter { $0.folder != "Templates" }.flatMap(\.tasks).filter { !$0.done && !$0.text.trimmed.isEmpty }; ForEach(e.openTasks + e.tasks.filter { $0.isDone() }.prefix(12)) { t in taskRow(t.title, done: t.isDone(), tag: [t.priority == "none" ? "" : t.priority, t.recurrence == "once" ? "" : t.recurrence, t.due ?? ""].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "), color: t.priority == "high" ? C.red : t.priority == "medium" ? C.amber : C.faint) { e.toggle(t) }.contextMenu { ForEach(["high", "medium", "low", "none"], id: \.self) { p in Button("Priority: \(p)") { var x = t; x.priority = p; e.put(x) } }; Button("Delete") { e.delete(t) } } }
                        if !nt.isEmpty { Label2("In your notes").padding(.top, 8); ForEach(nt.prefix(30)) { t in taskRow(Markdown.plain(t.text), done: false, tag: e.index.notes[t.note]?.title ?? "", color: C.purple) { e.toggle(t) } } } } } } },
                Stack.part(84, 0) { Panel("Focus") { HStack { FocusButtons(); Spacer() } } }]) },
            Col("Week", min: 430, weight: 1.6, main: true) { Panel("Week", "\(Clock.format(days[0], "MMM d")) \u{2013} \(Clock.format(days[6], "MMM d"))", trailing: { Btn("\u{2190}") { week -= 1 }; Btn("Today") { week = 0 }; Btn("\u{2192}") { week += 1 } }) { VStack(spacing: 8) {
                HStack(spacing: 5) { ForEach(days, id: \.self) { d in dayColumn(d) } }.frame(maxHeight: .infinity)
                HStack { Field("Add an event", $evTitle) { addEvent() }; DatePicker("", selection: $evDate).labelsHidden().datePickerStyle(.compact).controlSize(.small).colorScheme(.dark); Btn("Add") { addEvent() } } } } },
            Col("Note and rules", min: 290, weight: 0.9) { Stack([
                Stack.part(200, 1.2) { Panel("Daily note", Clock.day(), trailing: { Btn("Open", .purple) { e.attempt { nav.open(note: try e.daily(), e) } } }) { if e.note(e.dailyPath()) != nil { Scroll { NoteBody(path: e.dailyPath(), text: e.text(e.dailyPath())) } } else { Empty("No note for today yet", "Open makes it from your Daily template.") } } },
                Stack.part(220, 1.2) { Panel("Automations", e.isPrimary ? "run on this Mac" : "run on the Primary", pad: false, trailing: { Btn("New") { rule = Automation(name: "New rule", action: .reminder) } }) { Scroll { ForEach(e.automations) { a in HStack(spacing: 8) { Toggle("", isOn: Binding(get: { a.enabled }, set: { var x = a; x.enabled = $0; e.put(x) })).labelsHidden().toggleStyle(.switch).controlSize(.mini).accessibilityLabel(a.name); Button { rule = a } label: { VStack(alignment: .leading, spacing: 2) { Text(a.name).font(.ui(12)).foregroundStyle(C.text).lineLimit(1); Text("\(a.mode == "clock" ? "at \(a.time)" : a.mode == "once" ? "once" : "every \(a.everyMinutes) min")\(a.lastRun.map { " \u{00B7} \(Clock.ago($0))" } ?? "")\(a.lastNote.isEmpty ? "" : " \u{00B7} \(a.lastNote)")").font(.mono(9.5)).foregroundStyle(a.lastNote.hasPrefix("Failed") ? C.red : C.faint).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain); if e.isPrimary { Btn("Run") { Task { await e.run(a) } } } }.padding(.horizontal, 9).padding(.vertical, 6); Rule() } } } },
                Stack.part(170, 0.8) { Panel("History", "\(e.history.count)", pad: false, trailing: { Btn("Save today") { e.attempt("Saved to History.") { try e.saveHistory(note: "") } } }) { if e.history.isEmpty && e.notices.isEmpty { Empty("Nothing saved yet") } else { Scroll { ForEach(e.notices.prefix(6)) { n in Line(title: n.title, sub: "\(n.body.isEmpty ? "" : n.body + " \u{00B7} ")\(Clock.ago(n.at))", dot: n.level == "bad" ? C.red : n.level == "warn" ? C.amber : C.blue, lines: 1) }; ForEach(e.history.prefix(60)) { h in Line(title: Clock.format(h.at, "EEE, MMM d, HH:mm"), sub: h.brief.isEmpty ? "\(h.headlines.count) headlines" : h.brief, dot: C.purple, lines: 1) { e.attempt { nav.open(note: try e.newNote("Desk \(Clock.day(h.at))", body: "# Desk \(Clock.day(h.at))\n\n\(h.brief)\n\n" + h.headlines.map { "- [\($0.title)](\($0.url)) (\($0.source))" }.joined(separator: "\n") + "\n\n\(h.note)\n", tags: ["history"]), e) } } } } } } }]) }
        ]).sheet(item: $rule) { r in RuleEditor(rule: r) { rule = nil } }
    }
    func taskRow(_ t: String, done: Bool, tag: String, color: Color, _ f: @escaping () -> Void) -> some View { HStack(alignment: .firstTextBaseline, spacing: 8) { Button(action: f) { Image(systemName: done ? "checkmark.square.fill" : "square").font(.ui(13)).foregroundStyle(done ? C.cyan : C.blue) }.buttonStyle(.plain).accessibilityLabel(done ? "Done: \(t)" : "To do: \(t)"); Text(t).font(.ui(12.5)).foregroundStyle(done ? C.faint : C.text).strikethrough(done).lineLimit(2); Spacer(minLength: 4); if !tag.isEmpty { Text(tag).font(.mono(9.5)).foregroundStyle(color).lineLimit(1) } }.padding(.vertical, 5) }
    func dayColumn(_ d: Date) -> some View { let today = Calendar.current.isDateInToday(d), l = e.events.filter { Calendar.current.isDate($0.start, inSameDayAs: d) }, key = Clock.day(d); return VStack(alignment: .leading, spacing: 4) {
        Button { e.attempt { nav.open(note: try e.daily(d), e) } } label: { VStack(alignment: .leading, spacing: 1) { Text(Clock.format(d, "EEE").uppercased()).font(.mono(9.5)).foregroundStyle(today ? C.blue : C.faint); Text(Clock.format(d, "d")).font(.mono(15, .semibold)).foregroundStyle(today ? C.blue : C.text) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).help("Open this day's note")
        ForEach(l) { x in VStack(alignment: .leading, spacing: 1) { Text(x.allDay ? "ALL DAY" : Clock.format(x.start, "HH:mm")).font(.mono(9)).foregroundStyle(C.cyan); Text(x.title).font(.ui(11)).foregroundStyle(C.text).lineLimit(3) }.padding(5).frame(maxWidth: .infinity, alignment: .leading).background(C.selected).overlay(alignment: .leading) { Rectangle().fill(C.blue).frame(width: 2) }.contextMenu { Button("Delete") { e.delete(x) } } }
        ForEach(e.tasks.filter { $0.due == key && !$0.isDone() }) { t in Text(t.title).font(.ui(10.5)).foregroundStyle(C.amber).lineLimit(2) }
        if e.index.notes[e.dailyPath(d)] != nil { HStack(spacing: 4) { Dot(color: C.purple); Text("note").font(.mono(9)).foregroundStyle(C.purple) } }
        Spacer(minLength: 0) }.padding(6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(today ? C.selected.opacity(0.45) : C.tile).overlay(Rectangle().strokeBorder(today ? C.corner : C.border)) }
    func addTask() { let t = new.trimmed; guard !t.isEmpty else { return }; e.put(TaskItem(title: t, recurrence: repeats, priority: priority)); new = "" }
    func addEvent() { let t = evTitle.trimmed; guard !t.isEmpty else { return }; e.put(EventItem(title: t, start: evDate)); evTitle = "" }
}
struct RuleEditor: View { @EnvironmentObject var e: Engine; @State var rule: Automation; let close: () -> Void
    var body: some View { VStack(alignment: .leading, spacing: 12) {
        Text("Automation").font(.ui(16, .semibold)).foregroundStyle(C.text); Field("Name", $rule.name)
        Picker("Do this", selection: $rule.action) { ForEach(Automation.Action.allCases, id: \.self) { Text($0.label).tag($0) } }.foregroundStyle(C.text)
        Picker("When", selection: $rule.mode) { Text("Every so often").tag("interval"); Text("At a time").tag("clock"); Text("Once").tag("once") }.pickerStyle(.segmented)
        if rule.mode == "interval" { Stepper("Every \(rule.everyMinutes) minutes", value: $rule.everyMinutes, in: 5...1440, step: 5).foregroundStyle(C.text) } else if rule.mode == "clock" { HStack { Label2("Time, 24-hour"); Field("08:00", $rule.time, mono: true).frame(width: 90); ForEach(0..<7, id: \.self) { d in Button(["S", "M", "T", "W", "T", "F", "S"][d]) { if rule.days.contains(d) { rule.days.removeAll { $0 == d } } else { rule.days.append(d) } }.buttonStyle(.plain).foregroundStyle(rule.days.contains(d) ? C.blue : C.faint).font(.mono(12, .bold)) } } } else { DatePicker("On", selection: Binding(get: { rule.onceAt ?? Date().addingTimeInterval(3600) }, set: { rule.onceAt = $0; rule.lastRun = nil })).foregroundStyle(C.text) }
        switch rule.action { case .reminder: Field("Message", $rule.message); case .breakingNews: Field("Words, separated by commas", $rule.words); case .priceMove: Field("Symbols, or empty for all", $rule.words); number("Percent"); case .quake: number("Smallest magnitude"); region; case .storm: number("Smallest wind in knots"); region; case .volcano: region; case .autoArchive: number("Smallest score"); default: EmptyView() }
        HStack { if e.automations.contains(where: { $0.id == rule.id }) { Btn("Delete", .danger, small: false) { e.delete(rule); close() } }; Spacer(); Btn("Cancel", small: false) { close() }; Btn("Save", .main, small: false) { if rule.mode == "clock", rule.time.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) == nil { e.say("Write the time like 08:00.", bad: true); return }; if rule.mode == "once", rule.onceAt == nil { rule.onceAt = Date().addingTimeInterval(3600) }; e.put(rule); close() } }
    }.padding(20).frame(width: 440).background(C.panel).preferredColorScheme(Theme.scheme) }
    func number(_ l: String) -> some View { HStack { Label2(l); TextField("", value: $rule.threshold, format: .number).textFieldStyle(.roundedBorder).frame(width: 90) } }
    var region: some View { Field("Where: empty, a place, or lat,lon,km", $rule.region) }
}
