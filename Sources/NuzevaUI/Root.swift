import SwiftUI
import Carbon.HIToolbox
import NuzevaCore
import NuzevaStore
import NuzevaBrain

struct RootView: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var arrange = false
    @State private var setup = false
    @State private var code = ""
    @State private var bad = false
    @State private var lookTick = 0
    var body: some View { ZStack {
        if Theme.mac { Backdrop().ignoresSafeArea(); C.window.opacity(Theme.resolved == "light" ? 0.42 : 0.45).ignoresSafeArea(); WindowGlass(mac: true).frame(width: 0, height: 0) }
        else { C.page.ignoresSafeArea(); WindowGlass(mac: false).frame(width: 0, height: 0) }
        if !e.hasStore || setup || !e.ready && e.store == nil { if let w = AppHost.shared.blocked { blocked(w) } else if e.hasStore && !setup { VStack { ProgressView(); Text("Opening your data").font(.ui(12)).foregroundStyle(C.sub) } } else { SetupView { setup = false } } }
        else { VStack(spacing: 0) { header; Rule(); status; tab.padding(.horizontal, 10).padding(.bottom, 10).frame(maxWidth: .infinity, maxHeight: .infinity) } }
        if nav.palette { Color.black.opacity(0.5).ignoresSafeArea().onTapGesture { nav.palette = false }; CommandBar().padding(.top, 70).frame(maxHeight: .infinity, alignment: .top) }
        if let t = e.toast { Text(t.text).font(.ui(12.5)).foregroundStyle(C.text).padding(.horizontal, 14).padding(.vertical, 9).background(C.panel).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(t.bad ? C.red : C.corner)).padding(16).frame(maxWidth: 640).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).onTapGesture { e.toast = nil }.transition(.opacity) }
    }.id("\(e.local.theme)\(e.local.textScale)\(Theme.resolved)\(lookTick)").preferredColorScheme(Theme.scheme).tint(C.blue).frame(minWidth: 900, minHeight: 600)
        .onAppear { setup = !e.hasStore; Theme.apply(e.local); follow() ; if let t = Tab(rawValue: ProcessInfo.processInfo.environment["NUZEVA_TAB"] ?? e.local.lastTab) { nav.tab = t }; if let a = ProcessInfo.processInfo.environment["NUZEVA_ARTICLE"] { nav.article = a }; if ProcessInfo.processInfo.environment["NUZEVA_CONNECTIONS"] == "1" { nav.connections = true } }.onChange(of: nav.tab) { e.local.lastTab = nav.tab.rawValue }
        .sheet(isPresented: $nav.capture) { CaptureBox { nav.capture = false }.environmentObject(e) }
        .sheet(isPresented: $nav.setupAgain) { SetupView(done: { nav.setupAgain = false }, relink: true).frame(width: 720, height: 500).environmentObject(e) }
        .sheet(isPresented: $nav.unlock) { VStack(alignment: .leading, spacing: 12) { Text(e.hasPasscode ? "Unlock secret notes" : "Choose a passcode").font(.ui(16, .semibold)).foregroundStyle(C.text); Small("This hides secret notes inside Nuzeva. It is not your Mac password, and the files themselves are not encrypted.", C.sub); Field("Passcode", $code, secure: true) { unlock() }; if bad { Small("That passcode is not right.", C.red) }; HStack { Spacer(); Btn("Cancel", small: false) { code = ""; nav.unlock = false }; Btn(e.hasPasscode ? "Unlock" : "Set", .main, small: false) { unlock() } } }.padding(18).frame(width: 380).background(C.panel) }
    }
    /// Redraws when macOS switches between light and dark, so System follows it.
    func follow() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { Theme.apply(e.local); lookTick += 1 } }
    }
    func unlock() { if e.hasPasscode { bad = !e.unlock(code); if !bad { nav.unlock = false } } else { e.attempt { try e.setPasscode(code); nav.unlock = false } }; code = "" }
    func blocked(_ w: String) -> some View { VStack(spacing: 14) { AppIcon(size: 72); Text("Nuzeva is already running here").font(.ui(18, .semibold)).foregroundStyle(C.text); Text(w).font(.ui(13)).foregroundStyle(C.sub).multilineTextAlignment(.center).frame(maxWidth: 420); HStack { Btn("Try again", small: false) { AppHost.shared.boot() }; Btn("Stop it and open here", .main, small: false) { AppHost.shared.stopHeadless() } } } }

    var header: some View { GeometryReader { g in let tight = g.size.width < 1180, k = Theme.scale
        HStack(spacing: 10) {
            AppIcon(size: 28); if !tight { VStack(alignment: .leading, spacing: 0) { Text("Nuzeva").font(.ui(15, .semibold)).foregroundStyle(C.text); Text("World + second brain").font(.mono(9)).foregroundStyle(C.faint) }.fixedSize() }
            Spacer(minLength: 0)
            ScrollView(.horizontal) { HStack(spacing: 0) { ForEach(Tab.allCases) { t in Button { nav.tab = t } label: { Text(t.rawValue).font(Theme.mac ? .ui(tight ? 10.5 : 12, nav.tab == t ? .semibold : .regular) : .mono(tight ? 9.5 : 10.5, .medium)).tracking(tight || Theme.mac ? 0 : 0.3).foregroundStyle(Theme.mac && nav.tab == t ? .white : nav.tab == t ? C.text : C.sub).lineLimit(1).fixedSize().padding(.horizontal, tight ? 5.5 : 8).frame(height: 44).background { if Theme.mac && nav.tab == t { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(C.blue).frame(height: 22) } }.overlay(alignment: .bottom) { if nav.tab == t && !Theme.mac { Rectangle().fill(C.blue).frame(height: 2) } }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(nav.tab == t ? [.isSelected, .isButton] : .isButton) } } }.scrollIndicators(.hidden).fixedSize(horizontal: tight ? g.size.width > 860 * k : g.size.width > 1100 * k, vertical: false)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) { Text(e.isPrimary ? "PRIMARY" : "CLIENT OF").font(.mono(9)).foregroundStyle(C.faint); HStack(spacing: 4) { Dot(color: e.isPrimary || e.sync.connected ? C.green : C.amber); Text(e.fleet?.primary?.info.name ?? e.macName).font(.ui(11.5, .semibold)).foregroundStyle(C.text).lineLimit(1) } }.frame(maxWidth: tight ? 88 : 150, alignment: .trailing)
        }.padding(.leading, 80).padding(.trailing, 12).frame(height: 44)
    }.frame(height: 44).background(Theme.mac ? Color.clear : C.window) }

    var status: some View { let on = e.feeds.filter(\.enabled).count; return GeometryReader { g in HStack(spacing: 6) {
        if e.storeState != .ready { Button { nav.tab = .settings } label: { Pill("Data drive away \u{00B7} read-only", C.red) }.buttonStyle(.plain) }
        if e.link?.isFrozen == true { Pill("Moving the Primary", C.amber) }
        Pill("Vault \(e.index.notes.count.formatted()) notes", C.purple); if g.size.width > 760 { Pill("Feeds \(e.world.feedsOK.count)/\(on)", e.world.feedsOK.count >= on && on > 0 ? C.green : C.amber) }
        if g.size.width > 1000 { Pill(e.answerModel != nil ? "MLX ready \u{00B7} on device" : "No model chosen", e.answerModel != nil ? C.purple : C.sub) }
        if g.size.width > 1160 { let m = e.fleet?.devices ?? [], up = m.filter { $0.isOnline || $0.id == e.link?.me.id || ($0.id == e.fleet?.primaryID && e.sync.connected) }.count; Pill("\(up) of \(max(1, m.count)) Macs online", up == max(1, m.count) ? C.green : C.amber) }
        if !e.isPrimary, e.sync.waiting > 0 { Pill("\(e.sync.waiting) waiting", C.amber) }
        Spacer(minLength: 4); if nav.tab == .hud { Btn("Arrange") { arrange.toggle() } }
        Button { nav.palette = true } label: { HStack { Image(systemName: "magnifyingglass").font(.ui(10)); Text("Search world + brain, or jump to\u{2026}").font(.ui(11.5)).lineLimit(1); Spacer(minLength: 4); Text("\u{2318}K").font(.mono(10)) }.foregroundStyle(C.faint).padding(.horizontal, 9).frame(minWidth: 120, maxWidth: 270).frame(height: 24).background(C.tile).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(C.border)).contentShape(Rectangle()) }.buttonStyle(.plain)
        if nav.tab == .brain { Btn("+ New note", .main) { e.attempt { nav.open(note: try e.newNote("Untitled \(Clock.format(Date(), "HH.mm.ss"))", folder: nav.folder.isEmpty || nav.folder == "Templates" ? "00 Inbox" : nav.folder), e) } } } else { Btn("+ Capture", .main) { nav.capture = true } }
    }.padding(.horizontal, 12).frame(maxHeight: .infinity) }.frame(height: 38) }

    @ViewBuilder var tab: some View { switch nav.tab { case .hud: HudTab(arrange: $arrange); case .globe: GlobeTab(); case .map: MapTab(); case .news: NewsTab(); case .markets: MarketsTab(); case .day: DayTab(); case .brain: BrainTab(); case .graph: GraphTab(); case .library: LibraryTab(); case .ytt: YTTTab(); case .assistant: AssistantTab(); case .systems: SystemsTab(); case .settings: SettingsTab() } }
}

