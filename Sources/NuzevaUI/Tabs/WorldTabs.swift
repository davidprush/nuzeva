import SwiftUI
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaFeeds
import NuzevaHazards
import NuzevaWorld

func NuzevaFeedsBreaking(_ s: Story) -> Bool { Ranker.isBreaking(s) }

/// Drag, scroll and pinch for both world views.
struct MoveCatcher: NSViewRepresentable {
    var drag: (CGFloat, CGFloat) -> Void, zoom: (Double) -> Void, tap: (CGPoint) -> Void
    final class V: NSView {
        var c: MoveCatcher?, moved = false; override var isFlipped: Bool { true }; override var acceptsFirstResponder: Bool { true }; override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) { moved = false; window?.makeFirstResponder(self) }
        override func mouseDragged(with e: NSEvent) { if abs(e.deltaX) + abs(e.deltaY) > 0 { moved = true; c?.drag(e.deltaX, e.deltaY) } }
        override func mouseUp(with e: NSEvent) { if !moved { c?.tap(convert(e.locationInWindow, from: nil)) } }
        override func scrollWheel(with e: NSEvent) { let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.004 : e.scrollingDeltaY * 0.05; if d != 0 { c?.zoom(exp(d)) } }
        override func magnify(with e: NSEvent) { c?.zoom(1 + e.magnification) }
        override func keyDown(with e: NSEvent) { switch e.keyCode { case 123: c?.drag(24, 0); case 124: c?.drag(-24, 0); case 125: c?.drag(0, -24); case 126: c?.drag(0, 24); default: if e.characters == "+" || e.characters == "=" { c?.zoom(1.2) } else if e.characters == "-" { c?.zoom(1 / 1.2) } else { super.keyDown(with: e) } } }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.c = self }
}
/// Draws hazards, tracks, stories and pins. The globe and the map share it.
struct Overlay { let hazards: [Hazard], stories: [String: Int], pins: [MapPin], labels: Bool, selected: String?, size: CGSize, project: (LatLon) -> CGPoint?, wide: Bool
    func line(_ g: inout GraphicsContext, _ pts: [LatLon], _ c: Color, dash: Bool = false, width: CGFloat = 1.5, fill: Color? = nil) { var p = Path(), last: CGPoint?; for x in pts { guard let q = project(x) else { last = nil; continue }; if let l = last, abs(l.x - q.x) < size.width * 0.5 { p.addLine(to: q) } else { p.move(to: q) }; last = q }; if let fill { g.fill(p, with: .color(fill)) }; g.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: width, dash: dash ? [4, 4] : [])) }
    static func r(_ h: Hazard) -> CGFloat { h.kind == .quake ? 2.2 + CGFloat(pow(max(0, (h.magnitude ?? 3) - 2.4), 1.35)) * 1.35 : 6 }
    func draw(_ g: inout GraphicsContext) {
        for (code, n) in stories { guard let c = Gazetteer.shared.byCode[code], let q = project(LatLon(c.lat, c.lon)) else { continue }; let r = min(11, 3 + sqrt(CGFloat(n)) * 1.5); g.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(C.blue.opacity(0.28))); g.stroke(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(C.blue), lineWidth: 1); if labels, n > 1 { g.draw(Text("\(n)").font(.mono(9, .semibold)).foregroundStyle(C.text), at: q) } }
        for h in hazards.reversed() {
            let c = sevColor(h.severity.rawValue)
            for ring in h.cone { line(&g, ring.map { LatLon($0[1], $0[0]) }, c.opacity(0.5), width: 1, fill: c.opacity(0.12)) }
            let past = h.track.filter { !$0.forecast }.map { LatLon($0.lat, $0.lon) }, next = h.track.filter(\.forecast).map { LatLon($0.lat, $0.lon) }
            if past.count > 1 { line(&g, past, c) }; if !next.isEmpty { line(&g, (past.last.map { [$0] } ?? []) + next, c, dash: true) }
            guard let q = project(LatLon(h.lat, h.lon)) else { continue }; let r = Self.r(h)
            switch h.kind {
            case .quake: let b = CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r); g.fill(Path(ellipseIn: b), with: .color(c.opacity(0.35))); g.stroke(Path(ellipseIn: b), with: .color(c), lineWidth: 1)
            case .volcano: var p = Path(); p.move(to: CGPoint(x: q.x, y: q.y - 6)); p.addLine(to: CGPoint(x: q.x + 6, y: q.y + 5)); p.addLine(to: CGPoint(x: q.x - 6, y: q.y + 5)); p.closeSubpath(); g.fill(p, with: .color(c)); g.stroke(p, with: .color(.black.opacity(0.6)), lineWidth: 0.8)
            case .storm: g.stroke(Path(ellipseIn: CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10)), with: .color(c), lineWidth: 2.4); g.fill(Path(ellipseIn: CGRect(x: q.x - 2, y: q.y - 2, width: 4, height: 4)), with: .color(c))
            }
            if h.id == selected { g.stroke(Path(ellipseIn: CGRect(x: q.x - r - 6, y: q.y - r - 6, width: 2 * r + 12, height: 2 * r + 12)), with: .color(.white), lineWidth: 1.5) }
            if h.id == selected || (labels && (h.kind == .storm || (h.magnitude ?? 0) >= 6)) { let t = g.resolve(Text("\(h.measure) \(h.title)".clipped(34)).font(.mono(10, .medium)).foregroundStyle(C.text)), z = t.measure(in: size), at = CGRect(x: min(q.x + r + 8, size.width - z.width - 8), y: q.y - z.height / 2, width: z.width + 8, height: z.height + 4); g.fill(Path(at), with: .color(C.panel.opacity(0.88))); g.draw(t, at: CGPoint(x: at.midX, y: at.midY)) }
        }
        for p in pins { guard let q = project(LatLon(p.lat, p.lon)) else { continue }; g.fill(Path(roundedRect: CGRect(x: q.x - 4, y: q.y - 4, width: 8, height: 8), cornerRadius: 1), with: .color(C.purple)); if labels { g.draw(Text(p.title.clipped(22)).font(.mono(9.5)).foregroundStyle(C.purple), at: CGPoint(x: q.x, y: q.y - 11)) } }
    }
    func hit(_ q: CGPoint) -> String? { hazards.compactMap { h in project(LatLon(h.lat, h.lon)).map { (h.id, hypot($0.x - q.x, $0.y - q.y), Self.r(h)) } }.filter { $0.1 < $0.2 + 7 }.min { $0.1 < $1.1 }?.0 }
}

