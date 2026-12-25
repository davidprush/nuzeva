import SwiftUI
import NuzevaCore
import NuzevaMarkets

struct Corners: Shape { func path(in r: CGRect) -> Path { var p = Path(); let l: CGFloat = 12
    for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] { p.move(to: CGPoint(x: x + l * dx, y: y)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y + l * dy)) }; return p } }

struct Panel<T: View, V: View>: View {
    let title: String, sub: String, trailing: T, content: V, pad: Bool
    init(_ title: String, _ sub: String = "", pad: Bool = true, @ViewBuilder trailing: () -> T, @ViewBuilder _ content: () -> V) { self.title = title; self.sub = sub; self.pad = pad; self.trailing = trailing(); self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                if Theme.mac { Circle().fill(C.blue).frame(width: 6, height: 6) } else { Rectangle().fill(C.cyan).frame(width: 5, height: 5) }
                Text(title.uppercased()).font(Theme.mac ? .ui(12.5, .semibold) : .mono(10.5, .semibold)).tracking(Theme.mac ? 0 : 0.8).foregroundStyle(C.text).lineLimit(1).fixedSize()
                if !sub.isEmpty { Text(sub.chrome).font(.mono(9.5)).foregroundStyle(C.faint).lineLimit(1) }
                Spacer(minLength: 4); trailing
            }.padding(.horizontal, 10).frame(minHeight: 31)
            Rectangle().fill(C.border).frame(height: Theme.mac ? 0.5 : 1).opacity(Theme.mac ? 0.8 : 1)
            content.padding(pad ? 10 : 0).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Theme.mac ? C.panel.opacity(0.55) : C.panel).overlay { if Theme.mac { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(C.border.opacity(0.7), lineWidth: 0.5) } else { Rectangle().strokeBorder(C.border, lineWidth: 1) } }.overlay { if !Theme.mac { Corners().stroke(C.corner, lineWidth: 2) } }.clipShape(RoundedRectangle(cornerRadius: Theme.mac ? 10 : 0, style: .continuous))
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}
extension Panel where T == EmptyView { init(_ title: String, _ sub: String = "", pad: Bool = true, @ViewBuilder _ content: () -> V) { self.init(title, sub, pad: pad, trailing: { EmptyView() }, content) } }

struct Pill: View { let text: String; var color = C.sub
    init(_ t: String, _ c: Color = C.sub) { text = t; color = c }
    var body: some View { Text(text.chrome).font(.mono(9.5, .medium)).foregroundStyle(color).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(color.opacity(0.1))).overlay(Capsule().strokeBorder(color.opacity(0.5), lineWidth: 1)).fixedSize() } }

enum Kind { case plain, main, purple, danger }
struct Btn: View {
    let title: String, kind: Kind, small: Bool, action: () -> Void
    @Environment(\.isEnabled) var on; @State private var hover = false
    init(_ t: String, _ k: Kind = .plain, small: Bool = true, _ a: @escaping () -> Void) { title = t; kind = k; self.small = small; action = a }
    var body: some View {
        Button(action: action) { Text(title).font(.ui(small ? 11 : 12.5, .medium)).lineLimit(1).padding(.horizontal, small ? 9 : 13).frame(minHeight: small ? 23 : 28).foregroundStyle(kind == .main ? .white : kind == .purple ? C.purple : kind == .danger ? C.red : C.text)
            .background(RoundedRectangle(cornerRadius: 4).fill(kind == .main ? C.button : kind == .purple ? C.purpleFill : C.tile)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(kind == .main ? C.button : kind == .purple ? C.purple.opacity(0.55) : kind == .danger ? C.red.opacity(0.5) : hover ? C.corner : C.border)).brightness(hover ? 0.05 : 0).contentShape(Rectangle()) }
            .buttonStyle(.plain).opacity(on ? 1 : 0.45).onHover { hover = $0 }.fixedSize()
    }
}
struct Seg<T: Hashable>: View { let items: [(T, String)]; @Binding var pick: T
    var body: some View { HStack(spacing: 0) { ForEach(items.indices, id: \.self) { i in let on = items[i].0 == pick
        Button { pick = items[i].0 } label: { Text(items[i].1.chrome).font(.mono(9.5, .medium)).lineLimit(1).padding(.horizontal, 8).frame(minHeight: 22).foregroundStyle(on ? C.blue : C.sub).background(on ? C.selected : .clear).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []) } }
        .overlay(Rectangle().strokeBorder(C.border)).fixedSize() } }

