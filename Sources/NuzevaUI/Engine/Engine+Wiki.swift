import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaBrain
import NuzevaLink
import NuzevaLibrary

/// Offline Wikipedia: this Mac's library first, then the Primary's. Library reads never run on the main thread.
extension Engine {
    /// Answers wiki.status, wiki.search and wiki.article for other Macs.
    func answerWiki(_ m: LinkMessage) async throws -> LinkMessage {
        guard let w = wiki else { throw NuzevaError(WikiWire.empty) }; let a = m.args
        return try await Task.detached(priority: .userInitiated) {
            switch m.op {
            case "wiki.status": return LinkMessage("ok", body: try Coding.encoder.encode(w.status()))
            case "wiki.search": let r = w.find(a["q"]?.string ?? ""); if r.hits.isEmpty, let p = r.problem { throw NuzevaError(p) }; let x = try WikiWire.hits(r.hits); return LinkMessage("ok", x.args, body: x.body)
            default:
                guard let f = try w.lookup(a["title"]?.string ?? "", rowid: a["rowid"]?.int.map(Int64.init), strict: a["strict"]?.bool ?? false) else { throw NuzevaError(w.problem ?? (w.status().available ? WikiWire.missing : WikiWire.empty)) }
                let x = try WikiWire.article(f); return LinkMessage("ok", x.args, body: x.body)
            }
        }.value
    }
    public var primaryName: String { fleet?.primary?.info.name ?? "the Primary" }
    private func reason(_ e: Error) -> String { let m = (e as? NuzevaError)?.message ?? "It did not answer."; return "\(primaryName) did not answer. Check that Nuzeva is open there. (\(m))" }

    /// Counts here and, on a client, on the Primary.
    public func refreshWiki() async {
        guard let w = wiki else { return }; var s = WikiShown(); s.isClient = !isPrimary; s.primaryName = primaryName
        s.local = await Task.detached { w.status() }.value
        if s.isClient {
            if !wikiShown.checked { wikiShown = s }
            do {
                guard let l = link else { throw NuzevaError("Not linked.") }
                let r = try await l.askPrimary(LinkMessage("wiki.status"), timeout: 15); s.primary = try Coding.decoder.decode(WikiStatus.self, from: r.body)
            } catch { let m = (error as? NuzevaError)?.message ?? ""; s.primaryProblem = m.contains("older Nuzeva") ? "\(primaryName) runs an older Nuzeva. Update it to see its article count." : m == WikiWire.empty ? "\(primaryName) has no Wikipedia library." : reason(error) }
        }
        s.checked = true; if wiki === w, wikiShown != s { wikiShown = s }
    }

    public func wikiFind(_ q: String) async -> WikiSearchResult {
        let w = wiki; var r = await Task.detached { w?.find(q) ?? WikiSearchResult() }.value
        guard !isPrimary, let l = link else { return r }
        do {
            let a = try await l.askPrimary(LinkMessage("wiki.search", .object(["q": .string(q)])), timeout: 30); r.problem = nil
            for x in try WikiWire.hits(a.args, a.body) where !r.hits.contains(where: { $0.title == x.title }) { r.hits.append(x) }
        } catch { r.problem = [WikiWire.empty].contains((error as? NuzevaError)?.message ?? "") ? r.problem : reason(error) }
        return r
    }
    public func wikiSearch(_ q: String) async -> [WikiArticle] { await wikiFind(q).hits }

    /// Opens an article from here or from the Primary. The answer always says what happened.
    /// strict: for links inside an article, where a similar title would be the wrong page.
    public func wikiOpen(_ a: WikiArticle, strict: Bool = false) async -> WikiLookup {
        let w = wiki, t = a.title, row = a.fromPrimary ? nil : a.rowid
        // Not "try?": a library that cannot be read is said, not hidden.
        func here(_ strict: Bool) async -> Result<WikiArticle?, Error> { await Task.detached(priority: .userInitiated) { Result { try w?.lookup(t, rowid: row, strict: strict) } }.value }
        var problem = w?.problem
        switch await here(isPrimary ? strict : true) { case .success(let x?): return .found(x); case .success: break; case .failure(let e): problem = "The Wikipedia library on this Mac could not be read. \((e as? NuzevaError)?.message ?? e.localizedDescription)" }
        guard !isPrimary else {
            if let problem { return .failed(problem) }
            return wikiShown.checked && wikiShown.local.count == 0 ? .noLibrary("No Wikipedia library is adopted on this Mac.") : .notFound("\u{201C}\(t)\u{201D} is not in the offline library.")
        }
        guard let l = link else { return .primaryUnavailable("This Mac is not linked to a Primary.") }
        var x: [String: JSON] = ["title": .string(t), "strict": .bool(strict)]; if a.fromPrimary, let r = a.rowid { x["rowid"] = .number(Double(r)) }
        do { let r = try await l.askPrimary(LinkMessage("wiki.article", .object(x)), timeout: 30); return .found(try WikiWire.article(r.args, r.body)) }
        catch {
            let m = (error as? NuzevaError)?.message ?? ""
            if m == WikiWire.missing { if !strict, case .success(let y?) = await here(false) { return .found(y) }; return .notFound("\u{201C}\(t)\u{201D} is not in the library on \(primaryName).") }
            if m == WikiWire.empty { return .noLibrary("\(primaryName) has no Wikipedia library, and this Mac has none of its own.") }
            return .primaryUnavailable(m.hasPrefix("The Wikipedia library") ? "\(primaryName): \(m)" : reason(error))
        }
    }

    // MARK: Notes
    /// The note this article was saved as, if it was.
    public func wikiNote(_ a: WikiArticle) -> String? {
        let p = "\(WikiText.folder)/\(VaultRules.fileName(a.title)).md"; if index.notes[p] != nil { return p }
        return index.notes.values.filter { $0.path.hasPrefix(WikiText.folder + "/") && $0.url == a.url && !a.url.isEmpty && !$0.tags.contains("excerpt") }.map(\.path).min()
    }
    /// Saves the whole article once. The second time it returns the note that is already there and changes nothing.
    @discardableResult public func saveWiki(_ a: WikiArticle) throws -> String {
        let s = try need(), p = "\(WikiText.folder)/\(VaultRules.fileName(a.title)).md"; if let have = wikiNote(a) { return have }; if s.vault.exists(p) { return p }
        guard !a.text.trimmed.isEmpty else { throw NuzevaError("This article has no text to save.") }
        return try save(WikiText.note(a), to: p, expected: nil)
    }
    @discardableResult public func saveWikiExcerpt(_ a: WikiArticle, _ parts: [String]) throws -> String { try save(WikiText.excerpt(a, parts), to: try need().vault.newPath(folder: WikiText.folder, title: "\(a.title) (excerpt)"), expected: nil) }
}
