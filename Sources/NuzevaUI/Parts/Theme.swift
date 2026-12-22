import SwiftUI
import NuzevaCore

public struct Palette: Sendable {
    let page: UInt32, window: UInt32, panel: UInt32, tile: UInt32, border: UInt32, corner: UInt32, text: UInt32, sub: UInt32, faint: UInt32, blue: UInt32, button: UInt32, purple: UInt32, purpleFill: UInt32, green: UInt32, amber: UInt32, red: UInt32, cyan: UInt32, selected: UInt32, grid: UInt32
    static let slate = Palette(page: 0x050a12, window: 0x0a101a, panel: 0x0e1622, tile: 0x0b1320, border: 0x1f2d40, corner: 0x3d8fe8, text: 0xe6edf3, sub: 0x9fb0c5, faint: 0x8292a8, blue: 0x58a6ff, button: 0x2279e6, purple: 0xcba6ff, purpleFill: 0x1b1230, green: 0x56d364, amber: 0xe3b341, red: 0xff8a83, cyan: 0x5fdbe8, selected: 0x0f2138, grid: 0x1a2738)
    static let huddy = Palette(page: 0x04070c, window: 0x080d14, panel: 0x0c1420, tile: 0x0a111b, border: 0x1e3a5f, corner: 0x22d3ee, text: 0xebf5ff, sub: 0x9cc0e2, faint: 0x7f9fc0, blue: 0x38bdf8, button: 0x0284c7, purple: 0xd3a4ff, purpleFill: 0x1c1033, green: 0x34d399, amber: 0xfbbf24, red: 0xfb8c9a, cyan: 0x22d3ee, selected: 0x0d2740, grid: 0x15283f)
}
/// The two looks. Changing it redraws the window.
public enum Theme {
    nonisolated(unsafe) static var p = Palette.slate
    nonisolated(unsafe) static var scale: CGFloat = 1
    static func apply(_ l: LocalPrefs) { p = l.theme == "huddy" ? .huddy : .slate; scale = CGFloat(min(1.35, max(0.85, l.textScale))) }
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
    static func mono(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s * Theme.scale, weight: w, design: .monospaced) }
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
    @Published var seconds: Int?
    func open(note p: String, _ e: Engine) { if let n = e.index.notes[p], n.isTranscript { transcript = p; tab = .library } else { note = p; if let f = p.split(separator: "/").first, p.contains("/") { folder = String(f) }; tag = nil; tab = .brain } }
    func open(source s: SourceRef, _ e: Engine) {
        switch s.kind { case "note": open(note: s.ref, e); case "transcript": transcript = s.ref; let t = s.detail.split(separator: " ").last?.split(separator: ":").compactMap { Int($0) } ?? []; seconds = t.count == 3 ? t[0] * 3600 + t[1] * 60 + t[2] : nil; tab = .library; case "news": story = s.ref; tab = .news; default: article = s.ref; tab = .library }
    }
}
