import SwiftUI
import NuzevaCore
import NuzevaBrain
import NuzevaLibrary

/// Words to mark in the text being read.
private struct FindMark: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues { var findMark: String { get { self[FindMark.self] } set { self[FindMark.self] = newValue } } }

struct RichText: View { let s: String; var size: CGFloat = 13; var color = C.text
    @Environment(\.findMark) var mark
    static func marked(_ a: AttributedString, _ q: String) -> AttributedString { var a = a; let q = q.trimmed; guard !q.isEmpty else { return a }; var at = a.startIndex; while at < a.endIndex, let r = a[at...].range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) { a[r].backgroundColor = C.amber.opacity(0.45); at = r.upperBound }; return a }
    var body: some View { Text(Self.marked(Self.make(s), mark)).font(.ui(size)).foregroundStyle(color).tint(C.blue).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    static func make(_ s: String) -> AttributedString { (try? AttributedString(markdown: Markdown.inline(s), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s) } }

/// Draws a note. Links to other notes open inside Nuzeva.
struct NoteBody: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    let path: String, text: String; var depth = 0
    /// Already read blocks, for long texts that are drawn a block at a time.
    var ready: [MarkdownBlock]?
    /// Opens a link to another article. Without it such links go to the web.
    var article: ((String) -> Void)?
    var body: some View {
        let f = FrontMatter(text), skip = text.components(separatedBy: "\n").count - f.body.components(separatedBy: "\n").count, blocks = ready ?? Markdown.parse(f.body)
        VStack(alignment: .leading, spacing: 8) { ForEach(blocks.indices, id: \.self) { i in block(blocks[i], skip) } }.frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { u in
                if let article, let t = WikiText.title(from: u) { article(t); return .handled }
                if u.scheme == "nuzeva-note" { let t = String(u.absoluteString.dropFirst("nuzeva-note:".count)).removingPercentEncoding ?? ""; if let p = e.index.resolve(t, from: path) { nav.open(note: p, e) } else { e.attempt { let p = try e.newNote(t); nav.open(note: p, e) } }; return .handled }
                return ["http", "https", "mailto"].contains(u.scheme ?? "") ? .systemAction : .discarded })
    }
    @ViewBuilder func block(_ b: MarkdownBlock, _ skip: Int) -> some View {
        switch b {
        case .heading(let n, let s): RichText(s: s, size: [0, 20, 16, 14, 13, 13, 13][min(6, n)]).fontWeight(.semibold).padding(.top, n < 3 ? 4 : 2)
        case .paragraph(let s): RichText(s: s)
        case .bullet(let i, let s): HStack(alignment: .firstTextBaseline, spacing: 8) { Text("\u{2022}").foregroundStyle(C.cyan); RichText(s: s) }.padding(.leading, CGFloat(i) * 16)
        case .numbered(let i, let n, let s): HStack(alignment: .firstTextBaseline, spacing: 6) { Text(n + ".").font(.mono(12)).foregroundStyle(C.cyan); RichText(s: s) }.padding(.leading, CGFloat(i) * 16)
        case .task(let line, let done, let s, let i):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button { if let t = e.note(path)?.tasks.first(where: { $0.text == s && $0.done == done && $0.line == line + skip }) ?? e.note(path)?.tasks.first(where: { $0.text == s && $0.done == done }) { e.toggle(t) } } label: { Image(systemName: done ? "checkmark.square.fill" : "square").foregroundStyle(done ? C.cyan : C.blue).font(.ui(13)) }.buttonStyle(.plain).accessibilityLabel(done ? "Done: \(s)" : "To do: \(s)")
                RichText(s: s, color: done ? C.faint : C.text).strikethrough(done)
            }.padding(.leading, CGFloat(i) * 16)
        case .quote(let s): RichText(s: s, color: C.sub).padding(.leading, 10).overlay(alignment: .leading) { Rectangle().fill(C.corner).frame(width: 2) }
        case .code(_, let s): ScrollView(.horizontal) { Text(s).font(.mono(11.5)).foregroundStyle(C.text).textSelection(.enabled).padding(9) }.frame(maxWidth: .infinity, alignment: .leading).background(C.tile).overlay(Rectangle().strokeBorder(C.border))
        case .rule: Rule()
        case .table(let rows): Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) { ForEach(rows.indices, id: \.self) { r in GridRow { ForEach(rows[r].indices, id: \.self) { c in RichText(s: rows[r][c], size: 12).fontWeight(r == 0 ? .semibold : .regular).padding(6).frame(maxWidth: .infinity, alignment: .leading).background(r == 0 ? C.tile : .clear).overlay(Rectangle().strokeBorder(C.border, lineWidth: 0.5)) } } } }
        case .image(let alt, let t): if t.hasPrefix("http") { Btn("Open image: \(alt.isEmpty ? "web" : alt)") { openURL(t) } } else { attachment(t) }
        case .embed(let raw):
            let t = String(raw.split(separator: "|").first ?? ""), name = t.components(separatedBy: CharacterSet(charactersIn: "#^")).first ?? t
            if e.index.attachment(name) != nil { attachment(name) }
            else if depth < 1, let p = e.index.resolve(name, from: path), let n = e.note(p) { VStack(alignment: .leading, spacing: 6) { HStack { Label2("Embedded from"); Button(n.title) { nav.open(note: p, e) }.buttonStyle(.plain).foregroundStyle(C.blue).font(.ui(12)) }; NoteBody(path: p, text: e.text(p), depth: depth + 1) }.padding(10).background(C.tile).overlay(Rectangle().strokeBorder(C.border)) }
            else { Small("Missing: \(t)", C.amber) }
        }
    }
    @ViewBuilder func attachment(_ name: String) -> some View {
        if let p = e.index.attachment(name), let s = e.store {
            let u = s.vault.url(p)
            if let im = Self.image(u) { Image(nsImage: im).resizable().scaledToFit().frame(maxWidth: min(620, im.size.width), alignment: .leading) }
            else if FileManager.default.fileExists(atPath: u.path) { Btn("Open \((p as NSString).lastPathComponent)") { NSWorkspace.shared.open(u) } }
            else { Btn("Get \((p as NSString).lastPathComponent) from the Primary") { e.attempt { try await e.link?.fetchAttachment(p); e.reindex() } } }
        } else { Small("Missing attachment: \(name)", C.amber) }
    }
    static let cache = NSCache<NSString, NSImage>()
    static func image(_ u: URL) -> NSImage? { guard ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "svg", "bmp"].contains(u.pathExtension.lowercased()) else { return nil }; if let c = cache.object(forKey: u.path as NSString) { return c }; guard let i = NSImage(contentsOf: u) else { return nil }; cache.setObject(i, forKey: u.path as NSString); return i }
}