struct GlobePane: View {
    @Binding var camera: GlobeCamera
    let look: GlobeLook
    let hazards: [Hazard]
    let stories: [String: Int]
    let pins: [MapPin]
    let labels: Bool
    var selected: String? = nil
    var country: CountryShape? = nil
    let pick: (String?) -> Void; var place: (LatLon) -> Void = { _ in }
    var body: some View { GeometryReader { g in
        ZStack {
            GlobeMetal(camera: camera, look: look)
            Canvas { c, s in let o = Overlay(hazards: hazards, stories: stories, pins: pins, labels: labels, selected: selected, size: s, project: { camera.project($0, in: s) }, wide: false); if let country { for p in country.polygons { for r in p { o.line(&c, r, C.cyan, width: 1.6) } } }; o.draw(&c) }.allowsHitTesting(false)
            MoveCatcher { x, y in camera.drag(dx: Double(x), dy: Double(y), in: g.size) } zoom: { camera.magnify($0) } tap: { q in let o = Overlay(hazards: hazards, stories: stories, pins: pins, labels: labels, selected: selected, size: g.size, project: { camera.project($0, in: g.size) }, wide: false); if let h = o.hit(q) { pick(h) } else { pick(nil); if let p = camera.place(at: q, in: g.size) { place(p) } } }
        }.accessibilityElement().accessibilityLabel("Globe centered on \(Int(camera.lat)), \(Int(camera.lon)). Drag to turn, scroll to zoom.")
    }.clipped() }
}