struct Tile: View { let label: String, value: String; var color = C.text
    var body: some View { VStack(alignment: .leading, spacing: 3) { Text(label.chrome).font(.mono(9)).foregroundStyle(C.faint).lineLimit(1); Text(value).font(.mono(16, .semibold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6) }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(C.tile).overlay(Rectangle().strokeBorder(C.border)) } }
struct Dot: View { var color: Color; var body: some View { Circle().fill(color).frame(width: 6, height: 6) } }

/// A clickable list row with a lead dot, two lines and a trailing value.
struct Line: View {
    let title: String; var sub = "", trail = "", dot: Color? = nil, trailColor = C.faint, selected = false, lines = 2; var action: (() -> Void)? = nil
    @State private var hover = false
    var body: some View {
        let row = HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let dot { Dot(color: dot).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 } }
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.ui(12.5, selected ? .semibold : .regular)).foregroundStyle(C.text).lineLimit(lines).multilineTextAlignment(.leading); if !sub.isEmpty { Text(sub).font(.mono(10)).foregroundStyle(C.faint).lineLimit(lines) } }
            Spacer(minLength: 6); if !trail.isEmpty { Text(trail).font(.mono(10.5)).foregroundStyle(trailColor).lineLimit(1).fixedSize() }
        }.padding(.horizontal, 7).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).background(selected ? C.selected : hover && action != nil ? C.selected.opacity(0.5) : .clear).overlay(alignment: .leading) { if selected { Rectangle().fill(C.blue).frame(width: 2) } }.contentShape(Rectangle())
        if let action { Button(action: action) { row }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityAddTraits(selected ? .isSelected : []) } else { row }
    }
}
struct Rule: View { var body: some View { Rectangle().fill(C.border.opacity(0.6)).frame(height: 1) } }
struct Label2: View { let t: String; init(_ t: String) { self.t = t }; var body: some View { Text(t.chrome).font(.mono(9.5, .medium)).tracking(Theme.mac ? 0 : 0.5).foregroundStyle(C.faint).lineLimit(1) } }
struct Empty: View { let title: String; var text = ""; init(_ t: String, _ x: String = "") { title = t; text = x }
    var body: some View { VStack(spacing: 5) { Text(title).font(.ui(12.5, .medium)).foregroundStyle(C.sub); if !text.isEmpty { Text(text).font(.ui(11.5)).foregroundStyle(C.faint).multilineTextAlignment(.center) } }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity) } }
struct Small: View { let t: String; var c = C.faint; init(_ t: String, _ c: Color = C.faint) { self.t = t; self.c = c }; var body: some View { Text(t).font(.ui(11)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true) } }
struct Scroll<V: View>: View { let v: V; init(@ViewBuilder _ f: () -> V) { v = f() }; var body: some View { BarScroll { LazyVStack(alignment: .leading, spacing: 0) { v }.frame(maxWidth: .infinity, alignment: .leading) } } }

