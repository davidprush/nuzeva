import SwiftUI
import NuzevaCore
import NuzevaStore
import NuzevaLink
import NuzevaAdopt
import NuzevaHazards
import NuzevaMarkets
import NuzevaMLX

struct SystemsTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var target = ""
    @State private var numbers = false
    @State private var ssh = ""
    @State private var serve = true
    @State private var login = false
    @State private var note = ""
    @State private var working = false
    @State private var sure = ""
    @State private var drop: Device?
    var body: some View { let f = e.fleet, macs = (f?.devices ?? []).sorted { ($0.id == f?.primaryID ? 0 : 1, $0.info.name) < ($1.id == f?.primaryID ? 0 : 1, $1.info.name) }, me = e.link?.me.id
        Columns([
            Col("Macs", min: 330, weight: 1.1, main: true) { Stack([
                Stack.part(330, 1.6) { Panel("Macs", "\(macs.count) linked", trailing: { if !e.isPrimary { Pill(e.sync.connected ? "Synced \(Clock.ago(e.sync.lastSync))" : "Primary away", e.sync.connected ? C.green : C.amber) }; Btn("Sync now") { Task { await e.link?.syncNow(); e.reindex() } } }) { Scroll { ForEach(macs) { d in card(d, primary: d.id == f?.primaryID, me: d.id == me); Color.clear.frame(height: 8) } } } },
                Stack.part(200, 0.8) { Panel("Link events", pad: false) { if e.linkEvents.isEmpty { Empty("Nothing yet") } else { Scroll { ForEach(e.linkEvents.prefix(80)) { x in Line(title: x.text, trail: Clock.format(x.at, Calendar.current.isDateInToday(x.at) ? "HH:mm:ss" : "MMM d HH:mm"), dot: C.blue) } }.padding(4) } } }]) },
            Col("Link", min: 340, weight: 1.1, main: true) { Stack([
                Stack.part(e.isPrimary ? 330 : 200, 1.2) { if e.isPrimary { codePanel } else { clientPanel } },
                Stack.part(230, 0.8) { Panel("Install over SSH", "no password") { VStack(alignment: .leading, spacing: 8) { Small("Copies Nuzeva into the Applications folder of that Mac's own user, with an SSH key you already use.", C.sub); Field("you@mac-mini.local", $ssh, mono: true); Check("Run as a headless Primary there", $serve); Check("Start it at login", $login).disabled(!serve); HStack { Btn(working ? "Working" : "Install", .main) { install() }.disabled(working || ssh.trimmed.isEmpty) }; if !note.isEmpty { ScrollView { Text(note).font(.mono(10.5)).foregroundStyle(C.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) } } } } }]) },
            Col("Primary", min: 290, weight: 0.8) { Stack([
                Stack.part(210, 0.8) { Panel("What the Primary does") { VStack(alignment: .leading, spacing: 7) { ForEach(["Keeps the main copy of your notes and desk", "Fetches news, hazards and prices once for all Macs", "Runs automations, alerts and nightly snapshots", "Shares its answer model with smaller Macs", "Each client keeps a full copy and works alone when the Primary is away"], id: \.self) { t in HStack(alignment: .firstTextBaseline, spacing: 7) { Dot(color: C.cyan); Small(t, C.text) } } } } },
                Stack.part(260, 1.2) { Panel("Move the Primary") { VStack(alignment: .leading, spacing: 9) {
                    if e.isPrimary { Small("Choose the Mac that should take over. Every file is checked before the switch.", C.sub); let o = macs.filter { $0.id != me }; if o.isEmpty { Small("Link another Mac first.") } else { Picker("", selection: $target) { Text("Choose a Mac").tag(""); ForEach(o) { Text($0.info.name).tag($0.id) } }.labelsHidden(); if let d = o.first(where: { $0.id == target }) { if d.info.memoryGB < 16 { Small("\(d.info.name) has \(d.info.memoryGB) GB of memory. Larger models will not fit.", C.amber) }; Btn("Make \(d.info.name) the Primary", .main) { e.link?.requestMove(to: d.id); e.say("It switches the next time \(d.info.name) checks in.") }.disabled(!d.isOnline); if !d.isOnline { Small("That Mac is away.", C.amber) } } } }
                    else { Btn("Make this Mac the Primary", .main) { e.attempt("This Mac is the Primary now.") { try await e.becomePrimary() } }.disabled(!e.sync.connected); if !e.sync.connected { Small("The Primary is away. If it is lost, this Mac can take over. When the old one returns it becomes a client, and any note that differs is kept twice.", C.amber); Field("Type TAKE OVER", $sure, mono: true); Btn("Take over", .danger) { sure = ""; Task { await e.takeOver() } }.disabled(sure != "TAKE OVER") } }
                } } },
                Stack.part(held > 0 ? 150 : 0, 0) { if held > 0 { Panel("Many notes vanished", "\(held)") { VStack(alignment: .leading, spacing: 8) { Small("They are gone from the Primary's vault. Other Macs still have them.", C.amber); HStack { Btn("Put them back", .main) { let n = e.link?.restoreVanished() ?? 0; e.say("\(n) notes are back.") }; Btn("Delete everywhere", .danger) { e.link?.confirmDeletions() } } } } } }]) }
        ]).confirmationDialog("Unlink \(drop?.info.name ?? "")?", isPresented: Binding(get: { drop != nil }, set: { if !$0 { drop = nil } })) { Button("Unlink", role: .destructive) { if let d = drop { Task { if d.id == me { await e.link?.leave() } else { await e.link?.unlink(d.id) }; e.pullLink() } } } } message: { Text("It keeps its own copy of the notes and stops syncing.") }.onDisappear { if e.isPrimary, !e.headless { e.hideCode() } }
    }
    var held: Int { e.link?.ledger.held.count ?? 0 }
    func card(_ d: Device, primary: Bool, me: Bool) -> some View { let up = me || d.isOnline || (primary && e.sync.connected); return VStack(alignment: .leading, spacing: 7) {
        HStack { Dot(color: up ? C.green : C.faint); Text(d.info.name).font(.ui(13.5, .semibold)).foregroundStyle(C.text); if me { Label2("this Mac") }; Spacer(); Pill(primary ? "Primary" : "Client", primary ? C.cyan : C.sub); if d.headless { Pill("Headless", C.purple) } }
        Text("\(d.info.chip) \u{00B7} \(d.info.memoryGB) GB \u{00B7} \(d.info.system)").font(.mono(10.5)).foregroundStyle(C.sub)
        HStack(spacing: 6) { Tile(label: "Notes", value: "\(me ? e.index.notes.count : d.notes)"); Tile(label: "Waiting", value: "\(me ? e.sync.waiting : d.waiting)", color: (me ? e.sync.waiting : d.waiting) > 0 ? C.amber : C.text); Tile(label: "Link", value: me ? (primary ? "local" : e.sync.link?.rawValue ?? "away") : up ? (d.link?.rawValue ?? "-") : "away", color: up ? C.green : C.faint) }
        HStack { Text(me ? "Port \(e.link.map { String($0.port) } ?? "")" : "Seen \(Clock.ago(d.lastSeen))").font(.mono(10)).foregroundStyle(C.faint); Spacer(); if e.isPrimary ? !me : me { Btn(me ? "Leave" : "Unlink", .danger) { drop = d } } }
    }.padding(10).background(C.tile).overlay(Rectangle().strokeBorder(primary ? C.corner.opacity(0.7) : C.border)) }
    var codePanel: some View { Panel("Link a Mac", "6-digit code") { VStack(alignment: .leading, spacing: 9) {
        if let c = e.pairCode { HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(c.digits.prefix(3)) \(c.digits.suffix(3))").font(.mono(34, .bold)).foregroundStyle(C.cyan).textSelection(.enabled).accessibilityLabel("Pairing code \(c.digits)"); if let x = c.expires { TimelineView(.periodic(from: .now, by: 1)) { t in Text("\(max(0, Int(x.timeIntervalSince(t.date)))) s").font(.mono(12)).foregroundStyle(C.faint) } } }; HStack { Btn("New code") { e.showCode() }; Btn("Hide") { e.hideCode() } } } else { Btn("Show a code", .main, small: false) { e.showCode() }; Small("Shown for two minutes. It works once, and a wrong try uses it up.") }
        Rule(); row("Port", e.link.map { String($0.port) } ?? ""); row("Names", (numbers ? Interfaces.reachableNames().prefix(6).map { $0 } : [Interfaces.hostName()]).joined(separator: "\n")); Btn(numbers ? "Hide addresses" : "Show addresses") { numbers.toggle() }; row("Fingerprint", e.link.map { NodeIdentity.pretty($0.me.fingerprint) } ?? ""); let k = Array(Set(Interfaces.addresses().map(\.kind))).sorted(); row("Links here", k.map(\.rawValue).joined(separator: ", "))
        if (e.fleet?.devices.count ?? 1) == 1 { Rule(); Btn("Link this Mac to a Primary instead") { nav.setupAgain = true } }
    } } }
    var clientPanel: some View { Panel("This Mac is a client") { VStack(alignment: .leading, spacing: 9) { row("Primary", e.fleet?.primary?.info.name ?? ""); row("Link", e.sync.connected ? e.sync.link?.rawValue ?? "" : "away"); row("Last sync", Clock.ago(e.sync.lastSync)); row("Pinned", NodeIdentity.pretty(e.fleet?.primary?.fingerprint ?? "")); if let x = e.sync.error { Small(x, C.amber) }; Small("New Macs are linked on the Primary.") } } }
    func row(_ a: String, _ b: String) -> some View { HStack(alignment: .firstTextBaseline) { Label2(a).frame(width: 78, alignment: .leading); Text(b).font(.mono(11)).foregroundStyle(C.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }
    func install() { guard let app = RemoteInstall.bundle() else { note = "Install Nuzeva from the DMG first; this copy is not an app bundle."; return }; working = true; note = ""; let h = ssh.trimmed, s = serve, l = serve && login; Task.detached { do { let r = try RemoteInstall.install(h, app: app, serve: s, login: l) { t in Task { @MainActor in note = t + "\u{2026}" } }; await MainActor.run { note = r.trimmed } } catch { await MainActor.run { note = error.localizedDescription } }; await MainActor.run { working = false } } }
}

struct SettingsTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var fName = ""
    @State private var fURL = ""
    @State private var moving: Double?
    @State private var back: Snapshot?
    @State private var custom = ""
    @State private var git: [(label: String, file: URL)] = []
    @State private var group = "feeds"
    var body: some View { let s = e.store, v = s.flatMap { VolumeInfo.of($0.dataURL) }
        Columns([
            Col("Data", min: 340, weight: 1, main: true) { Stack([
                Stack.part(250, 0.8) { Panel("Data location", e.storeState == .ready ? (v?.isInternal == false ? "external" : "internal") : "away", trailing: { Pill(e.storeState == .ready ? "Ready" : "Read-only", e.storeState == .ready ? C.green : C.amber) }) { VStack(alignment: .leading, spacing: 8) {
                    path("Data", s?.config.data.resolve()?.path ?? s?.config.data.path ?? ""); path("Vault", s?.config.vault.resolve()?.path ?? s?.config.vault.path ?? ""); path("Library", s?.config.wiki?.path ?? "none adopted"); if let v { path("Drive", "\(v.name), \(v.format), \(Bytes.text(v.free)) free") }
                    if let m = moving { ProgressView(value: m).tint(C.blue); Small("Copying and checking every file.") } else { HStack { Btn("Move\u{2026}") { move() }; Btn("Show in Finder") { if let s { NSWorkspace.shared.open(s.dataURL) } } }; if s?.config.vaultAdopted == true { Small("The adopted vault stays where it is. Move changes the data folder only.") } } } } },
                Stack.part(320, 1.3) { Scroll { VaultMirrorsPanel() } },
                Stack.part(330, 1.2) { DataBackupPanel(m: e.portability) },
                Stack.part(110, 0) { Panel("If a drive is unplugged") { Small(s?.mirrors == true ? "This Mac keeps a copy of notes and desk data, so you can still read everything. Saving waits until the drive is back. Nothing is written where the drive was." : "Your data is on the internal drive, so this does not apply. On an external drive, Nuzeva keeps a readable copy here.", C.text) } },
                Stack.part(220, 1.2) { Panel("Snapshots", "\(e.snapshots.count)", pad: false, trailing: { Btn("Take one now", .main) { e.attempt("Snapshot taken and checked.") { try await e.snapshot("by hand") } } }) { if e.snapshots.isEmpty { Empty("None yet", "One is taken every night at 02:00.") } else { Scroll { ForEach(e.snapshots) { x in HStack { Line(title: Clock.format(x.at, "EEE, MMM d, HH:mm"), sub: "\(x.reason) \u{00B7} \(x.files.count) files\(x.verified ? " \u{00B7} checked" : "")", dot: x.verified ? C.green : C.amber, lines: 1); Btn("Restore") { back = x } }.padding(.trailing, 8); Rule() } } } } }]) },
            Col("Adopt and sources", min: 340, weight: 1) { Stack([
                Stack.part(265, 0.8) { Panel("Adopt", "NuzeHub and SecondBrain", pad: false) { VStack(alignment: .leading, spacing: 0) { let r = s.flatMap { SafeFile.load(AdoptReport.self, from: $0.dataURL.appendingPathComponent("adoption-report.json")) }
                    Scroll { if let r { ForEach(r.lines) { l in HStack { Line(title: l.title, sub: l.detail, dot: l.state == "SKIPPED" ? C.faint : C.green); Pill(l.state, l.state == "SKIPPED" ? C.faint : C.green) }.padding(.trailing, 8) }; if !r.needsLook.isEmpty { Small("\(r.needsLook.count) notes have a header Nuzeva reads as plain text. They were not changed.", C.amber).padding(8) } } else { Small("This Mac started fresh. You can still add NuzeHub data or a Wikipedia library.", C.sub).padding(10) }
                        ForEach(git, id: \.label) { g in HStack { Line(title: "Old Git sync is still on", sub: g.label, dot: C.amber); Btn("Turn off") { e.attempt("The old Git sync is off.") { try Adopter.turnOffGitSync(g.label); git = [] } } }.padding(.trailing, 8) } }
                    HStack { Btn("Add NuzeHub data\u{2026}") { if let u = pickFolder("Choose instance.json or an export", files: true, folders: false) { e.attempt { guard let s else { return }; let n = try Adopter.importDesk(u, into: s); e.loadDesk(nil); e.reindex(); e.say("\(n) items were read. Items already here were left alone.") } } }; Btn("Wikipedia file\u{2026}") { if let u = pickFolder("Choose wikipedia.sqlite", files: true, folders: false) { e.attempt("The library is ready.") { let r = Adopter.dryRun(AdoptSources(wiki: u)); guard r.problems.isEmpty else { throw NuzevaError(r.problems[0]) }; try s?.setWiki(u); e.openWiki() } } } }.padding(8) } } },
                Stack.part(280, 1.4) { Panel("Sources", pad: false, trailing: { Seg(items: [("feeds", "Feeds"), ("hazards", "Hazards"), ("markets", "Markets")], pick: $group) }) { VStack(spacing: 0) { Scroll { switch group {
                    case "feeds": ForEach(e.feeds) { x in HStack(spacing: 8) { sw(x.name, x.enabled) { var y = x; y.enabled = $0; e.put(y) }; VStack(alignment: .leading, spacing: 1) { Text(x.name).font(.ui(12)).foregroundStyle(C.text).lineLimit(1); Text(e.world.feedsFailed[x.id] ?? URL(string: x.url)?.host ?? "").font(.mono(9.5)).foregroundStyle(e.world.feedsFailed[x.id] == nil ? C.faint : C.amber).lineLimit(1) }; Spacer(); Btn("Remove") { e.delete(x) } }.padding(.horizontal, 9).padding(.vertical, 4); Rule() }
                    case "hazards": ForEach(HazardSource.all) { x in let on = e.prefs.hazardSources.isEmpty || e.prefs.hazardSources.contains(x.id); HStack(spacing: 8) { sw(x.name, on) { n in e.setPrefs { p in var l = p.hazardSources.isEmpty ? HazardSource.all.map(\.id) : p.hazardSources; if n { l.append(x.id) } else { l.removeAll { $0 == x.id } }; p.hazardSources = l.count == HazardSource.all.count ? [] : l } }; VStack(alignment: .leading, spacing: 1) { Text(x.name).font(.ui(12)).foregroundStyle(C.text); Text(e.world.hazardsFailed[x.id] ?? x.kind.label).font(.mono(9.5)).foregroundStyle(e.world.hazardsFailed[x.id] == nil ? C.faint : C.amber).lineLimit(1) }; Spacer() }.padding(.horizontal, 9).padding(.vertical, 5); Rule() }
                    default: ForEach(MarketSource.all) { x in let i = e.prefs.marketSources.firstIndex(of: x.id); HStack(spacing: 8) { sw(x.name, i != nil) { n in e.setPrefs { p in if n { p.marketSources.append(x.id) } else if p.marketSources.count > 1 { p.marketSources.removeAll { $0 == x.id } } } }; Text(x.name).font(.ui(12)).foregroundStyle(C.text); Spacer(); if let i { Label2("asked \(["first", "second", "third", "fourth"][min(3, i)])"); if i > 0 { Btn("\u{2191}") { e.setPrefs { $0.marketSources.swapAt(i, i - 1) } } } } }.padding(.horizontal, 9).padding(.vertical, 6); Rule() } } }
                    if group == "feeds" { HStack { Field("Name", $fName).frame(width: 90); Field("Feed link", $fURL, mono: true) { addFeed() }; Btn("Add") { addFeed() } }.padding(8) } } } }]) },
            Col("Models and look", min: 320, weight: 0.9) { Stack([
                Stack.part(330, 1.4) { Panel("Models", "MLX, on this Mac", trailing: { Btn("Rescan") { e.refreshModels() } }) { Scroll { VStack(alignment: .leading, spacing: 8) {
                    choose("Answers", $e.local.answerModel, e.models.filter { !$0.forSearch }); choose("Search by meaning", $e.local.searchModel, e.models.filter(\.forSearch))
                    HStack { Small("\(e.search?.vectorCount ?? 0) of \(e.visibleNotes.count) notes indexed by meaning", C.sub); Spacer(); Btn(e.modelBusy == "Indexing" ? "Indexing" : "Index", .purple) { e.attempt("The meaning index is ready.") { _ = try await e.buildMeaning() } }.disabled(e.searchModel == nil || !e.modelBusy.isEmpty) }; Check("Use models only when I ask", $e.local.modelsOnRequestOnly); Rule(); Label2("Download from Hugging Face")
                    ForEach(ModelCatalog.suggested, id: \.id) { m in let have = e.models.contains { $0.id == m.id }; HStack { VStack(alignment: .leading, spacing: 1) { Text(m.id.split(separator: "/").last.map(String.init) ?? m.id).font(.ui(11.5)).foregroundStyle(C.text).lineLimit(1); Text(m.note).font(.mono(9.5)).foregroundStyle(C.faint).lineLimit(1) }; Spacer(); if let p = e.downloading[m.id] { Text("\(Int(p * 100))%").font(.mono(11)).foregroundStyle(C.cyan) } else if have { Pill("Here", C.green) } else { Btn("Download") { get(m.id) } } } }
                    HStack { Field("Other model: owner/name", $custom, mono: true); Btn("Download") { get(custom.trimmed) }.disabled(custom.trimmed.range(of: #"^[\w.-]+/[\w.-]+$"#, options: .regularExpression) == nil) } } } } },
                Stack.part(330, 0.6) { Panel("Appearance") { VStack(alignment: .leading, spacing: 10) { LookPicker(pick: $e.local.theme); HStack { Label2("Text").frame(width: 70, alignment: .leading); Seg(items: [(0.9, "Small"), (1.0, "Normal"), (1.15, "Large"), (1.3, "Largest")], pick: $e.local.textScale) }; HStack { Label2("Name").frame(width: 70, alignment: .leading); Field("For the greeting", Binding(get: { e.prefs.displayName }, set: { n in e.setPrefs { $0.displayName = n } })) }; Check("Capture from anywhere with \u{2325}Space", $e.local.hotkey); Rule(); Small("Nuzeva \(Nuzeva.version). Map data: Natural Earth. Earth images: NASA. Hazards: USGS, EMSC, GFZ, Smithsonian, NASA, GDACS, NOAA.") } } },
                Stack.part(250, 0.6) { AcknowledgementsPanel() },
                Stack.part(300, 0.8) { YouTubeAuthPanel() }]) },
            Col("Connections", min: 330, weight: 0.9) { ConnectionRulesPanel() }
        ]).onAppear { git = Adopter.gitSyncAgents(); e.refreshSnapshots() }.confirmationDialog("Put this snapshot back?", isPresented: Binding(get: { back != nil }, set: { if !$0 { back = nil } })) { Button("Restore") { if let b = back { e.attempt { let n = try await e.restore(b); e.say("\(n) items were put back.") } } } } message: { Text("A snapshot of the current state is taken first. Notes made since then stay.") }
    }
    func path(_ a: String, _ b: String) -> some View { HStack(alignment: .firstTextBaseline) { Label2(a).frame(width: 56, alignment: .leading); Text((b as NSString).abbreviatingWithTildeInPath).font(.mono(11)).foregroundStyle(C.text).textSelection(.enabled).lineLimit(2).truncationMode(.middle) } }
    func sw(_ n: String, _ on: Bool, _ f: @escaping (Bool) -> Void) -> some View { Toggle("", isOn: Binding(get: { on }, set: f)).labelsHidden().toggleStyle(.switch).controlSize(.mini).accessibilityLabel(n) }
    func choose(_ t: String, _ b: Binding<String>, _ l: [LocalModel]) -> some View { VStack(alignment: .leading, spacing: 4) { Label2(t); if l.isEmpty { Small("None on this Mac yet.") } else { Picker("", selection: b) { Text("None").tag("-"); ForEach(l) { Text("\($0.name) (\(Bytes.text($0.bytes)))").tag($0.id) } }.labelsHidden() } } }
    func get(_ id: String) { e.attempt("\(id) is ready.") { try await e.download(id) } }
    func addFeed() { let u = fURL.trimmed; guard let x = URL(string: u), x.scheme?.hasPrefix("http") == true else { e.say("Paste the full feed link.", bad: true); return }; e.put(FeedSource(name: fName.trimmed.isEmpty ? x.host ?? u : fName.trimmed, url: u)); fName = ""; fURL = ""; Task { await e.refreshNews() } }
    func move() { guard let s = e.store, let u = pickFolder("Put the Nuzeva folder here") else { return }; moving = 0; Task.detached { do { try s.move(to: u) { p in Task { @MainActor in moving = p } }; await MainActor.run { moving = nil; e.reindex(); e.say("Moved and checked. The old folder is still where it was.") } } catch { await MainActor.run { moving = nil; e.say(error.localizedDescription, bad: true) } } } }
}


/// Where the bundled yt-dlp notices live: inside the app, or in the repo's Vendor folder when run from a build folder.
enum Licenses {
    static var folder: URL? {
        var roots: [URL] = []
        if let r = Bundle.main.resourceURL { roots.append(r) }
        if let x = Bundle.main.executableURL?.resolvingSymlinksInPath() { var d = x.deletingLastPathComponent(); for _ in 0..<5 { roots.append(d.appendingPathComponent("Contents/Resources")); roots.append(d.appendingPathComponent("Vendor")); d = d.deletingLastPathComponent() } }
        for r in roots { for rel in ["LICENSES/yt-dlp", "licenses"] { let u = r.appendingPathComponent(rel); if FileManager.default.fileExists(atPath: u.appendingPathComponent("GPL-3.0.txt").path) { return u } } }
        return nil
    }
    static let files: [(String, String)] = [
        ("GPL-3.0.txt", "GNU General Public License version 3"),
        ("yt-dlp-LICENSE-Unlicense.txt", "yt-dlp's own license (Unlicense)"),
        ("yt-dlp-THIRD_PARTY_LICENSES.txt", "Licenses of components bundled in yt-dlp"),
        ("SOURCE-OFFER.txt", "Corresponding source for the bundled executable"),
        ("SOURCES.txt", "Inventory of the source archives: versions, SHA-256, upstream URLs")]
    /// The source archives actually in the folder, so the list always matches what ships.
    static func sources(_ f: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: f.appendingPathComponent("source").path)) ?? []).filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
}

/// Settings: names the bundled yt-dlp, its license, and where the notices and source are.
struct AcknowledgementsPanel: View {
    @State private var show = ProcessInfo.processInfo.environment["NUZEVA_LICENSES"] == "1"
    var body: some View { Panel("Acknowledgements", "bundled software") { VStack(alignment: .leading, spacing: 7) {
        Text("yt-dlp 2026.12.12").font(.ui(12.5, .semibold)).foregroundStyle(C.text)
        Small("Nuzeva includes the official standalone macOS yt-dlp to fetch YouTube transcripts. yt-dlp's own code is released under the Unlicense. The standalone executable is built with PyInstaller and includes GPLv3+ code, so the executable as a whole is licensed under the GNU General Public License version 3 or later.", C.sub)
        Small("Nuzeva runs yt-dlp as a separate helper program.", C.faint)
        HStack { Btn("Licenses and source\u{2026}") { show = true }; if let f = Licenses.folder { Btn("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f]) } } }
        if Licenses.folder == nil { Small("The license folder was not found in this copy of Nuzeva.", C.amber) }
        Spacer(minLength: 0) } }
        .sheet(isPresented: $show) { LicensesSheet { show = false } }
    }
}

struct LicensesSheet: View {
    let close: () -> Void
    @State private var pick = "GPL-3.0.txt"
    @State private var fit = LicensesSheet.fitHeight
    var body: some View { VStack(alignment: .leading, spacing: 8) {
        HStack { Text("Licenses and source").font(.ui(15, .semibold)).foregroundStyle(C.text); Spacer(); Btn("Close") { close() }.keyboardShortcut(.cancelAction) }
        Small("yt-dlp 2026.12.12 standalone macOS executable: GNU GPL version 3 or later. yt-dlp's own source code: Unlicense.", C.sub)
        if let f = Licenses.folder {
            Text((f.path as NSString).abbreviatingWithTildeInPath).font(.mono(10.5)).foregroundStyle(C.cyan).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            ScrollView { VStack(alignment: .leading, spacing: 3) {
                ForEach(Licenses.files, id: \.0) { n, d in row(f, n, d) }
                let src = Licenses.sources(f)
                Text("SOURCE ARCHIVES (\(src.count))").font(.mono(9.5, .medium)).foregroundStyle(C.faint).padding(.top, 4)
                ForEach(src, id: \.self) { n in row(f, "source/" + n, "") }
            }.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 170).background(C.tile.opacity(0.5))
            // Wraps onto a second line when the sheet is narrow. A plain HStack of these fixed-size buttons is wider than
            // the sheet, which made the whole sheet content wider than the sheet and cut off on the left and right.
            Flow(gap: 6) { ForEach(["GPL-3.0.txt", "yt-dlp-LICENSE-Unlicense.txt", "SOURCE-OFFER.txt", "SOURCES.txt", "yt-dlp-THIRD_PARTY_LICENSES.txt"], id: \.self) { n in Btn(n.replacingOccurrences(of: ".txt", with: ""), pick == n ? .main : .plain) { pick = n } } }.frame(maxWidth: .infinity, alignment: .leading)
            ScrollView { Text(Self.read(f.appendingPathComponent(pick))).font(.mono(10)).foregroundStyle(C.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(6) }.background(C.tile).overlay(Rectangle().strokeBorder(C.border))
        } else { Small("The license folder was not found in this copy of Nuzeva.", C.amber); Spacer() }
    }.padding(14).frame(minWidth: 560, idealWidth: 720, minHeight: 320, idealHeight: fit, maxHeight: fit).background(C.panel)
        // The window can be resized after the sheet opens (NUZEVA_SIZE resizes it 0.6 s after launch), so follow resizes.
        .onAppear { fit = Self.fitHeight }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { _ in fit = Self.fitHeight }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification)) { _ in fit = Self.fitHeight } }
    /// A sheet taller than its window is cut off at the bottom (at 900x600 the 600-high sheet ran past the window).
    /// Keep it inside the window's content height; the license text area scrolls.
    static var fitHeight: CGFloat {
        let w = NSApp.windows.first { $0.title == "Nuzeva" && $0.isVisible } ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        guard let h = w?.contentLayoutRect.height, h > 0 else { return 600 }
        return max(320, min(600, h - 80))
    }
    func row(_ f: URL, _ n: String, _ d: String) -> some View { let ok = FileManager.default.fileExists(atPath: f.appendingPathComponent(n).path)
        return HStack(spacing: 8) { Image(systemName: ok ? "checkmark.circle" : "xmark.circle").foregroundStyle(ok ? C.green : C.red).font(.ui(11)); Text(n).font(.mono(10.5)).foregroundStyle(C.text); if !d.isEmpty { Text(d).font(.ui(11)).foregroundStyle(C.faint).lineLimit(1) }; Spacer(minLength: 0) }.padding(.horizontal, 4) }
    static func read(_ u: URL) -> String { guard let d = try? Data(contentsOf: u) else { return "Could not read \(u.lastPathComponent)." }; let s = String(decoding: d, as: UTF8.self); return s.count > 60000 ? String(s.prefix(60000)) + "\n\u{2026} (open the file to read the rest)" : s }
}


/// Settings, Appearance: System (default, follows macOS), Dark, Light, HUDdy and HUDdy Slate.
struct LookPicker: View { @Binding var pick: String
    static let looks: [(String, String, String)] = [("system", "System", "Follows macOS"), ("dark", "Dark", "macOS dark appearance"), ("light", "Light", "macOS light appearance"), ("huddy", "HUDdy", "Navy HUD"), ("slate", "HUDdy Slate", "Slate grey")]
    var body: some View { let on = Theme.normalize(pick); VStack(alignment: .leading, spacing: 6) {
        Text("System follows macOS: Nuzeva Dark when macOS is dark, Nuzeva Light when macOS is light. System never resolves to HUDdy or HUDdy Slate.").font(.ui(10.5)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .top, spacing: 6) { ForEach(Self.looks, id: \.0) { id, name, note in Button { pick = id } label: { VStack(spacing: 3) {
            LookThumb(look: id).frame(height: 34).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(on == id ? C.blue : C.border, lineWidth: on == id ? 2 : 1))
            Text(name).font(.ui(10.5, on == id ? .semibold : .medium)).foregroundStyle(on == id ? C.blue : C.text).lineLimit(1)
            Text(note).font(.ui(8.5)).foregroundStyle(C.faint).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on == id ? [.isSelected, .isButton] : .isButton) } }
    } }
}
struct LookThumb: View { let look: String
    var body: some View { let light = look == "light", hud = look == "huddy" || look == "slate"
        let bg: Color = look == "huddy" ? Color(0x080d14) : look == "slate" ? Color(0x0a101a) : light ? Color(0xf5f5f7) : Color(0x1e1e1e)
        let accent: Color = look == "huddy" ? Color(0x38bdf8) : look == "slate" ? Color(0x58a6ff) : light ? Color(0x007aff) : Color(0x0a84ff)
        ZStack { if look == "system" { HStack(spacing: 0) { Color(0x1e1e1e); Color(0xf5f5f7) } } else { bg }
            VStack(alignment: .leading, spacing: 3) { RoundedRectangle(cornerRadius: 1.5).fill(accent).frame(width: 18, height: 3); RoundedRectangle(cornerRadius: 2).fill(hud ? accent.opacity(0.18) : light ? Color.white.opacity(0.9) : Color.white.opacity(0.12)).frame(height: 14) }.padding(5)
        } } }