struct WorldFilter: Equatable { var quakes = true, volcanoes = true, storms = true, news = true, pins = true, minMag = 4.0, hours = 48.0
    func hazards(_ l: [Hazard], at: Date = Date()) -> [Hazard] { l.filter { h in (h.kind == .quake ? quakes && (h.magnitude ?? 0) >= minMag && at.timeIntervalSince(h.at) <= hours * 3600 && h.at <= at : h.kind == .volcano ? volcanoes : storms) } }
    func stories(_ l: [Story]) -> [String: Int] { news ? Dictionary(l.compactMap { s in s.country.map { ($0, 1) } }, uniquingKeysWith: +) : [:] } }

struct EventRows: View { let list: [Hazard]; @Binding var pick: String?; let go: (Hazard) -> Void
    var body: some View { if list.isEmpty { Empty("Nothing matches", "Widen the filters.") } else { Scroll { ForEach(list.prefix(300)) { h in Line(title: h.title, sub: "\(HazardSource.all.first { $0.id == h.source }?.name ?? h.source) \u{00B7} \(Clock.ago(h.at))", trail: h.measure, dot: sevColor(h.severity.rawValue), selected: pick == h.id, lines: 1) { pick = h.id; go(h) } } } } } }
struct HazardCard: View { @EnvironmentObject var e: Engine; let h: Hazard
    var body: some View { VStack(alignment: .leading, spacing: 8) {
        Text(h.title).font(.ui(14, .semibold)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true)
        Flow { Pill(h.measure, sevColor(h.severity.rawValue)); Pill(h.kind.label); if !h.level.isEmpty, h.kind != .volcano { Pill(h.level) } }
        Group { row("When", "\(Clock.format(h.at, "MMM d, HH:mm")) (\(Clock.ago(h.at)))"); if let d = h.depthKm { row("Depth", "\(Int(d)) km") }; if let w = h.windKt { row("Wind", "\(Int(w)) kt (\(Int(w * 1.852)) km/h)") }; if let p = h.pressure { row("Pressure", "\(Int(p)) mb") }; row("Place", String(format: "%.2f, %.2f", h.lat, h.lon)); row("Source", ([h.source] + h.alsoFrom).compactMap { s in HazardSource.all.first { $0.id == s }?.name }.joined(separator: ", ")) }
        Small("Preliminary data. Not a safety warning; follow your local authorities.")
        HStack { Btn("Official page") { openURL(h.url) }; Btn("Save to Brain", .purple) { e.attempt("Saved to your inbox.") { try e.newNote("\(h.measure) \(h.title)", body: "# \(h.title)\n\n- \(h.kind.label), \(h.measure)\n- \(Clock.iso(h.at))\n- [Official page](\(h.url))\n\nlocation: \(h.lat), \(h.lon)\n", tags: ["hazard"], source: "hazards", url: h.url) } } }
    } }
    func row(_ a: String, _ b: String) -> some View { HStack(alignment: .firstTextBaseline) { Label2(a).frame(width: 64, alignment: .leading); Text(b).font(.ui(12)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true) } } }

