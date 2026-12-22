import SwiftUI
import NuzevaCore
import NuzevaStore
import NuzevaLink
import NuzevaAdopt
import NuzevaMLX

struct SetupView: View {
    @EnvironmentObject var e: Engine
    @State private var step = 1
    @State private var way = "fresh"
    @State private var place = FileManager.default.homeDirectoryForCurrentUser
    @State private var src = AdoptSources()
    @State private var report: AdoptReport?
    @State private var busy = ""
    @State private var error = ""
    @State private var code = ""
    @State private var address = ""
    @State private var port = String(Nuzeva.port)
    @State private var pickMac: String?
    @State private var useVault = false
    @StateObject private var finder = Finder()
    let done: () -> Void; var relink = false
    var data: URL { place.appendingPathComponent("Nuzeva") }
    var body: some View { VStack(spacing: 0) {
        HStack(spacing: 12) { AppIcon(size: 40); VStack(alignment: .leading, spacing: 2) { Text(relink ? "Link this Mac" : "Set up Nuzeva").font(.ui(20, .semibold)).foregroundStyle(C.text); Text("No account, no administrator password").font(.mono(11)).foregroundStyle(C.faint) }; Spacer(); ForEach(1...(relink ? 1 : 3), id: \.self) { i in HStack(spacing: 5) { Text("\(i)").font(.mono(11, .bold)).foregroundStyle(step == i ? .white : C.sub).frame(width: 20, height: 20).background(Circle().fill(step == i ? C.button : C.tile)).overlay(Circle().strokeBorder(C.border)); Text(relink ? "Join" : ["Start", "Place", "Models"][i - 1]).font(.ui(11.5)).foregroundStyle(step == i ? C.text : C.faint) } }; if relink { Btn("Close") { done() } } }.padding(16)
        Rule()
        BarScroll { VStack(alignment: .leading, spacing: 12) { if relink { join } else if step == 1 { start } else if step == 2 { where_ } else { models }; if !busy.isEmpty { HStack { ProgressView().controlSize(.small); Text(busy).font(.ui(12)).foregroundStyle(C.sub) } }; if !error.isEmpty { Text(error).font(.ui(12.5)).foregroundStyle(C.red).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(C.red.opacity(0.08)).overlay(Rectangle().strokeBorder(C.red.opacity(0.4))) } }.padding(18).frame(maxWidth: 980, alignment: .leading).frame(maxWidth: .infinity) }
        Rule()
        HStack { if step > 1, !e.ready { Btn("Back", small: false) { step -= 1; error = "" } }; Spacer(); if relink { Btn("Link this Mac", .main, small: false) { finish() }.disabled(!canJoin || !busy.isEmpty) } else if step == 1 { Btn("Continue", .main, small: false) { step = 2; if way == "adopt" { suggest() } } } else if step == 2 { Btn(way == "fresh" ? "Create" : way == "adopt" ? "Adopt" : "Link this Mac", .main, small: false) { finish() }.disabled(!ready || !busy.isEmpty) } else { Btn("Open Nuzeva", .main, small: false) { done() } } }.padding(14)
    }.background(C.window).onAppear { if relink { way = "join" } else if let w = ProcessInfo.processInfo.environment["NUZEVA_SETUP"] { way = w; step = 2; if w == "adopt" { suggest() } else if w == "join", let j = ProcessInfo.processInfo.environment["NUZEVA_JOIN"]?.split(separator: " ").map(String.init), j.count == 3 { address = j[0]; port = j[1]; code = j[2]; if canJoin { finish() } } }; if !relink { finder.start(e.paths) } }.onDisappear { finder.stop() } }