/// A scroll view whose bar is always visible when something is hidden. macOS hides its own bars until you scroll.
/// With footer, a button below the content also says that there is more, and goes there.
struct BarScroll<V: View>: View {
    struct Size3: Equatable { var y: CGFloat = 0, view: CGFloat = 0, all: CGFloat = 0; var over: Bool { all > view + 2 }; var atEnd: Bool { y + view >= all - 4 } }
    let footer: Bool, v: V; init(footer: Bool = false, @ViewBuilder _ f: () -> V) { self.footer = footer; v = f() }
    @State private var pos = ScrollPosition(edge: .top); @State private var m = Size3(); @State private var from: CGFloat?
    static var startAtEnd: Bool { ProcessInfo.processInfo.environment["NUZEVA_SCROLL"] == "end" }
    var body: some View { VStack(spacing: 5) {
        ScrollView { v.padding(.trailing, footer ? 9 : m.over ? 8 : 0) }.scrollIndicators(.hidden).scrollPosition($pos)
            .onScrollGeometryChange(for: Size3.self, of: { Size3(y: $0.contentOffset.y, view: $0.containerSize.height, all: $0.contentSize.height) }) { _, n in m = n }
            .overlay(alignment: .topTrailing) { if m.over { bar } }
        if footer { Button { step() } label: {
            HStack(spacing: 6) { Image(systemName: m.atEnd ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)); Text(m.atEnd ? "BACK TO TOP" : "MORE BELOW").font(.mono(9.5, .medium)) }
                .foregroundStyle(C.blue).frame(maxWidth: .infinity).frame(height: 20).background(C.tile).overlay(Rectangle().strokeBorder(C.border)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(m.atEnd ? "Back to the top of this column" : "Show more of this column") }
    }.task { if footer, Self.startAtEnd { for _ in 0..<12 { try? await Task.sleep(nanoseconds: 700_000_000); if m.over, m.atEnd { break }; if m.over { step() } } } } }
    /// What the button does. Captures use it too, so a scrolled picture shows what the button reaches.
    func step() { withAnimation(.easeOut(duration: 0.2)) { if m.atEnd { pos.scrollTo(edge: .top) } else { pos.scrollTo(y: min(m.y + m.view * 0.85, m.all - m.view)) } } }
    var bar: some View {
        let h = max(26, m.view * m.view / max(1, m.all)), room = max(1, m.view - h), y = min(room, max(0, room * m.y / max(1, m.all - m.view)))
        return ZStack(alignment: .topTrailing) { Rectangle().fill(C.border.opacity(0.45)).frame(width: 4, height: m.view)
            Rectangle().fill(C.sub).frame(width: 4, height: h).offset(y: y) }
            .frame(width: 8, alignment: .trailing).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { g in let s = from ?? m.y; from = s; pos.scrollTo(y: min(m.all - m.view, max(0, s + g.translation.height / room * (m.all - m.view)))) }.onEnded { _ in from = nil }).accessibilityHidden(true)
    }
}

struct Field: View {
    let hint: String; @Binding var text: String; var mono = false, secure = false; var submit: () -> Void = {}
    init(_ h: String, _ t: Binding<String>, mono: Bool = false, secure: Bool = false, submit: @escaping () -> Void = {}) { hint = h; _text = t; self.mono = mono; self.secure = secure; self.submit = submit }
    var body: some View { Group { if secure { SecureField("", text: $text, prompt: Text(hint).foregroundStyle(C.faint)) } else { TextField("", text: $text, prompt: Text(hint).foregroundStyle(C.faint)) } }
        .textFieldStyle(.plain).font(mono ? .mono(12) : .ui(12.5)).foregroundStyle(C.text).onSubmit(submit).padding(.horizontal, 8).frame(minHeight: 26).background(C.tile).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(C.border)).accessibilityLabel(hint) }
}
struct Check: View { let label: String; @Binding var on: Bool; init(_ l: String, _ b: Binding<Bool>) { label = l; _on = b }
    var body: some View { Button { on.toggle() } label: { HStack(alignment: .firstTextBaseline, spacing: 7) { Image(systemName: on ? "checkmark.square.fill" : "square").font(.ui(12)).foregroundStyle(on ? C.blue : C.faint); Text(label).font(.ui(12)).foregroundStyle(C.text).multilineTextAlignment(.leading); Spacer(minLength: 0) }.contentShape(Rectangle()) }.buttonStyle(.plain).padding(.vertical, 3).accessibilityValue(on ? "on" : "off") } }

struct Spark: View { let points: [PricePoint]; var up: Bool
    var body: some View { Canvas { g, s in let v = points.suffix(40).map(\.close); guard v.count > 1, let lo = v.min(), let hi = v.max() else { return }; var p = Path(); for (i, x) in v.enumerated() { let q = CGPoint(x: s.width * CGFloat(i) / CGFloat(v.count - 1), y: s.height - 2 - (s.height - 4) * CGFloat((x - lo) / max(hi - lo, 1e-9))); i == 0 ? p.move(to: q) : p.addLine(to: q) }; g.stroke(p, with: .color(up ? C.green : C.red), lineWidth: 1.3) } } }

struct Flow: Layout { var gap: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? 300, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { let r = place(b.width, subviews); for (i, p) in r.at.enumerated() { subviews[i].place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: ProposedViewSize(width: min(b.width, subviews[i].sizeThatFits(.unspecified).width), height: nil)) } }
    func place(_ w: CGFloat, _ s: Subviews) -> (size: CGSize, at: [CGPoint]) { var x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0, at: [CGPoint] = []; for v in s { let z = v.sizeThatFits(.unspecified); if x > 0, x + z.width > w { x = 0; y += h + gap; h = 0 }; at.append(CGPoint(x: x, y: y)); x += z.width + gap; h = max(h, z.height) }; return (CGSize(width: w, height: y + h), at) } }