struct CommandBar: View { @EnvironmentObject var e: Engine; @EnvironmentObject var nav: Nav; @State private var q = ""; @State private var hits: [SearchHit] = []; @State private var at = 0; @FocusState private var on: Bool
    struct Item: Identifiable { let id: String, title: String, sub: String, color: Color, go: () -> Void }
    var items: [Item] { let s = q.trimmed.lowercased()
        var l = Tab.allCases.filter { s.isEmpty || $0.rawValue.lowercased().hasPrefix(s) }.map { t in Item(id: "t" + t.rawValue, title: t.rawValue.capitalized, sub: "Tab", color: C.blue) { nav.tab = t } }
        guard !s.isEmpty else { return l }
        l += hits.prefix(8).compactMap { h in e.note(h.path).map { n in Item(id: "n" + h.path, title: n.title, sub: n.isTranscript ? "Transcript" : n.folder, color: C.purple) { nav.open(note: h.path, e) } } }
        l += e.ranked.filter { "\($0.story.title) \($0.story.source)".lowercased().contains(s) }.prefix(5).map { r in Item(id: "s" + r.id, title: r.story.title, sub: r.story.source, color: C.amber) { nav.story = r.id; nav.tab = .news } }
        l += e.watch.filter { "\($0.id) \($0.label)".lowercased().contains(s) }.prefix(3).map { w in Item(id: "w" + w.id, title: e.label(w.id), sub: w.id, color: C.green) { nav.symbol = w.id; nav.tab = .markets } }
        l.append(Item(id: "ask", title: "Ask: \(q)", sub: "Assistant", color: C.purple) { nav.askSeed = q; nav.tab = .assistant }); l.append(Item(id: "new", title: "New note: \(q)", sub: "Inbox", color: C.cyan) { e.attempt { nav.open(note: try e.newNote(q), e) } }); return l }
    var body: some View { let l = items; VStack(spacing: 0) { TextField("", text: $q, prompt: Text("Search world and brain, or jump to a tab").foregroundStyle(C.faint)).textFieldStyle(.plain).font(.ui(16)).foregroundStyle(C.text).padding(14).focused($on).onSubmit { if l.indices.contains(at) { go(l[at]) } }.onKeyPress(.downArrow) { at = min(l.count - 1, at + 1); return .handled }.onKeyPress(.upArrow) { at = max(0, at - 1); return .handled }.onKeyPress(.escape) { nav.palette = false; return .handled }; Rule()
        ScrollView { VStack(spacing: 0) { ForEach(Array(l.enumerated()), id: \.element.id) { i, x in Line(title: x.title, trail: x.sub, dot: x.color, selected: i == at, lines: 1) { go(x) } } }.padding(5) }.frame(maxHeight: 360).fixedSize(horizontal: false, vertical: true) }.frame(width: 600).background(C.panel).overlay(Rectangle().strokeBorder(C.corner)).shadow(radius: 24).onAppear { on = true }
            .onChange(of: q) { at = 0; let s = q; Task { let h = await e.find(s, limit: 8); if s == q { hits = h } } } }
    func go(_ x: Item) { nav.palette = false; x.go() }
}
struct CaptureBox: View { @EnvironmentObject var e: Engine; let close: () -> Void; @State private var t = ""; @State private var task = false
    var body: some View { VStack(alignment: .leading, spacing: 10) { HStack { Text("Capture").font(.ui(15, .semibold)).foregroundStyle(C.text); Spacer(); Seg(items: [(false, "Note"), (true, "Task")], pick: $task) }; Editor(text: $t) { save() }.frame(height: 130).background(C.tile).overlay(Rectangle().strokeBorder(C.border)); HStack { Small(task ? "Goes to Day." : "Goes to 00 Inbox. The first line is the title."); Spacer(); Btn("Cancel", small: false) { close() }.keyboardShortcut(.cancelAction); Btn("Save", .main, small: false) { save() }.keyboardShortcut(.return, modifiers: .command).disabled(t.trimmed.isEmpty) } }.padding(16).frame(width: 460).background(C.panel).preferredColorScheme(Theme.scheme) }
    func save() { guard !t.trimmed.isEmpty else { return }; if task { e.put(TaskItem(title: t.trimmed.components(separatedBy: "\n")[0], notes: t.trimmed.components(separatedBy: "\n").dropFirst().joined(separator: "\n"))); close() } else { do { _ = try e.capture(t); e.say("Captured to your inbox."); close() } catch { e.say(error.localizedDescription, bad: true) } } } }

