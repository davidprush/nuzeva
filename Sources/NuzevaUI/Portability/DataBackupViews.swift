import AppKit
import SwiftUI
import NuzevaCore
import NuzevaPortability

/// Settings: export, import, and undo for the last import.
struct DataBackupPanel: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @ObservedObject var m: PortabilityModel
    @State private var older: ImportBackup?
    @State private var drop: ImportBackup?
    var body: some View { Panel("Data & Backup", "export and import") { Scroll { VStack(alignment: .leading, spacing: 8) {
        Small("Move your Nuzeva settings and data to another Mac, or keep a copy.", C.sub)
        HStack(spacing: 8) { Btn("Export\u{2026}", .main) { m.startExport() }; Btn("Import\u{2026}") { m.chooseAndOpen() }.disabled(!e.isPrimary || !e.canWrite); Spacer(minLength: 0) }.disabled(m.busy != nil)
        if !e.isPrimary { Small("This Mac follows the Primary. Import on the Primary, or unlink this Mac first.", C.amber) }
        if let p = m.busy, !m.exporting, m.bundle == nil { ProgressView(value: p).tint(C.blue); Small(m.working + "\u{2026}") }
        Small(m.last.map { "Last export: \(Clock.format($0.at, "MMM d, HH:mm")) \u{00B7} \($0.name)" } ?? "Last export: none")
        if let b = m.newest, b.state != .undone { latest(b) }
        Rule(); Label2("Import backups")
        if m.backups.isEmpty { Small("None yet. One is taken before every import, so an import can be undone.") }
        ForEach(m.backups) { b in HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) { Text("\(Clock.format(b.at, "MMM d, HH:mm")) \u{00B7} before \(b.mode == .merge ? "Merge" : "Replace")").font(.ui(12)).foregroundStyle(C.text); Text("\(Count.of(b.notes, "note")), \(Count.of(b.deskItems, "desk item"))").font(.mono(10)).foregroundStyle(C.faint) }
            Spacer(minLength: 4)
            if b.state == .undone { Pill("Undone", C.sub) } else if b.id != m.newest?.id { Btn("Undo") { older = b } }
            Btn("Delete") { drop = b }.accessibilityLabel("Delete the backup from \(Clock.format(b.at, "MMM d, HH:mm"))")
        }.disabled(m.busy != nil).accessibilityElement(children: .contain) }
        Rule(); Small(ExclusionPolicy.sentence)
    }.padding(.bottom, 4) } }
        .onAppear { m.refresh(); if let u = Self.demo("NUZEVA_IMPORT") { m.open(URL(fileURLWithPath: u)) } else if let u = Self.demo("NUZEVA_EXPORT") { m.startExport(); if u.hasPrefix("/") { m.export(to: URL(fileURLWithPath: u)) } } }
        .sheet(isPresented: $m.exporting) { ExportSheet(m: m).environmentObject(e).environmentObject(nav) }
        .sheet(isPresented: Binding(get: { m.bundle != nil }, set: { if !$0 { m.close() } })) { ImportSheet(m: m).environmentObject(e) }
        .confirmationDialog("Undo this earlier import?", isPresented: Binding(get: { older != nil }, set: { if !$0 { older = nil } })) { Button("Undo Import") { if let b = older { m.undo(b) } } } message: { Text("Notes, desk items and settings go back to how they were before it, including changes from later imports. A snapshot is taken first.") }
        .confirmationDialog("Delete this backup?", isPresented: Binding(get: { drop != nil }, set: { if !$0 { drop = nil } })) { Button("Delete", role: .destructive) { if let b = drop { m.forget(b) } } } message: { Text("That import can no longer be undone. Your notes and desk are not touched.") }
    }
    func latest(_ b: ImportBackup) -> some View { let stopped = b.state == .applying, c = stopped ? C.amber : C.green
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: stopped ? "exclamationmark.triangle" : "checkmark.circle").font(.ui(13)).foregroundStyle(c)
            Text(stopped ? "An import did not finish. Undo it to put everything back." : b.text).font(.ui(12)).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4); Btn("Undo Import", .main) { m.undo(b) }.disabled(m.busy != nil || !e.isPrimary)
        }.padding(8).background(C.tile).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(c.opacity(0.6))).accessibilityElement(children: .contain)
    }
    /// Opens a sheet at launch for captures, once.
    private static var shown: Set<String> = []
    static func demo(_ k: String) -> String? { guard let v = ProcessInfo.processInfo.environment[k], !v.isEmpty, shown.insert(k).inserted else { return nil }; return v }
}

