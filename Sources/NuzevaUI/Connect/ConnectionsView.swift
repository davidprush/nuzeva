import SwiftUI
import NuzevaCore
import NuzevaBrain
import NuzevaConnect

/// The color of a relation in panels and in the graph.
func relationColor(_ r: Relation) -> Color { Color(GraphBuild.relationHex(r)) }

struct RelationKey: View { var body: some View { HStack(spacing: 12) { ForEach([("Supports", Relation.supports), ("Contradicts", .contradicts), ("Causes or follows", .causes), ("Same subject or pattern", .pattern)], id: \.0) { t, r in HStack(spacing: 5) { Line2().stroke(relationColor(r), style: StrokeStyle(lineWidth: 2, dash: [5, 3])).frame(width: 22, height: 2); Small(t, C.sub) } }; Spacer(minLength: 0) } } }
private struct Line2: Shape { func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } } }

/// Starts and stops an analysis, and says how the last one went.
struct AnalyzeBar: View {
    @EnvironmentObject var e: Engine
    var body: some View { VStack(alignment: .leading, spacing: 5) {
        if let p = e.analysis { HStack { ProgressView(value: p.total > 0 ? Double(p.done) / Double(p.total) : nil).tint(C.purple); Btn("Stop") { e.stopAnalysis() } }; Small(p.total > 0 ? "\(p.stage), \(p.done) of \(p.total)" : p.stage + "\u{2026}", C.purple) }
        else { HStack { Btn("Analyze", .main) { e.startAnalysis() }; Btn("Rules only") { e.startAnalysis(useModel: false) }; Spacer(minLength: 0) }; if !e.analysisNote.isEmpty { Small(e.analysisNote) } }
    } }
}

/// The small panel beside a note: what connects to it, then the strongest findings.
struct ConnectionsPanel: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    var body: some View { let all = e.openInsights, here = nav.note.map { n in all.filter { $0.items.contains { $0.id == n } } } ?? [], l = here + all.filter { i in !here.contains { $0.id == i.id } }
        Panel("Connections", "\(all.count)", pad: false, trailing: { Btn(nav.connections ? "Show note" : "Show all") { nav.connections.toggle() } }) { VStack(alignment: .leading, spacing: 0) {
            AnalyzeBar().padding(8); Rule()
            if l.isEmpty { Empty("Nothing found yet", "Analyze looks for connections. It runs only when you press it.") } else { Scroll { ForEach(l.prefix(12)) { i in Line(title: i.title, sub: i.conclusion.clipped(90), trail: i.status == .saved ? "Saved" : "", dot: relationColor(i.relation), selected: nav.connections && nav.insight == i.id) { nav.show(insight: i.id) }; Rule() } }.padding(.horizontal, 4) }
        } } }
}

/// All findings, with the evidence for the one picked.
struct ConnectionsView: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var kind: Relation?
    var body: some View { let l = e.openInsights.filter { kind == nil || $0.relation == kind }, s = l.first { $0.id == nav.insight } ?? l.first
        Panel("Connections", "\(l.count)", pad: false, trailing: { Menu(kind?.label ?? "All kinds") { Button("All kinds") { kind = nil }; Divider(); ForEach(Relation.allCases, id: \.self) { r in Button(r.label) { kind = r } } }.menuStyle(.borderlessButton).font(.ui(11)).fixedSize(); Btn("Show in Graph") { nav.tab = .graph }; Btn("Close") { nav.connections = false } }) {
            if l.isEmpty { Empty("Nothing found yet", "Press Analyze to look through your notes, transcripts, briefs and news.") } else { GeometryReader { g in VStack(spacing: 0) {
                Scroll { ForEach(l) { i in HStack(spacing: 6) { Line(title: i.title, sub: i.conclusion.clipped(160), trail: "\(Int((i.confidence * 100).rounded()))%", dot: relationColor(i.relation), selected: i.id == s?.id) { nav.insight = i.id }; Pill(i.status == .saved ? "In Brain" : i.relation.label, i.status == .saved ? C.green : relationColor(i.relation)) }.padding(.trailing, 8); Rule() } }.padding(.horizontal, 4).frame(height: g.size.height * 0.42)
                Rule(); Scroll { if let s { InsightDetail(insight: s) } }.padding(12)
            } } }
        } }
}

struct InsightDetail: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    let insight: Insight; var compact = false
    var body: some View { let i = insight
        VStack(alignment: .leading, spacing: 9) {
            Text(i.title).font(.ui(compact ? 13 : 16, .semibold)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Flow { Pill(i.relation.label, relationColor(i.relation)); Pill("\(Int((i.confidence * 100).rounded()))% sure"); Pill(i.byModel ? "Written by a model" : "Found by rules", i.byModel ? C.purple : C.sub) }
            Text(i.conclusion).font(.ui(12.5)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if !i.why.isEmpty { Small(i.why, C.sub) }
            Label2("Evidence")
            ForEach(i.evidence.indices, id: \.self) { k in let v = i.evidence[k]; VStack(alignment: .leading, spacing: 3) { Text("\u{201C}\(v.quote)\u{201D}").font(.ui(12)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true).textSelection(.enabled); source(v.item, i) }.padding(.leading, 9).overlay(alignment: .leading) { Rectangle().fill(relationColor(i.relation)).frame(width: 2) } }
            let rest = i.items.filter { x in !i.evidence.contains { $0.item == x.id } }; if !rest.isEmpty { Label2("Also"); ForEach(rest) { source($0.id, i) } }
            if !i.rules.isEmpty { Small("Rules: " + i.rules.map { r in e.connectionRules.first { $0.id == r }?.name ?? r }.joined(separator: ", ")) }
            if i.byModel { Small("Written by \(i.origin.replacingOccurrences(of: "mlx:", with: "")). Every quote was checked against its source. The conclusion was not.") }
            HStack { if i.status == .saved { Btn("Open note") { nav.open(note: i.notePath, e) } } else { Btn("Save to Brain", .main) { e.attempt("Saved in Brain Insights.") { try e.saveInsight(i) } } }; Btn("Dismiss") { e.dismiss(i) } }
        }.frame(maxWidth: .infinity, alignment: .leading) }
    func source(_ id: String, _ i: Insight) -> some View { Button { nav.open(item: id, e) } label: { Text(i.items.first { $0.id == id }?.title ?? id).font(.ui(11.5)).foregroundStyle(C.blue).multilineTextAlignment(.leading) }.buttonStyle(.plain) }
}