/// Owns the engine for the window app.
@MainActor final class AppHost: ObservableObject {
    static let shared = AppHost(); let paths = AppPaths(); lazy var engine = Engine(paths: paths); let nav = Nav(); lazy var lock = NodeLock(paths); @Published var blocked: String?; var hot: HotKey?, box: NSPanel?
    nonisolated static var port: UInt16 { ProcessInfo.processInfo.environment["NUZEVA_PORT"].flatMap(UInt16.init) ?? Nuzeva.port }
    func notePort() { lock.note("app", port: engine.link?.port ?? 0) }
    func boot() { blocked = nil; guard lock.take("app") else { let o = NodeLock.owner(paths); blocked = o?.kind == "headless" ? "A headless Primary is running for this user (process \(o!.pid)). It and the window share the same data, so only one can run at a time." : "Another copy of Nuzeva is open for this user."; engine.objectWillChange.send(); return }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { AppHost.shared.engine.stop(); AppHost.shared.lock.free() } }
        if engine.hasStore { Task { do { try await engine.open(port: Self.port); notePort() } catch { engine.say(error.localizedDescription, bad: true); blocked = error.localizedDescription } } }
        if engine.local.hotkey { hot = HotKey { AppHost.shared.quick() } } }
    func stopHeadless() { LoginAgent.remove(); if let o = NodeLock.owner(paths), o.kind == "headless", o.pid > 0 { kill(o.pid, SIGTERM) }; Task { for _ in 0..<50 where NodeLock.owner(paths) != nil { try? await Task.sleep(nanoseconds: 100_000_000) }; boot() } }
    /// The small capture window that opens over any app.
    func quick() { guard engine.ready else { return }; box?.close(); let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 240), styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false); p.titlebarAppearsTransparent = true; p.titleVisibility = .hidden; p.level = .floating; p.isReleasedWhenClosed = false; p.contentView = NSHostingView(rootView: CaptureBox { [weak p] in p?.close() }.environmentObject(engine)); p.center(); p.makeKeyAndOrderFront(nil); box = p }
}
/// A global shortcut that needs no Accessibility permission.
final class HotKey { private var ref: EventHotKeyRef?, handler: EventHandlerRef?; let fire: () -> Void
    init?(_ f: @escaping () -> Void) { fire = f; var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)); let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, p in Unmanaged<HotKey>.fromOpaque(p!).takeUnretainedValue().fire(); return noErr }, 1, &t, me, &handler); guard RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), EventHotKeyID(signature: 0x4E5A5641, id: 1), GetApplicationEventTarget(), 0, &ref) == noErr else { return nil } }
    deinit { if let ref { UnregisterEventHotKey(ref) }; if let handler { RemoveEventHandler(handler) } } }

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { MainActor.assumeIsolated { AppHost.shared.boot(); NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true); if let s = ProcessInfo.processInfo.environment["NUZEVA_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), s.count == 2 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if let w = NSApp.windows.first(where: \.canBecomeMain) { w.setFrame(NSRect(x: 20, y: 20, width: s[0], height: s[1]), display: true); w.orderFrontRegardless() } } } } }
    /// Double-clicking a .nuzevabundle opens its preview. Nothing is imported until you say so.
    func application(_ a: NSApplication, open urls: [URL]) { MainActor.assumeIsolated { guard let u = urls.first(where: { $0.pathExtension.lowercased() == "nuzevabundle" }) else { return }; AppHost.shared.nav.tab = .settings; AppHost.shared.engine.portability.open(u) } }
    // The Primary keeps serving other Macs when its window is closed. Quit from the menu to stop it.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}
public struct NuzevaMain: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate; @StateObject private var host = AppHost.shared
    public init() {}
    public var body: some Scene { Window("Nuzeva", id: "main") { RootView().environmentObject(host.engine).environmentObject(host.nav) }.windowStyle(.hiddenTitleBar).defaultSize(width: 1440, height: 900).windowResizability(.contentMinSize)
        .commands { CommandGroup(replacing: .newItem) { Button("New Note") { host.nav.tab = .brain; host.engine.attempt { host.nav.open(note: try host.engine.newNote("Untitled \(Clock.format(Date(), "HH.mm.ss"))"), host.engine) } }.keyboardShortcut("n"); Button("Capture") { host.nav.capture = true }.keyboardShortcut("n", modifiers: [.command, .shift]); Button("Today's Note") { host.engine.attempt { host.nav.open(note: try host.engine.daily(), host.engine) } }.keyboardShortcut("d") }
            CommandGroup(after: .toolbar) { Button("Search") { host.nav.palette.toggle() }.keyboardShortcut("k"); Button("Refresh Everything") { let e = host.engine; Task { await e.refreshNews(); await e.refreshHazards(); await e.refreshQuotes(); await e.link?.syncNow(); e.reindex() } }.keyboardShortcut("r"); Divider(); ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in if i < 9 { Button(t.rawValue.capitalized) { host.nav.tab = t }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) } else { Button(t.rawValue.capitalized) { host.nav.tab = t } } }; Divider() } } }
}