struct ExportSheet: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @ObservedObject var m: PortabilityModel
    var body: some View { VStack(alignment: .leading, spacing: 10) {
        Text("Export Nuzeva Data").font(.ui(16, .semibold)).foregroundStyle(C.text)
        if let x = m.exported { done(x.url, x.report) } else { form }
    }.padding(18).frame(width: 580).background(C.panel).preferredColorScheme(Theme.scheme) }

    @ViewBuilder var form: some View { let s = m.summary
        Small("Choose what to include. The bundle is a plain file and is not encrypted.", C.sub)
        VStack(alignment: .leading, spacing: 0) {
            row("Settings", "look, text size, panels, globe", $m.scope.settings)
            ForEach(DeskGroup.allCases) { g in row(g.label, s.map { "\($0.desk[g] ?? 0)" } ?? "", Binding(get: { m.scope.desk.contains(g) }, set: { if $0 { m.scope.desk.insert(g) } else { m.scope.desk.remove(g) } })) }
            Rule().padding(.vertical, 4)
            row("Notes", s.map { "\($0.notes), including transcripts" } ?? "", $m.scope.notes)
            row("Attachments", s.map { "\($0.attachments), \(Bytes.text($0.attachmentBytes))" } ?? "", $m.scope.attachments)
            HStack(spacing: 8) { row("Secret notes", s.map { "\($0.secret)" } ?? "", $m.scope.secretNotes).disabled(!e.unlocked || !m.scope.notes); if !e.unlocked { Btn("Unlock\u{2026}") { m.exporting = false; nav.unlock = true } } }
            row("Note history", "earlier versions", $m.scope.history).disabled(!m.scope.notes)
            row("Added Wikipedia articles", s.map { "\($0.articles)" } ?? "", $m.scope.wikiArticles)
        }
        if m.scope.secretNotes { Small("Secret notes will be written into the bundle as plain files. Anyone who has the bundle can read them. The bundle is not encrypted.", C.amber) }
        if m.scope.history { Small("Adds earlier versions of your notes. Older versions of secret notes are included only if secret notes are included.") }
        Small(ExclusionPolicy.sentence)
        Small("The export stops, and no bundle is written, if a note or item contains a Mac name, your account name, a private file path or a key. You get a list of what to change. Nothing is changed for you.")
        if !m.problem.isEmpty { Small(m.problem, C.red) }
        if !m.blocked.isEmpty { stopped }
        if let p = m.busy { ProgressView(value: p).tint(C.blue) }
        HStack { Spacer(); Btn("Cancel", small: false) { m.exporting = false }.keyboardShortcut(.cancelAction); Btn("Export\u{2026}", .main, small: false) { m.chooseAndExport() }.keyboardShortcut(.defaultAction).disabled(m.scope.isEmpty) }.disabled(m.busy != nil)
    }
    /// Everything that stopped the export, by name.
    var stopped: some View { VStack(alignment: .leading, spacing: 6) {
        ScrollView { VStack(alignment: .leading, spacing: 4) { ForEach(Array(m.blocked.enumerated()), id: \.offset) { _, x in
            VStack(alignment: .leading, spacing: 1) { Text(x.name).font(.ui(11.5, .medium)).foregroundStyle(C.text); Text(x.found.joined(separator: ", ")).font(.mono(10)).foregroundStyle(C.amber) }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
        } }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(8) }.frame(height: min(132, CGFloat(m.blocked.count) * 35 + 14)).background(C.tile).overlay(Rectangle().strokeBorder(C.border))
        HStack(alignment: .firstTextBaseline, spacing: 8) { Small(ExportBlocked.help); Spacer(minLength: 0); Btn("Copy list") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(m.blocked.map(\.text).joined(separator: "\n"), forType: .string) } }
    } }
    func row(_ t: String, _ d: String, _ b: Binding<Bool>) -> some View { HStack(spacing: 8) { Check(t, b).frame(width: 230, alignment: .leading); Text(d).font(.mono(10.5)).foregroundStyle(C.faint).lineLimit(1); Spacer(minLength: 0) } }
    @ViewBuilder func done(_ u: URL, _ r: ExportReport) -> some View {
        HStack(spacing: 8) { Image(systemName: "checkmark.circle").foregroundStyle(C.green); Text(r.text).font(.ui(12.5)).foregroundStyle(C.text) }
        Text("\(u.lastPathComponent) \u{00B7} \(Bytes.text(r.bytes))").font(.mono(11)).foregroundStyle(C.sub).textSelection(.enabled)
        ForEach(r.notes, id: \.self) { Small($0, C.sub) }
        HStack { Spacer(); Btn("Show in Finder", small: false) { NSWorkspace.shared.activateFileViewerSelecting([u]) }; Btn("Done", .main, small: false) { m.exporting = false }.keyboardShortcut(.defaultAction) }
    }
}

