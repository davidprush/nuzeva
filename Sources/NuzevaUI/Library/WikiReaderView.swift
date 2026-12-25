import SwiftUI
import NuzevaCore
import NuzevaBrain
import NuzevaLibrary

/// Loads articles for the reader and remembers the way back.
@MainActor final class WikiReader: ObservableObject {
    @Published private(set) var trail = WikiTrail()
    @Published private(set) var blocks: [MarkdownBlock] = []
    @Published private(set) var wanted: WikiArticle?
    @Published private(set) var loading = false
    /// Why the wanted article is not shown.
    @Published private(set) var problem: WikiLookup?
    private var strict = false, job: Task<Void, Never>?
    func open(_ a: WikiArticle, _ e: Engine, strict: Bool = false) {
        job?.cancel(); wanted = a; self.strict = strict; loading = true; problem = nil
        job = Task { let r = await e.wikiOpen(a, strict: strict); guard !Task.isCancelled else { return }; loading = false; if let x = r.article { await show(x) } else { problem = r } }
    }
    func retry(_ e: Engine) { if let w = wanted { open(w, e, strict: strict) } }
    func show(_ a: WikiArticle) async { let t = a.text.trimmed.isEmpty ? a.abstract : a.text, b = await Task.detached { Markdown.parse(WikiText.normalise(t)) }.value; trail.open(a); wanted = a; blocks = b; problem = nil; loading = false }
    /// False when there is nothing to go back to.
    func back() -> Bool {
        job?.cancel(); loading = false
        // A page that did not open was never part of the way here.
        if problem != nil { problem = nil; wanted = trail.current; return trail.current != nil }
        guard trail.back(), let c = trail.current else { return false }; wanted = c; let t = c.text.trimmed.isEmpty ? c.abstract : c.text; blocks = Markdown.parse(WikiText.normalise(t)); return true
    }
}