struct GlobeTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var cam = GlobeCamera(lat: 18, lon: -60, zoom: 1)
    @State private var look = GlobeLook()
    @State private var f = WorldFilter()
    @State private var spin = false
    @State private var shape: CountryShape?
    let clock = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    var body: some View { let list = f.hazards(e.world.hazards), sel = list.first { $0.id == nav.hazard } ?? e.world.hazards.first { $0.id == nav.hazard }
        Columns([
            Col("Layers", min: 205, weight: 0.3) { Stack([
                Stack.part(250) { Panel("Layers") { VStack(alignment: .leading, spacing: 1) { Check("Earthquakes", $f.quakes); Check("Volcanoes", $f.volcanoes); Check("Storms and tracks", $f.storms); Check("News by country", $f.news); Check("My pins", $f.pins); Rule().padding(.vertical, 4); Check("Country borders", $look.borders); Check("Day and night", $look.night); Check("Atmosphere", $look.atmosphere) } } },
                Stack.part(215) { Panel("Filters") { VStack(alignment: .leading, spacing: 8) { Label2("Smallest quake: M \(String(format: "%.1f", f.minMag))"); Slider(value: $f.minMag, in: 2.5...7, step: 0.5).controlSize(.small).accessibilityLabel("Smallest earthquake"); Label2("Quakes from the last"); Seg(items: [(24, "24 h"), (48, "48 h"), (168, "7 d")], pick: $f.hours); Rule(); Check("Turn slowly", $spin); HStack { Btn("+") { cam.magnify(1.3) }; Btn("\u{2212}") { cam.magnify(1 / 1.3) }; Btn("Reset") { cam = GlobeCamera(lat: 18, lon: -60, zoom: 1) } } } } }]) },
            Col("Globe", min: 400, weight: 2.2, main: true) { Panel("Globe", shape?.name ?? "3D \u{00B7} \(list.count) events", pad: false, trailing: { if let at = e.world.hazardsAt { Label2("Updated \(Clock.ago(at))") }; Btn(e.refreshing.contains("hazards") ? "Updating" : "Refresh") { Task { await e.refreshHazards() } } }) { GlobePane(camera: $cam, look: look, hazards: list, stories: f.stories(e.world.stories), pins: f.pins ? e.pins : [], labels: true, selected: nav.hazard, country: shape, pick: { nav.hazard = $0 ?? nav.hazard }, place: { p in shape = WorldShapes.shared.country(at: p); if let s = shape { nav.country = Gazetteer.shared.byNumber[s.id]?.code } }) } },
            Col("Events", min: 280, weight: 0.7) { Stack([
                Stack.part(250, 0.6) { Panel("Selected") { if let sel { Scroll { HazardCard(h: sel) } } else { Empty("Pick an event", "Click a marker or a row.") } } },
                Stack.part(190, 1.4) { Panel("Event list", "\(list.count)", pad: false) { EventRows(list: list.sorted { ($0.severity, $0.at) > ($1.severity, $1.at) }, pick: $nav.hazard) { h in withAnimation { cam.lat = h.lat; cam.lon = h.lon; cam.zoom = max(1.4, cam.zoom) } } } },
                Stack.part(120, 0.5) { Panel("Notes near here", sel == nil ? "" : "500 km", pad: false) { let near = sel.map { h in e.visibleNotes.filter { n in n.place.map { HazardParser.km(($0.lat, $0.lon), (h.lat, h.lon)) < 500 } ?? false } } ?? []; if near.isEmpty { Empty("No notes with a place near here") } else { Scroll { ForEach(near) { n in Line(title: n.title, sub: n.folder, lines: 1) { nav.open(note: n.path, e) } } } } } }]) }
        ]).onReceive(clock) { _ in if spin, nav.tab == .globe { cam.lon = LatLon.wrap(cam.lon + 0.12) } }.onAppear { if let s = sel { cam.lat = s.lat; cam.lon = s.lon } else if let h = list.first(where: { $0.severity == .severe }) ?? list.first { nav.hazard = h.id; cam.lat = h.lat; cam.lon = h.lon } }
    }
}

