import SwiftUI
import NuzevaCore
import NuzevaBrain
import NuzevaConnect

/// Settings: which rules look for connections, in what order, how strongly and where.
struct ConnectionRulesPanel: View {
    @EnvironmentObject var e: Engine
    @State private var open: String? = "rule-names"
    @State private var text = ""
    var body: some View { let l = e.connectionRules
        Panel("Second Brain connections", "\(l.filter(\.enabled).count) on", pad: false, trailing: { Btn("Reset to defaults") { e.resetRules() } }) { VStack(alignment: .leading, spacing: 0) {
            Small("Used when you press Analyze in Brain. Rules run from top to bottom. Notes marked secret are never read.", C.sub).padding(10); Rule()
            Scroll { ForEach(l) { r in row(r, first: r.id == l.first?.id, last: r.id == l.last?.id); if open == r.id { ConnectionRuleEditor(rule: r).padding(.leading, 34).padding(.trailing, 10).padding(.bottom, 10) }; Rule() } }
            Rule(); VStack(alignment: .leading, spacing: 6) { Label2("Add a rule in your own words"); HStack { Field("Connect claims about energy costs with market news", $text) { add() }; Btn("Add") { add() }.disabled(text.trimmed.count < 6) } }.padding(10)
        } } }
    func add() { let t = text; e.attempt("Rule added.") { try e.addRule(t) }; text = "" }
    func row(_ r: ConnectionRule, first: Bool, last: Bool) -> some View { HStack(spacing: 8) {
        Toggle("", isOn: Binding(get: { r.enabled }, set: { var x = r; x.enabled = $0; e.put(x) })).labelsHidden().toggleStyle(.switch).controlSize(.mini).accessibilityLabel(r.name)
        Button { open = open == r.id ? nil : r.id } label: { VStack(alignment: .leading, spacing: 1) { Text(r.name).font(.ui(12)).foregroundStyle(r.enabled ? C.text : C.faint).lineLimit(1); Small(r.type == .customLens ? r.text : r.type.help) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
        if !r.scope.isEverything { Pill("Limited", C.amber) }
        arrow("chevron.up", "Move \(r.name) up", first) { e.moveRule(r, up: true) }; arrow("chevron.down", "Move \(r.name) down", last) { e.moveRule(r, up: false) }
    }.padding(.horizontal, 10).padding(.vertical, 7) }
    func arrow(_ n: String, _ t: String, _ off: Bool, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: n).font(.ui(10)).foregroundStyle(C.sub).frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).disabled(off).opacity(off ? 0.3 : 1).accessibilityLabel(t) }
}

private struct ConnectionRuleEditor: View {
    @EnvironmentObject var e: Engine
    let rule: ConnectionRule
    @State private var weight = 1.0
    @State private var strength = 0.4
    @State private var folders = ""
    @State private var tags = ""
    @State private var text = ""
    var body: some View { VStack(alignment: .leading, spacing: 7) {
        if rule.type == .customLens { Field("What to look for", $text) { save() } }
        slider("Weight", $weight, 0...2, String(format: "%.1f", weight)); slider("Minimum strength", $strength, 0...1, "\(Int((strength * 100).rounded()))%")
        Label2("Look in"); Flow { ForEach(BrainKind.allCases, id: \.self) { k in let on = rule.scope.kinds.isEmpty || rule.scope.kinds.contains(k); Button { toggle(k) } label: { Pill(k.label, on ? C.blue : C.faint) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []) } }
        HStack { Field("Folders, with commas", $folders) { save() }; Field("Tags, with commas", $tags) { save() } }
        HStack { Seg(items: [(0, "Any time"), (30, "30 d"), (365, "1 y")], pick: Binding(get: { [0, 30, 365].contains(rule.scope.days) ? rule.scope.days : 0 }, set: { var x = rule; x.scope.days = $0; e.put(x) })); Spacer(minLength: 0); if rule.type == .closeInTime { Stepper("Within \(rule.days) d", value: Binding(get: { rule.days }, set: { var x = rule; x.days = $0; e.put(x) }), in: 1...60).font(.ui(11.5)).controlSize(.small) } }
        HStack { Btn("Keep changes") { save() }.disabled(list(folders) == rule.scope.folders && list(tags) == rule.scope.tags && text.trimmed == rule.text); if rule.type == .customLens { Btn("Remove", .danger) { e.delete(rule) } } }
    }.onAppear { load() }.onChange(of: rule) { load() } }
    func load() { weight = rule.weight; strength = rule.minStrength; folders = rule.scope.folders.joined(separator: ", "); tags = rule.scope.tags.joined(separator: ", "); text = rule.text }
    func list(_ s: String) -> [String] { s.split(separator: ",").map { String($0).trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "#")) }.filter { !$0.isEmpty } }
    func save() { var x = rule; x.weight = weight; x.minStrength = strength; x.scope.folders = list(folders); x.scope.tags = list(tags); if x.type == .customLens, text.trimmed.count > 5 { if x.name == x.text.clipped(40) { x.name = text.trimmed.clipped(40) }; x.text = text.trimmed }; if x != rule { e.put(x) } }
    func toggle(_ k: BrainKind) { var x = rule, s = Set(x.scope.kinds.isEmpty ? BrainKind.allCases : x.scope.kinds); if s.remove(k) == nil { s.insert(k) }; guard !s.isEmpty else { return }; x.scope.kinds = s.count == BrainKind.allCases.count ? [] : BrainKind.allCases.filter(s.contains); e.put(x) }
    func slider(_ t: String, _ b: Binding<Double>, _ r: ClosedRange<Double>, _ v: String) -> some View { HStack { Text(t).font(.ui(11.5)).foregroundStyle(C.sub).frame(width: 118, alignment: .leading); Slider(value: b, in: r) { if !$0 { save() } }.controlSize(.mini).accessibilityLabel(t); Text(v).font(.mono(10)).foregroundStyle(C.faint).frame(width: 34, alignment: .trailing) } }
}
