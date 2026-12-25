import SwiftUI
import AppKit
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaBrief

/// The morning brief, with a way to keep it and to say how each part did.
struct BriefPanel: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @State private var dropping = false
    var body: some View { Panel("Morning brief", e.brief.map { Clock.ago($0.at) } ?? "", trailing: { if let b = e.brief { Pill(b.origin.hasPrefix("mlx") ? "MLX" : "Assembled", b.origin.hasPrefix("mlx") ? C.purple : C.sub) } }) {
        VStack(alignment: .leading, spacing: 8) {
            Scroll { if let b = e.brief { VStack(alignment: .leading, spacing: 9) {
                Text(b.text).font(.ui(12.5)).foregroundStyle(C.text).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ForEach(b.sections.filter { !$0.items.isEmpty }) { s in head(b, s); ForEach(s.items, id: \.self) { i in Text("\u{2022} \(i)").font(.ui(11.5)).foregroundStyle(C.sub).fixedSize(horizontal: false, vertical: true) } }
                if b.origin.hasPrefix("mlx:") { Small("Written by \(b.origin.dropFirst(4)). Check it against the list.") }
            } } else { Empty("No brief yet", "It is put together at 08:00, or press a button.") } }
            if !e.modelBusy.isEmpty { Small(e.modelBusy + "\u{2026}", C.purple) }
            if e.briefShapedBy > 0 { Small("The next brief is shaped by \(e.briefShapedBy) feedback note\(e.briefShapedBy == 1 ? "" : "s").") }
            if let b = e.brief { let n = e.briefNote(b); HStack { Toggle("Save to Brain", isOn: Binding(get: { n != nil }, set: { on in if on { e.attempt("Saved in Briefs.") { try e.saveBrief(b) } } else { dropping = true } })).toggleStyle(.switch).controlSize(.mini).font(.ui(11.5)).foregroundStyle(C.text); Spacer(); if let n { Btn("Open note") { nav.open(note: n, e) } } }
                .confirmationDialog("Move the saved brief to the trash?", isPresented: $dropping) { Button("Move to trash", role: .destructive) { if let n { e.attempt { try e.trash(n) } } } } message: { Text("Only the note goes. The brief stays here.") } }
            HStack { Btn("Assemble") { e.attempt { try await e.writeBrief(model: false) } }; Btn("Write with MLX", .purple) { e.attempt { try await e.writeBrief(model: true) } }.disabled(!e.modelBusy.isEmpty) }
        } } }
    func head(_ b: Brief, _ s: Brief.Section) -> some View { let n = e.briefNote(b, section: s); return HStack(spacing: 8) { Label2(s.title); Spacer(minLength: 0)
        icon(n == nil ? "square.and.arrow.down" : "checkmark.circle", n == nil ? "Save \(s.title) to Brain" : "Open the saved \(s.title) note") { if let n { nav.open(note: n, e) } else { e.attempt("\(s.title) saved in Briefs.") { try e.saveBrief(b, section: s) } } }
        icon("hand.thumbsup", "\(s.title) was good") { say(s, .up) }; icon("hand.thumbsdown", "\(s.title) was poor") { say(s, .down) } } }
    func icon(_ n: String, _ t: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: n).font(.ui(10.5)).foregroundStyle(C.sub).frame(width: 18, height: 16).contentShape(Rectangle()) }.buttonStyle(.plain).help(t).accessibilityLabel(t) }
    func say(_ s: Brief.Section, _ v: BriefVerdict) { let t = s.title.lowercased(); e.attempt("Recorded. The next brief uses it.") { try e.recordBriefFeedback(t.contains("market") ? .markets : t.contains("news") || t.contains("stor") ? .topics : .other, v, section: s.title) } }
}

struct BriefLearningPanel: View {
    @EnvironmentObject var e: Engine
    @State private var aspect = BriefAspect.freshness
    @State private var note = ""
    @State private var standing = ""
    var body: some View { Panel("Preference learning", e.briefFeedback.isEmpty ? "" : "\(e.briefFeedback.count)", trailing: { Btn("Export for LoRA / RLHF") { export() }.disabled(e.briefFeedback.isEmpty) }) { Scroll { VStack(alignment: .leading, spacing: 8) {
        Flow { ForEach(BriefAspect.allCases, id: \.self) { a in Button { aspect = a } label: { Pill(a.label, aspect == a ? C.blue : C.sub) }.buttonStyle(.plain).accessibilityAddTraits(aspect == a ? .isSelected : []) } }
        Field("What should change, in your words", $note)
        VStack(alignment: .leading, spacing: 5) { Btn("Used current data well", .main) { record(.up) }; Btn("Missed or misused current data", .danger) { record(.down) } }.disabled(e.brief == nil)
        HStack { Field("Always keep in mind", $standing) { e.setBriefGuidance(standing) }; Btn("Keep") { e.setBriefGuidance(standing); e.say("Kept for every brief.") }.disabled(standing.trimmed == e.briefGuidance.text) }
        Rule()
        if e.briefFeedback.isEmpty { Small("What you record here shapes the next brief on every Mac.") }
        ForEach(e.briefFeedback.prefix(12)) { f in HStack(alignment: .top, spacing: 7) { Image(systemName: f.verdict == .up ? "hand.thumbsup" : "hand.thumbsdown").font(.ui(10.5)).foregroundStyle(f.verdict == .up ? C.green : C.amber).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) { Text(f.note.isEmpty ? (f.verdict == .up ? "Good" : "Poor") + (f.section.map { ": \($0)" } ?? "") : f.note).font(.ui(11.5)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true); Small("\(f.aspect.label) \u{00B7} \(Clock.ago(f.at))") }; Spacer(minLength: 0); Btn("Remove") { e.removeBriefFeedback(f) } } }
    } } }.onAppear { standing = e.briefGuidance.text }.onChange(of: e.briefGuidance.text) { standing = e.briefGuidance.text } }
    func record(_ v: BriefVerdict) { let n = note; e.attempt("Recorded. The next brief uses it.") { try e.recordBriefFeedback(aspect, v, note: n) }; note = "" }
    func export() {
        let p = NSSavePanel(); p.nameFieldStringValue = "nuzeva-brief-feedback-\(Clock.format(Date(), "yyyy-MM-dd")).jsonl"; p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard p.runModal() == .OK, let u = p.url else { return }; e.attempt("Exported \(e.briefFeedback.count) entries.") { try Data(BriefExport.jsonl(e.briefFeedback).utf8).write(to: u, options: .atomic) }
    }
}
