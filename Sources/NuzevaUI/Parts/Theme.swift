import SwiftUI
import NuzevaCore
import NuzevaLibrary

public struct Palette: Sendable {
    let page: UInt32, window: UInt32, panel: UInt32, tile: UInt32, border: UInt32, corner: UInt32, text: UInt32, sub: UInt32, faint: UInt32, blue: UInt32, button: UInt32, purple: UInt32, purpleFill: UInt32, green: UInt32, amber: UInt32, red: UInt32, cyan: UInt32, selected: UInt32, grid: UInt32
    static let slate = Palette(page: 0x050a12, window: 0x0a101a, panel: 0x0e1622, tile: 0x0b1320, border: 0x1f2d40, corner: 0x3d8fe8, text: 0xe6edf3, sub: 0x9fb0c5, faint: 0x8292a8, blue: 0x58a6ff, button: 0x2279e6, purple: 0xcba6ff, purpleFill: 0x1b1230, green: 0x56d364, amber: 0xe3b341, red: 0xff8a83, cyan: 0x5fdbe8, selected: 0x0f2138, grid: 0x1a2738)
    /// The new macOS-style looks. Window, text and accent are the approved colors.
    static let dark = Palette(page: 0x1e1e1e, window: 0x1e1e1e, panel: 0x2a2a2c, tile: 0x323234, border: 0x3d3d40, corner: 0x3d3d40, text: 0xf5f5f7, sub: 0xb8b8bd, faint: 0x98989d, blue: 0x0a84ff, button: 0x0a84ff, purple: 0xbf5af2, purpleFill: 0x3a2a4a, green: 0x30d158, amber: 0xffd60a, red: 0xff453a, cyan: 0x64d2ff, selected: 0x0a3a6b, grid: 0x3a3a3c)
    static let light = Palette(page: 0xf5f5f7, window: 0xf5f5f7, panel: 0xffffff, tile: 0xf0f0f3, border: 0xdcdce0, corner: 0xdcdce0, text: 0x1d1d1f, sub: 0x515154, faint: 0x6e6e73, blue: 0x007aff, button: 0x007aff, purple: 0x8944ab, purpleFill: 0xefe6f7, green: 0x248a3d, amber: 0xa05a00, red: 0xd70015, cyan: 0x0071a4, selected: 0xd9e9ff, grid: 0xe5e5ea)
    static let huddy = Palette(page: 0x04070c, window: 0x080d14, panel: 0x0c1420, tile: 0x0a111b, border: 0x1e3a5f, corner: 0x22d3ee, text: 0xebf5ff, sub: 0x9cc0e2, faint: 0x7f9fc0, blue: 0x38bdf8, button: 0x0284c7, purple: 0xd3a4ff, purpleFill: 0x1c1033, green: 0x34d399, amber: 0xfbbf24, red: 0xfb8c9a, cyan: 0x22d3ee, selected: 0x0d2740, grid: 0x15283f)
}
/// The looks. "system" (the default) follows macOS: the new Dark when macOS is dark, the new Light when macOS is light.
/// Saved "slate" and "huddy" keep their old looks (HUDdy Slate and HUDdy). Changing the look redraws the window.
public enum Theme {
    nonisolated(unsafe) static var p = Palette.slate
    nonisolated(unsafe) static var scale: CGFloat = 1
    /// The saved choice, normalized.
    nonisolated(unsafe) static var choice = "system"
    /// The look actually drawn: "dark", "light", "huddy" or "slate".
    nonisolated(unsafe) static var resolved = "slate"
    /// True for the new Dark and Light looks.
    static var mac: Bool { resolved == "dark" || resolved == "light" }
    static var scheme: ColorScheme? { mac ? (resolved == "light" ? .light : .dark) : .dark }
    static let choices = ["system", "dark", "light", "huddy", "slate"]
    static func normalize(_ t: String) -> String { choices.contains(t) ? t : "system" }
    /// macOS appearance as this app sees it: the per-app setting if one exists, otherwise the system setting.
    static var systemIsDark: Bool {
        if let app = Bundle.main.bundleIdentifier, let s = UserDefaults.standard.persistentDomain(forName: app)?["AppleInterfaceStyle"] as? String { return s == "Dark" }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }
    /// nil lets the window follow macOS; a fixed look pins the appearance so native controls and materials match it.
    static var appearance: NSAppearance? { choice == "system" ? nil : NSAppearance(named: resolved == "light" ? .aqua : .darkAqua) }
    static func apply(_ l: LocalPrefs) {
        choice = normalize(l.theme)
        resolved = choice == "system" ? (systemIsDark ? "dark" : "light") : choice
        switch resolved { case "huddy": p = .huddy; case "dark": p = .dark; case "light": p = .light; default: p = .slate }
        scale = CGFloat(min(1.35, max(0.85, l.textScale)))
        NSApp?.appearance = appearance
    }
}
extension String { /// HUD chrome is uppercase; the macOS looks use the text as written.
    var chrome: String { Theme.mac ? self : uppercased() } }