struct MapTab: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var cam = MapCamera()
    @State private var f = WorldFilter(quakes: true, minMag: 4.5, hours: 168)
    @State private var back = 0.0
    @State private var adding = false
    @State private var pinName = ""
    @State private var spot: LatLon?
    var when: Date { Date().addingTimeInterval(-back * 3600) }
    var body: some View { let list = f.hazards(e.world.hazards, at: when), counts = f.stories(e.world.stories), most = max(1, counts.values.max() ?? 1), info = nav.country.flatMap { Gazetteer.shared.byCode[$0] }
        Columns([
            Col("Map", min: 430, weight: 2.4, main: true) { VStack(spacing: 8) {
                Panel("Map", cam.projection.label, pad: false, trailing: { Seg(items: Projection.allCases.map { ($0, $0.label) }, pick: $cam.projection); Btn("+") { cam.magnify(1.4) }; Btn("\u{2212}") { cam.magnify(1 / 1.4) }; Btn("World") { let p = cam.projection; cam = MapCamera(projection: p) } }) { GeometryReader { g in ZStack {
                    Canvas { c, s in
                        c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(C.page)); var edge = Path()
                        let border = (stride(from: -90.0, through: 90, by: 3).map { LatLon($0, 180) } + stride(from: 90.0, through: -90, by: -3).map { LatLon($0, -180) }).map { cam.project($0, in: s) }; edge.addLines(border); edge.closeSubpath(); c.fill(edge, with: .color(C.tile)); let back = c; c.clip(to: edge)
                        for lo in stride(from: -150.0, through: 150, by: 30) { var p = Path(); p.addLines(stride(from: -84.0, through: 84, by: 6).map { cam.project(LatLon($0, lo), in: s) }); c.stroke(p, with: .color(C.grid), lineWidth: 0.6) }
                        for la in stride(from: -60.0, through: 60, by: 30) { var p = Path(); p.addLines([cam.project(LatLon(la, -180), in: s), cam.project(LatLon(la, 180), in: s)]); c.stroke(p, with: .color(C.grid), lineWidth: 0.6) }
                        for k in WorldShapes.shared.countries { let code = Gazetteer.shared.byNumber[k.id]?.code; var p = Path(); for poly in k.polygons { for r in poly { p.addLines(r.map { cam.project($0, in: s) }); p.closeSubpath() } }; let n = counts[code ?? ""] ?? 0, on = code != nil && code == nav.country; c.fill(p, with: .color(on ? C.button.opacity(0.75) : n > 0 ? C.blue.opacity(0.18 + 0.5 * sqrt(Double(n) / Double(most))) : C.border), style: FillStyle(eoFill: true)); c.stroke(p, with: .color(on ? C.cyan : C.page), lineWidth: on ? 1.4 : 0.6) }
                        c = back; var dusk = Path(); for t in Sun.edge(when) { let q = cam.project(t, in: s); dusk.addEllipse(in: CGRect(x: q.x - 0.8, y: q.y - 0.8, width: 1.6, height: 1.6)) }; c.fill(dusk, with: .color(C.amber.opacity(0.7)))
                        Overlay(hazards: list, stories: [:], pins: f.pins ? e.pins : [], labels: true, selected: nav.hazard, size: s, project: { cam.project($0, in: s) }, wide: true).draw(&c)
                        if let spot { let q = cam.project(spot, in: s); c.stroke(Path(ellipseIn: CGRect(x: q.x - 7, y: q.y - 7, width: 14, height: 14)), with: .color(C.purple), lineWidth: 2) }
                    }
                    MoveCatcher { x, y in cam.drag(dx: Double(x), dy: Double(y), in: g.size) } zoom: { cam.magnify($0) } tap: { q in
                        guard let p = cam.place(at: q, in: g.size) else { return }; if adding { spot = p; return }
                        let o = Overlay(hazards: list, stories: [:], pins: [], labels: false, selected: nil, size: g.size, project: { cam.project($0, in: g.size) }, wide: true); if let h = o.hit(q) { nav.hazard = h }; nav.country = WorldShapes.shared.country(at: p).flatMap { Gazetteer.shared.byNumber[$0.id]?.code } }
                }.accessibilityElement().accessibilityLabel("World map, \(list.count) events. Drag to move, scroll to zoom.") } }
                Panel("Timeline", back == 0 ? "now" : Clock.format(when, "EEE MMM d, HH:mm")) { HStack(spacing: 10) { Text("7 days ago").font(.mono(10)).foregroundStyle(C.faint); Slider(value: Binding(get: { 168 - back }, set: { back = 168 - $0 }), in: 0...168, step: 1).controlSize(.small).accessibilityLabel("Time shown on the map"); Btn("Now") { back = 0 } } }.frame(height: 72 * Theme.scale)
            } },
            Col("Country", min: 290, weight: 0.8) { Stack([
                Stack.part(330, 1.6) { Panel("Country", info?.name ?? "") { if let info { let st = e.ranked.filter { $0.story.country == info.code }, hz = list.filter { h in WorldShapes.shared.country(at: LatLon(h.lat, h.lon))?.id == info.id }, nt = e.visibleNotes.filter { n in "\(n.title) \(n.excerpt)".localizedCaseInsensitiveContains(info.name) }
                    VStack(alignment: .leading, spacing: 8) { HStack(spacing: 6) { Tile(label: "Stories", value: "\(st.count)", color: C.blue); Tile(label: "Hazards", value: "\(hz.count)", color: hz.isEmpty ? C.text : C.amber); Tile(label: "Notes", value: "\(nt.count)", color: C.purple) }
                        Scroll { if st.isEmpty, hz.isEmpty, nt.isEmpty { Empty("Nothing about \(info.name) right now") }; ForEach(hz.prefix(6)) { h in Line(title: h.title, trail: h.measure, dot: sevColor(h.severity.rawValue), lines: 1) { nav.hazard = h.id; nav.tab = .globe } }; ForEach(st.prefix(20)) { r in Line(title: r.story.title, sub: "\(r.story.source) \u{00B7} \(Clock.ago(r.story.published))", dot: C.blue) { nav.story = r.id; nav.tab = .news } }; ForEach(nt.prefix(8)) { n in Line(title: n.title, sub: n.folder, dot: C.purple, lines: 1) { nav.open(note: n.path, e) } } }
                        HStack { Btn("Encyclopedia") { nav.article = info.name; nav.tab = .library }; Btn("Ask about it", .purple) { nav.askSeed = "What do I have about \(info.name)?"; nav.tab = .assistant } } } } else { Empty("Pick a country", "Click the map.") } } },
                Stack.part(250, 0.3) { Panel("Layers") { VStack(alignment: .leading, spacing: 2) { Check("News shading", $f.news); Check("Earthquakes M 4.5+", $f.quakes); Check("Volcanoes", $f.volcanoes); Check("Storms", $f.storms); Check("My pins (\(e.pins.count))", $f.pins); Rule().padding(.vertical, 4)
                    if adding { Field(spot == nil ? "Click the map, then name it" : "Name this pin", $pinName) { addPin() }; HStack { Btn("Save pin", .main) { addPin() }.disabled(spot == nil || pinName.trimmed.isEmpty); Btn("Cancel") { adding = false; spot = nil } } }
                    else { Btn("Add a pin") { adding = true; pinName = "" }; ForEach(e.pins.prefix(3)) { p in HStack { Text(p.title).font(.ui(12)).foregroundStyle(C.purple).lineLimit(1); Spacer(); Btn("Remove") { e.delete(p) } } } } } } }]) }
        ]).onAppear { cam.projection = Projection(rawValue: e.local.projection) ?? .naturalEarth; if nav.country == nil { nav.country = counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key } }.onChange(of: cam.projection) { e.local.projection = cam.projection.rawValue }
    }
    func addPin() { guard let s = spot, !pinName.trimmed.isEmpty else { return }; e.put(MapPin(title: pinName.trimmed, lat: s.lat, lon: s.lon)); adding = false; spot = nil }
}