struct ImportSheet: View {
    @EnvironmentObject var e: Engine
    @ObservedObject var m: PortabilityModel
    static let heads = ["In bundle", "Add", "Update", "Keep local", "Conflicts", "Remove", "Same"]
    var body: some View { VStack(alignment: .leading, spacing: 10) { if let b = m.bundle { let f = b.manifest
        Text("Import Nuzeva Bundle").font(.ui(16, .semibold)).foregroundStyle(C.text)
        VStack(alignment: .leading, spacing: 3) {
            Text(b.name).font(.mono(11.5)).foregroundStyle(C.text).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 8) { Small("Made by Nuzeva \(f.app.version) (\(f.app.build))\(f.created.map { " on " + Clock.format($0, "MMM d, yyyy, HH:mm") } ?? "")", C.sub); Pill("Integrity verified", C.green) }
        }
        HStack(spacing: 10) { Seg(items: [(ImportMode.merge, "Merge"), (.replace, "Replace")], pick: $m.mode).accessibilityElement(children: .contain).accessibilityLabel("Mode"); Small(m.mode == .merge ? "Adds new items and keeps whichever copy is newer. Replaced text stays in note history." : "Makes the ticked categories match the bundle. Items only on this Mac are removed.", C.sub) }.disabled(m.busy != nil)
        table(b)
        if let p = m.plan {
            ForEach(p.notices, id: \.self) { n in HStack(alignment: .firstTextBaseline, spacing: 6) { Dot(color: C.amber); Small(n, C.sub) } }
            if p.changes == 0 { Small("Everything ticked is already on this Mac.", C.sub) }
        }
        Small("This is a preview. Nothing has changed yet. A backup is taken before anything does, and you can undo the import after.")
        if !m.problem.isEmpty { Small(m.problem, C.red) }
        if let p = m.busy { ProgressView(value: p).tint(C.blue); Small(m.working + "\u{2026}") }
        HStack { Spacer(); Btn("Cancel", small: false) { m.close() }.keyboardShortcut(.cancelAction); Btn(m.mode == .merge ? "Import" : "Replace\u{2026}", m.mode == .merge ? .main : .danger, small: false) { m.confirm() }.keyboardShortcut(.defaultAction).disabled((m.plan?.changes ?? 0) == 0 && (m.plan?.rows.first { $0.id == "history" }?.add ?? 0) == 0) }.disabled(m.busy != nil)
    } }.padding(18).frame(width: 720).background(C.panel).preferredColorScheme(Theme.scheme)
        .confirmationDialog("Replace \(Count.of(m.plan?.deskItems ?? 0, "desk item")) and \(Count.of(m.plan?.noteItems ?? 0, "note")) with the bundle?", isPresented: $m.sure) { Button("Replace", role: .destructive) { m.apply() } } message: { Text("\((m.plan?.trashed ?? 0) > 0 ? "\(Count.of(m.plan!.trashed, "file")) only on this Mac move to Nuzeva's trash folder. " : "")A backup is taken first.") }
    }
    func table(_ b: OpenBundle) -> some View { let rows = Portability.categories(b).map { id in (id, m.plan?.rows.first { $0.id == id }) }
        return VStack(spacing: 0) {
            HStack(spacing: 0) { Label2("Category").frame(maxWidth: .infinity, alignment: .leading); ForEach(Self.heads, id: \.self) { Label2($0).frame(width: 66, alignment: .trailing) } }.padding(.horizontal, 8).frame(height: 24).accessibilityHidden(true)
            Rule()
            ForEach(rows, id: \.0) { id, r in HStack(spacing: 0) {
                Check(PlanLabels.of(id), Binding(get: { m.picks.contains(id) }, set: { if $0 { m.picks.insert(id) } else { m.picks.remove(id) } })).disabled(m.busy != nil)
                ForEach(Array([r?.inBundle, r?.add, r?.update, r?.keep, r?.beside, r?.remove, r?.same].enumerated()), id: \.offset) { i, n in Text(n.map { $0 == 0 ? "\u{2013}" : "\($0)" } ?? "").font(.mono(11)).foregroundStyle(tint(i, n ?? 0)).frame(width: 66, alignment: .trailing) }
            }.padding(.horizontal, 8).frame(minHeight: 23).opacity(m.picks.contains(id) ? 1 : 0.55)
                .accessibilityElement(children: .combine).accessibilityValue(r.map { r in zip(Self.heads, [r.inBundle, r.add, r.update, r.keep, r.beside, r.remove, r.same]).map { "\($0) \($1)" }.joined(separator: ", ") } ?? "not included") }
        }.background(C.tile).overlay(Rectangle().strokeBorder(C.border))
    }
    func tint(_ i: Int, _ n: Int) -> Color { n == 0 ? C.faint : i == 1 ? C.green : i == 2 ? C.blue : i == 4 ? C.amber : i == 5 ? C.red : C.text }
}