/// Native behind-window blur for the new Dark and Light looks. HUD looks keep their painted page.
struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
/// Lets the desktop show through the window only while a macOS look is drawn.
struct WindowGlass: NSViewRepresentable {
    let mac: Bool
    func makeNSView(context: Context) -> NSView { let v = NSView(); DispatchQueue.main.async { tune(v) }; return v }
    func updateNSView(_ v: NSView, context: Context) { DispatchQueue.main.async { tune(v) } }
    func tune(_ v: NSView) { for w in NSApp?.windows ?? [] where w.canBecomeMain { w.isOpaque = !mac; w.backgroundColor = mac ? .clear : NSColor(C.page); } }
}
extension Color { init(_ h: UInt32, _ a: Double = 1) { self.init(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, opacity: a) } }
enum C {
    static var page: Color { Color(Theme.p.page) }; static var window: Color { Color(Theme.p.window) }; static var panel: Color { Color(Theme.p.panel) }; static var tile: Color { Color(Theme.p.tile) }; static var border: Color { Color(Theme.p.border) }; static var corner: Color { Color(Theme.p.corner) }
    static var text: Color { Color(Theme.p.text) }; static var sub: Color { Color(Theme.p.sub) }; static var faint: Color { Color(Theme.p.faint) }; static var blue: Color { Color(Theme.p.blue) }; static var button: Color { Color(Theme.p.button) }; static var purple: Color { Color(Theme.p.purple) }
    static var purpleFill: Color { Color(Theme.p.purpleFill) }; static var green: Color { Color(Theme.p.green) }; static var amber: Color { Color(Theme.p.amber) }; static var red: Color { Color(Theme.p.red) }; static var cyan: Color { Color(Theme.p.cyan) }; static var selected: Color { Color(Theme.p.selected) }; static var grid: Color { Color(Theme.p.grid) }
    static func rgb(_ h: UInt32) -> SIMD3<Float> { [Float(h >> 16 & 255) / 255, Float(h >> 8 & 255) / 255, Float(h & 255) / 255] }
}
extension Font {
    static func ui(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s * Theme.scale, weight: w) }
    static func mono(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s * Theme.scale, weight: w, design: Theme.mac ? .default : .monospaced) }
}

enum Tab: String, CaseIterable, Identifiable { case hud = "HUD", globe = "GLOBE", map = "MAP", news = "NEWS", markets = "MARKETS", day = "DAY", brain = "BRAIN", graph = "GRAPH", library = "LIBRARY", ytt = "YTT", assistant = "ASSISTANT", systems = "SYSTEMS", settings = "SETTINGS"; var id: String { rawValue } }

/// Where the window is and what is selected. Kept apart from the engine so the headless Primary has none of it.
@MainActor final class Nav: ObservableObject {
    @Published var tab = Tab.hud
    @Published var note: String?
    @Published var folder = "00 Inbox"
    @Published var tag: String?
    @Published var story: String?
    @Published var hazard: String?
    @Published var country: String?
    @Published var symbol: String?
    @Published var transcript: String?
    @Published var article: String?
    @Published var chat: String?
    @Published var palette = false
    @Published var capture = false
    @Published var unlock = false
    @Published var setupAgain = false
    @Published var askSeed: String?
    /// An article the next question is about.
    @Published var askAbout: WikiArticle?
    /// The connection shown in Brain, and whether Brain shows connections instead of the note.
    @Published var insight: String?
    @Published var connections = false
    @Published var seconds: Int?
    func open(note p: String, _ e: Engine) { if let n = e.index.notes[p], n.isTranscript { transcript = p; tab = .library } else { note = p; if let f = p.split(separator: "/").first, p.contains("/") { folder = String(f) }; tag = nil; connections = false; tab = .brain } }
    /// Opens a source of a connection: a note, a transcript or a story.
    func open(item id: String, _ e: Engine) { if id.hasPrefix("http") { if e.ranked.contains(where: { $0.id == id }) { story = id; tab = .news } else { openURL(id) } } else if e.note(id) != nil { open(note: id, e) } else { e.say("That note is not here any more.", bad: true) } }
    func show(insight id: String?) { insight = id; connections = true; tab = .brain }
    func open(source s: SourceRef, _ e: Engine) {
        switch s.kind { case "note": open(note: s.ref, e); case "transcript": transcript = s.ref; let t = s.detail.split(separator: " ").last?.split(separator: ":").compactMap { Int($0) } ?? []; seconds = t.count == 3 ? t[0] * 3600 + t[1] * 60 + t[2] : nil; tab = .library; case "news": story = s.ref; tab = .news; default: article = s.ref; tab = .library }
    }
}