    var start: some View { VStack(alignment: .leading, spacing: 12) { Text("How do you want to begin?").font(.ui(16, .semibold)).foregroundStyle(C.text)
        HStack(alignment: .top, spacing: 10) { choices }.fixedSize(horizontal: false, vertical: true) } }
    @ViewBuilder var choices: some View {
        choice("fresh", "Start fresh", "Creates an empty vault with a few starter notes, and the starter feeds and topics.", "This Mac becomes the Primary")
        choice("adopt", "Adopt my data", "Uses your SecondBrain vault, transcripts and Wikipedia file where they are, and copies in your NuzeHub desk.", "This Mac becomes the Primary")
        choice("join", "Join a Primary", "Links to a Mac that already runs Nuzeva, with its 6-digit code. This Mac keeps its own full copy.", "This Mac becomes a client") }
    func choice(_ id: String, _ t: String, _ x: String, _ r: String) -> some View { Button { way = id } label: { VStack(alignment: .leading, spacing: 8) { HStack { Image(systemName: way == id ? "largecircle.fill.circle" : "circle").foregroundStyle(way == id ? C.blue : C.faint); Text(t).font(.ui(14, .semibold)).foregroundStyle(C.text) }; Text(x).font(.ui(12.5)).foregroundStyle(C.sub).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true); Text(r.uppercased()).font(.mono(9.5)).foregroundStyle(C.cyan) }.padding(14).frame(maxWidth: .infinity, minHeight: 130, maxHeight: .infinity, alignment: .topLeading).background(way == id ? C.selected : C.panel).overlay(Rectangle().strokeBorder(way == id ? C.corner : C.border)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(way == id ? .isSelected : []) }

    @ViewBuilder var where_: some View {
        if way == "adopt" { adopt }
        if way == "join" { join }
        Text(way == "adopt" ? "Where should Nuzeva keep its own data?" : "Where should your data live?").font(.ui(15, .semibold)).foregroundStyle(C.text).padding(.top, way == "fresh" ? 0 : 8)
        VStack(spacing: 0) { spot("This Mac", FileManager.default.homeDirectoryForCurrentUser); ForEach(VolumeInfo.external()) { v in spot(v.name, URL(fileURLWithPath: v.path)) }; if place != FileManager.default.homeDirectoryForCurrentUser, !VolumeInfo.external().contains(where: { $0.path == place.path }) { spot(place.lastPathComponent, place) } }.background(C.panel).overlay(Rectangle().strokeBorder(C.border))
        HStack { Btn("Choose another folder\u{2026}") { if let u = pickFolder("Put the Nuzeva folder here") { place = u } }; Text((data.path as NSString).abbreviatingWithTildeInPath).font(.mono(11)).foregroundStyle(C.sub).lineLimit(1).truncationMode(.middle) }
        if let v = VolumeInfo.of(place), !v.isInternal { Small("On an external drive, Nuzeva keeps a readable copy on this Mac for when the drive is away.", C.sub) }
        if !(way == "join" && e.ready), FileManager.default.fileExists(atPath: data.path) { Small("There is already a Nuzeva folder there. Choose another place.", C.amber) }
    }
    func spot(_ n: String, _ u: URL) -> some View { let v = VolumeInfo.of(u); return Line(title: n, sub: v.map { "\($0.format) \u{00B7} \(Bytes.text($0.free)) free\($0.writable ? "" : " \u{00B7} read-only")" } ?? "", trail: v?.isInternal == false ? "external" : "internal", dot: place == u ? C.green : C.faint, selected: place == u) { place = u } }

    var adopt: some View { VStack(alignment: .leading, spacing: 8) { Text("What should Nuzeva adopt?").font(.ui(15, .semibold)).foregroundStyle(C.text); Small("Nothing is written while you look. The vault stays where it is, and the originals are never changed or deleted.", C.sub)
        VStack(spacing: 0) { ForEach(report?.lines ?? []) { l in HStack { Line(title: l.title, sub: l.detail, dot: l.state == "READY" ? C.green : l.state == "PROBLEM" ? C.red : C.faint); Pill(l.state, l.state == "READY" ? C.green : l.state == "PROBLEM" ? C.red : C.faint); if Self.pickable.contains(l.title) { Btn("Choose\u{2026}") { choose(l.title) }; if l.state != "SKIPPED" { Btn("Skip") { set(l.title, nil) } } } }.padding(.trailing, 8); Rule() } }.background(C.panel).overlay(Rectangle().strokeBorder(C.border))
        if let r = report { if r.secret > 0 { Small("Secret notes: \(r.secret). They stay hidden until you unlock them.", C.sub) }; if !r.needsLook.isEmpty { Small("Notes with an unreadable header: \(r.needsLook.count). They are kept as they are.", C.amber) }; if r.gitSync { Small("This vault uses Git. Nuzeva's own sync replaces the 10-minute Git sync; you can turn that off in Settings. The Git history stays.", C.amber) }; if !r.keysFound.isEmpty { Small("NuzeHub has saved service keys (\(r.keysFound.joined(separator: ", "))). They are not copied.", C.sub) } }
    } }
    static let pickable = ["NuzeHub data folder", "SecondBrain vault", "Offline Wikipedia"]
    func set(_ t: String, _ u: URL?) { switch t { case "SecondBrain vault": src.vault = u; case "Offline Wikipedia": src.wiki = u; case "NuzeHub data folder": src.nuzehub = u; default: return }; look() }
    func choose(_ t: String) { if let u = pickFolder("Choose \(t)", files: t != "SecondBrain vault", folders: t != "Offline Wikipedia") { set(t, u) } }
    func suggest() { src = Adopter.suggest(); look() }
    func look() { let s = src; busy = "Looking at your data"; Task.detached { let r = Adopter.dryRun(s); await MainActor.run { report = r; busy = "" } } }

    var join: some View { VStack(alignment: .leading, spacing: 10) { Text("Which Primary?").font(.ui(15, .semibold)).foregroundStyle(C.text); let l = (relink ? e.nearby : finder.found).filter { $0.role == "primary" }
        VStack(spacing: 0) { if l.isEmpty { Small("Looking for Macs over Thunderbolt, Ethernet and Wi-Fi. You can also type an address.", C.sub).padding(12).frame(maxWidth: .infinity, alignment: .leading) }; ForEach(l) { m in Line(title: m.name, sub: "Primary", trail: m.link.rawValue, dot: C.green, trailColor: C.cyan, selected: pickMac == m.id) { pickMac = m.id; address = "" } } }.background(C.panel).overlay(Rectangle().strokeBorder(C.border))
        HStack { Field("Or an address, like mac-mini.local", $address, mono: true).onChange(of: address) { if !address.isEmpty { pickMac = nil } }; Field("Port", $port, mono: true).frame(width: 80) }
        HStack(alignment: .center, spacing: 12) { TextField("", text: $code, prompt: Text("000 000").foregroundStyle(C.faint)).textFieldStyle(.plain).font(.mono(26, .bold)).foregroundStyle(C.cyan).frame(width: 150).padding(8).background(C.tile).overlay(Rectangle().strokeBorder(C.corner)).accessibilityLabel("Six-digit code").onSubmit { if canJoin { finish() } }; Small("On the Primary: Systems, Link a Mac, Show a code. On a headless Primary: nuzeva pair.", C.sub) }
        if !relink, let v = Adopter.suggest().vault { Check("Use the vault already on this Mac (\((v.path as NSString).abbreviatingWithTildeInPath)). Matching notes are not copied again, and differences are kept twice.", $useVault) }
    } }
    var canJoin: Bool { code.filter(\.isNumber).count == 6 && (pickMac != nil || !address.trimmed.isEmpty) && UInt16(port) != nil }
    var ready: Bool { !FileManager.default.fileExists(atPath: data.path) && (way == "join" ? canJoin : way == "adopt" ? report.map { $0.problems.isEmpty && $0.lines.contains { $0.state == "READY" } } ?? false : true) || (way == "join" && e.ready && canJoin) }

    var models: some View { VStack(alignment: .leading, spacing: 10) { Text("You are ready.").font(.ui(16, .semibold)).foregroundStyle(C.text); Small(way == "join" ? "Your notes are arriving. This Mac keeps working when the Primary is away." : "This Mac is the Primary. Link others in Systems.", C.sub)
        Text("Models on this Mac").font(.ui(14, .semibold)).foregroundStyle(C.text).padding(.top, 6); VStack(spacing: 0) { if e.models.isEmpty { Small("None found. Everything works without one; answers list matching sources. You can download a model in Settings later.", C.sub).padding(12).frame(maxWidth: .infinity, alignment: .leading) }; ForEach(e.models) { m in Line(title: m.name, sub: m.forSearch ? "Search by meaning" : "Answers", trail: Bytes.text(m.bytes), dot: C.purple, lines: 1) } }.background(C.panel).overlay(Rectangle().strokeBorder(C.border)); Small("Nothing is downloaded unless you press Download in Settings.", C.sub) } }

    func finish() { error = ""; let w = way, d = data, name = e.macName, paths = e.paths, s = src, r = report, vault = useVault ? Adopter.suggest().vault : nil
        busy = w == "adopt" ? "Taking a snapshot and adopting" : w == "join" ? "Linking" : "Creating"
        Task { do {
            if w == "join" {
                if !e.ready { let st = try await Task.detached { try DataStore.create(paths: paths, dataFolder: d, adoptVault: vault, device: name, starter: false) }.value; finder.stop(); try await e.use(st, port: AppHost.port) ; if pickMac != nil { for _ in 0..<40 where !e.nearby.contains(where: { $0.id == pickMac }) { try? await Task.sleep(nanoseconds: 150_000_000); e.pullLink() } } }
                try await e.join(e.nearby.first { $0.id == pickMac }, address: address.trimmed, port: UInt16(port) ?? Nuzeva.port, code: code)
            } else if w == "adopt" { let st = try await Task.detached { try Adopter.adopt(s, paths: paths, dataFolder: d, device: name, expecting: r).0 }.value; try await e.use(st, port: AppHost.port) }
            else { let st = try await Task.detached { try DataStore.create(paths: paths, dataFolder: d, device: name) }.value; try await e.use(st, port: AppHost.port) }
            AppHost.shared.notePort(); busy = ""; if relink { done() } else { step = 3 }
        } catch { busy = ""; code = ""; self.error = error.localizedDescription } } }
}
/// Lists nearby Primaries before this Mac has any data.
@MainActor final class Finder: ObservableObject { @Published var found: [NearbyMac] = []; private var b: Any?
    func start(_ p: AppPaths) { guard b == nil else { return }; b = NodeLink.watch { [weak self] l in Task { @MainActor in self?.found = l } } }
    func stop() { (b as? Stopper)?.stop(); b = nil } }
struct AppIcon: View { var size: CGFloat; static let image = Assets.url("icon-1024.png").flatMap { NSImage(contentsOf: $0) } ?? NSApp?.applicationIconImage
    var body: some View { if let i = Self.image { Image(nsImage: i).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true) } } }