struct WikiReaderView: View {
    @EnvironmentObject var e: Engine
    @EnvironmentObject var nav: Nav
    @ObservedObject var reader: WikiReader
    let leave: () -> Void, search: (String) -> Void
    @State private var finding = false
    @State private var q = ""
    @State private var at = 0
    @State private var picking = false
    @State private var picked: Set<Int> = []
    @State private var note: String?
    var body: some View { let a = reader.trail.current
        Panel("Wikipedia", a.map { $0.fromPrimary ? "offline, from \(e.primaryName)" : "offline" } ?? "offline", pad: false, trailing: { Btn("Back") { if !reader.back() { leave() } }; if a != nil, reader.problem == nil { Btn("Find") { finding.toggle(); if !finding { q = "" } }; Btn("Open online") { if let a { openURL(a.url.isEmpty ? "https://en.wikipedia.org/wiki/\(a.title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")" : a.url) } } } }) {
            if let p = reader.problem { trouble(p) } else if reader.loading { VStack(spacing: 8) { ProgressView().controlSize(.small); Small("Opening \u{201C}\(reader.wanted?.title ?? "")\u{201D}\u{2026}") }.frame(maxWidth: .infinity, maxHeight: .infinity) } else if let a { page(a) } else { Empty("Pick an article") }
        }.onChange(of: a?.id) { picking = false; picked = []; q = ""; finding = false; at = 0; note = a.flatMap(e.wikiNote) }.onAppear { note = a.flatMap(e.wikiNote) }.onChange(of: e.index.notes.count) { note = reader.trail.current.flatMap(e.wikiNote) }
    }
    func trouble(_ p: WikiLookup) -> some View {
        VStack(spacing: 10) { Empty(p.canRetry ? "This article could not be opened" : "Not in the offline library", p.message).frame(maxHeight: 150)
            HStack { Btn("Retry", .main) { reader.retry(e) }; if let t = reader.wanted?.title { Btn("Search for it") { search(t) }; Btn("Get and keep it", .purple) { e.attempt("Kept for offline use.") { if let a = try await e.wiki?.add(t) { await reader.show(a); await e.refreshWiki() } } } } }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    func page(_ a: WikiArticle) -> some View { let hits = WikiText.hits(q, in: reader.blocks)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let n = note { Btn("Open note") { nav.open(note: n, e) } } else { Btn("Save article to Brain", .main) { do { note = try e.saveWiki(a); e.say("Saved in Wikipedia Notes.") } catch { e.say(error.localizedDescription, bad: true) } } }
                if picking { Btn("Save \(picked.isEmpty ? "summary" : "\(picked.count) picked")", .main) { e.attempt("Excerpt saved in Wikipedia Notes.") { try e.saveWikiExcerpt(a, picked.sorted().map { WikiText.plain(reader.blocks[$0]) }) }; picking = false; picked = [] }; Btn("Cancel") { picking = false; picked = [] } } else { Btn("Save excerpt\u{2026}") { picking = true } }
                Btn("Ask about it", .purple) { nav.askAbout = a; nav.askSeed = "What are the main points of \u{201C}\(a.title)\u{201D}?"; nav.tab = .assistant }
                Spacer(minLength: 0)
            }.padding(8); Rule()
            if picking { Small("Click the paragraphs to keep. With none picked, the summary is saved.", C.sub).frame(maxWidth: .infinity, alignment: .leading).padding(8); Rule() }
            if finding { HStack { Field("Find in this article", $q) { step(1, hits) }; Small(q.trimmed.isEmpty ? "" : hits.isEmpty ? "None" : "\(min(at, hits.count - 1) + 1) of \(hits.count)", C.sub); Btn("Previous") { step(-1, hits) }; Btn("Next") { step(1, hits) } }.padding(8); Rule() }
            ScrollViewReader { sv in ScrollView { LazyVStack(alignment: .leading, spacing: 8) {
                if !startsWithTitle(a) { Text(a.title).font(.ui(20, .semibold)).foregroundStyle(C.text) }
                ForEach(reader.blocks.indices, id: \.self) { i in row(i, current: !hits.isEmpty && hits[min(at, hits.count - 1)] == i).id(i) }
                Rule(); RichText(s: WikiText.attribution(a), size: 11, color: C.faint).padding(.bottom, 14)
            }.padding(14).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity) }.id(a.id)
                .onChange(of: at) { go(sv, hits) }.onChange(of: q) { at = 0; go(sv, WikiText.hits(q, in: reader.blocks)) } }
        }.environment(\.findMark, finding ? q : "")
    }
    func startsWithTitle(_ a: WikiArticle) -> Bool { if case .heading(1, _)? = reader.blocks.first { return true }; return false }
    func go(_ sv: ScrollViewProxy, _ h: [Int]) { if !h.isEmpty { sv.scrollTo(h[min(at, h.count - 1)], anchor: .center) } }
    func step(_ n: Int, _ h: [Int]) { guard !h.isEmpty else { return }; at = (min(at, h.count - 1) + n + h.count) % h.count }
    @ViewBuilder func row(_ i: Int, current: Bool) -> some View {
        let b = reader.blocks[i], body = NoteBody(path: "", text: "", ready: [b], article: { reader.open(WikiArticle(title: $0, url: "", abstract: "", text: ""), e, strict: true) })
        if picking, !WikiText.plain(b).isEmpty { Button { if picked.remove(i) == nil { picked.insert(i) } } label: { HStack(alignment: .firstTextBaseline, spacing: 8) { Image(systemName: picked.contains(i) ? "checkmark.square.fill" : "square").font(.ui(12)).foregroundStyle(picked.contains(i) ? C.blue : C.faint); body.allowsHitTesting(false) }.contentShape(Rectangle()) }.buttonStyle(.plain).background(picked.contains(i) ? C.selected : .clear) }
        else { body.background(current ? C.amber.opacity(0.08) : .clear) }
    }
}