/// Plain text editing with undo, find and no smart quotes, so Markdown stays exactly as typed.
struct Editor: NSViewRepresentable {
    @Binding var text: String
    var onSave: () -> Void = {}
    final class Text: NSTextView { var save: () -> Void = {}; override func performKeyEquivalent(with e: NSEvent) -> Bool { if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "s" { save(); return true }; return super.performKeyEquivalent(with: e) } }
    final class Co: NSObject, NSTextViewDelegate { var p: Editor; init(_ p: Editor) { self.p = p }; func textDidChange(_ n: Notification) { if let v = n.object as? NSTextView { p.text = v.string } } }
    func makeCoordinator() -> Co { Co(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let v = Text(frame: .zero); v.delegate = context.coordinator; v.isRichText = false; v.allowsUndo = true; v.usesFindBar = true; v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false; v.isAutomaticTextReplacementEnabled = false; v.isAutomaticSpellingCorrectionEnabled = false
        v.isVerticallyResizable = true; v.autoresizingMask = [.width]; v.textContainer?.widthTracksTextView = true; v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude); v.textContainerInset = NSSize(width: 8, height: 8); v.setAccessibilityLabel("Note text")
        let s = NSScrollView(); s.documentView = v; s.hasVerticalScroller = true; s.drawsBackground = false; v.drawsBackground = false; style(v); v.string = text; return s
    }
    func style(_ v: Text) { v.font = .monospacedSystemFont(ofSize: 12.5 * Theme.scale, weight: .regular); v.textColor = NSColor(C.text); v.insertionPointColor = NSColor(C.cyan) }
    func updateNSView(_ s: NSScrollView, context: Context) { guard let v = s.documentView as? Text else { return }; context.coordinator.p = self; v.save = onSave; style(v); if v.string != text { let r = v.selectedRange(); v.string = text; v.setSelectedRange(NSRange(location: min(r.location, (text as NSString).length), length: 0)) } }
}