/// Columns that fit side by side stay. The rest move behind a switcher, so nothing is cut off in a small window.
struct Col { let name: String, min: CGFloat, weight: CGFloat, main: Bool, view: AnyView
    init<V: View>(_ n: String, min: CGFloat, weight: CGFloat = 1, main: Bool = false, @ViewBuilder _ v: () -> V) { name = n; self.min = min; self.weight = weight; self.main = main; view = AnyView(v()) } }
struct Columns: View {
    let cols: [Col]; @State private var pick: String? = ProcessInfo.processInfo.environment["NUZEVA_COLUMN"]; init(_ c: [Col]) { cols = c }
    static func fit(_ cols: [(min: CGFloat, main: Bool)], width: CGFloat, picked: Int?, gap: CGFloat = 8) -> [Int] {
        var order: [Int] = []; if let picked { order.append(picked) }; order += cols.indices.filter { cols[$0].main && $0 != picked }; order += cols.indices.filter { !order.contains($0) }
        var used: CGFloat = 0, show: [Int] = []; for i in order { let need = cols[i].min + (show.isEmpty ? 0 : gap); if show.isEmpty || used + need <= width { show.append(i); used += need } }
        return show.sorted()
    }
    var body: some View { GeometryReader { g in
        let k = Theme.scale, sizes = cols.map { (min: $0.min * k, main: $0.main) }, picked = cols.firstIndex { $0.name == pick }, all = Self.fit(sizes, width: g.size.width, picked: nil).count == cols.count, show = all ? Array(cols.indices) : Self.fit(sizes, width: g.size.width, picked: picked)
        let extra = max(0, g.size.width - show.reduce(0) { $0 + sizes[$1].min } - 8 * CGFloat(show.count - 1)), w = show.reduce(0) { $0 + cols[$1].weight }
        VStack(spacing: 8) {
            if !all { HStack(spacing: 6) { ForEach(cols.indices, id: \.self) { i in let on = show.contains(i); Button { pick = cols[i].name } label: { Text(cols[i].name.chrome).font(.mono(9.5, .medium)).foregroundStyle(on ? C.blue : C.sub).padding(.horizontal, 9).frame(height: 22).background(on ? C.selected : C.tile).overlay(Rectangle().strokeBorder(on ? C.corner.opacity(0.7) : C.border)).contentShape(Rectangle()) }.buttonStyle(.plain) }; Spacer(minLength: 0) } }
            HStack(spacing: 8) { ForEach(show, id: \.self) { i in cols[i].view.frame(width: max(40, sizes[i].min + extra * cols[i].weight / max(w, 0.01))) } }.frame(maxHeight: .infinity)
        }
    } }
}
/// Panels stacked in a column. Each takes a share of the height and never less than its minimum; if they cannot all fit, the column scrolls.
struct Stack: View {
    struct Part { let min: CGFloat, weight: CGFloat, view: AnyView }
    static func part<V: View>(_ min: CGFloat, _ weight: CGFloat = 1, @ViewBuilder _ v: () -> V) -> Part { Part(min: min, weight: weight, view: AnyView(v())) }
    let parts: [Part]; init(_ p: [Part]) { parts = p }
    var body: some View { GeometryReader { g in
        let k = Theme.scale, base = parts.reduce(0) { $0 + $1.min * k } + 8 * CGFloat(max(0, parts.count - 1)), extra = max(0, g.size.height - base), w = max(0.01, parts.reduce(0) { $0 + $1.weight })
        let list = VStack(spacing: 8) { ForEach(parts.indices, id: \.self) { i in parts[i].view.frame(height: parts[i].min * k + extra * parts[i].weight / w) } }
        if base <= g.size.height + 1 { list } else { BarScroll(footer: true) { list } }
    } }
}
func sevColor(_ i: Int) -> Color { i >= 3 ? C.red : i == 2 ? C.amber : C.green }
func openURL(_ s: String) { if let u = URL(string: s), ["http", "https"].contains(u.scheme ?? "") { NSWorkspace.shared.open(u) } }
@MainActor func pickFolder(_ prompt: String, files: Bool = false, folders: Bool = true) -> URL? { let p = NSOpenPanel(); p.canChooseDirectories = folders; p.canChooseFiles = files; p.canCreateDirectories = true; p.allowsMultipleSelection = false; p.prompt = prompt; p.message = prompt; p.showsHiddenFiles = false; return p.runModal() == .OK ? p.url : nil }
