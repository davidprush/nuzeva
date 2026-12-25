import Foundation
import NuzevaCore
import NuzevaBrain

public struct WikiArticle: Sendable, Identifiable, Equatable, Hashable {
    public var id: String { url.isEmpty ? title : url }
    public var title: String, url: String, abstract: String, text: String
    /// The row in the library that answered. Rows of Nuzeva's own small file are negative, rows of the adopted file positive.
    public var rowid: Int64?
    /// True when the Primary's library answered, so its row number means nothing here.
    public var fromPrimary: Bool
    public init(title: String, url: String, abstract: String, text: String, rowid: Int64? = nil, fromPrimary: Bool = false) { self.title = title; self.url = url; self.abstract = abstract; self.text = text; self.rowid = rowid; self.fromPrimary = fromPrimary }
}

/// What one Mac's library holds. Sent by the Primary for wiki.status.
public struct WikiStatus: Codable, Sendable, Equatable {
    /// Articles in the adopted library and in Nuzeva's own small file.
    public var adopted: Int, own: Int, available: Bool, problem: String?
    public var count: Int { adopted + own }
    public init(adopted: Int = 0, own: Int = 0, available: Bool = false, problem: String? = nil) { self.adopted = adopted; self.own = own; self.available = available; self.problem = problem }
}

/// The answer to "open this article". Every case has something to show, so a failure is never silent.
public enum WikiLookup: Sendable, Equatable {
    case found(WikiArticle), notFound(String), primaryUnavailable(String), noLibrary(String), failed(String)
    public var article: WikiArticle? { if case .found(let a) = self { return a }; return nil }
    public var message: String { switch self { case .found: return ""; case .notFound(let s), .primaryUnavailable(let s), .noLibrary(let s), .failed(let s): return s } }
    /// Only a missing article is final. Everything else may work on the next try.
    public var canRetry: Bool { switch self { case .found, .notFound: return false; default: return true } }
}
public struct WikiSearchResult: Sendable, Equatable { public var hits: [WikiArticle], problem: String?; public init(hits: [WikiArticle] = [], problem: String? = nil) { self.hits = hits; self.problem = problem } }

/// The wiki.* messages between Macs. The replies keep the shapes older versions read, and add their new fields beside them.
public enum WikiWire {
    public static let missing = "The Primary does not have that article."
    public static let empty = "The Primary has no Wikipedia library."
    public static func hits(_ l: [WikiArticle]) throws -> (args: JSON, body: Data) {
        (.object(["rowids": .array(l.map { $0.rowid.map { .number(Double($0)) } ?? .null })]), try Coding.encoder.encode(l.map { [$0.title, $0.url, $0.abstract] }))
    }
    public static func hits(_ args: JSON, _ body: Data) throws -> [WikiArticle] {
        guard let x = try? Coding.decoder.decode([[String]].self, from: body) else { throw NuzevaError("The Primary's search answer could not be read.") }
        return x.enumerated().compactMap { i, a in a.count >= 3 ? WikiArticle(title: a[0], url: a[1], abstract: a[2], text: "", rowid: args["rowids"]?[i]?.int.map(Int64.init), fromPrimary: true) : nil }
    }
    public static func article(_ a: WikiArticle) throws -> (args: JSON, body: Data) { (.object(["rowid": a.rowid.map { .number(Double($0)) } ?? .null]), try Coding.encoder.encode([a.title, a.url, a.abstract, a.text])) }
    public static func article(_ args: JSON, _ body: Data) throws -> WikiArticle {
        guard let a = try? Coding.decoder.decode([String].self, from: body), a.count >= 4 else { throw NuzevaError("The Primary's article could not be read.") }
        return WikiArticle(title: a[0], url: a[1], abstract: a[2], text: a[3], rowid: args["rowid"]?.int.map(Int64.init), fromPrimary: true)
    }
}

/// The offline Wikipedia library: an adopted file (always read-only) and Nuzeva's own small file for articles you add.
public final class WikiLibrary: @unchecked Sendable {
    private let adopted: SQLite?, own: SQLite?
    public let adoptedPath: String?
    /// Why the adopted library cannot be used, when one is expected.
    public let problem: String?

    /// expected: this Mac has adopted a library, even if its place cannot be reached now.
    public init(adopted url: URL?, own file: URL?, expected: Bool = false) {
        var db: SQLite?, why: String?
        if let url {
            if FileManager.default.fileExists(atPath: url.path) {
                do { let d = try SQLite(url, readOnly: true); _ = try d.run("SELECT rowid FROM articles LIMIT 1"); db = d } catch { why = "The Wikipedia library on this Mac could not be opened. \((error as? NuzevaError)?.message ?? error.localizedDescription)" }
            } else { why = "The Wikipedia library is not where it was adopted. Check that its drive is connected." }
        } else if expected { why = "The Wikipedia library is not where it was adopted. Check that its drive is connected." }
        adopted = db; adoptedPath = db == nil ? nil : url?.path; problem = why
        own = file.flatMap { try? SQLite($0) }
        _ = try? own?.run("CREATE TABLE IF NOT EXISTS articles(rowid INTEGER PRIMARY KEY, wid INTEGER, title TEXT UNIQUE, url TEXT, abstract TEXT, text TEXT)"); _ = try? own?.run("CREATE VIRTUAL TABLE IF NOT EXISTS wiki_fts USING fts5(title, abstract, text)")
    }

    // MARK: Status
    /// The library's own count (meta, key "articles") when it has one. Counting millions of rows is the fallback.
    public func status() -> WikiStatus {
        var s = WikiStatus(problem: problem)
        if let adopted {
            if let n = (try? adopted.run("SELECT value FROM meta WHERE key = 'articles'"))?.first?.int("value"), n > 0 { s.adopted = n }
            else { do { s.adopted = try adopted.run("SELECT count(*) n FROM articles").first?.int("n") ?? 0 } catch { s.problem = "The Wikipedia library could not be counted. \((error as? NuzevaError)?.message ?? error.localizedDescription)" } }
        }
        s.own = (try? own?.run("SELECT count(*) n FROM articles").first?.int("n")) ?? 0
        s.available = s.count > 0; return s
    }
    public func count() -> Int { status().count }

    // MARK: Search
    public func search(_ q: String, limit: Int = 12) -> [WikiArticle] { find(q, limit: limit).hits }
    public func find(_ q: String, limit: Int = 12) -> WikiSearchResult {
        let t = SearchIndex.terms(q); guard !t.isEmpty else { return WikiSearchResult(problem: problem) }; var r = WikiSearchResult(problem: problem)
        // The article with exactly this name comes first, however the words rank.
        for (db, sign) in both { if let x = try? db.run(Self.titleQuery, [.text(q.trimmed)]).first { var a = Self.make(x, sign, text: true); a.text = ""; if !r.hits.contains(where: { $0.title == a.title }) { r.hits.append(a) } } }
        for (db, sign) in both {
            for m in [t.map { "\"\($0)\"" }.joined(separator: " "), t.map { "\"\($0)\"" }.joined(separator: " OR ")] where r.hits.count < limit {
                do {
                    for x in try db.run("SELECT a.rowid AS rowid, a.title AS title, a.url AS url, a.abstract AS abstract FROM wiki_fts JOIN articles a ON a.rowid = wiki_fts.rowid WHERE wiki_fts MATCH ? ORDER BY bm25(wiki_fts, 10.0, 4.0, 1.0) LIMIT ?", [.text(m), .int(Int64(limit))]) {
                        let a = Self.make(x, sign, text: false); if !r.hits.contains(where: { $0.title == a.title }) { r.hits.append(a) }
                    }
                } catch { r.problem = "The Wikipedia library could not be searched. \((error as? NuzevaError)?.message ?? error.localizedDescription)" }
            }
        }
        r.hits = Array(r.hits.prefix(limit)); return r
    }

    // MARK: One article
    static let columns = "rowid, title, url, abstract, text"
    /// Exact title first, then the same title in other letter case. The library's only title index ignores letter case, so a plain
    /// "title = ?" cannot use it and reads every article. With millions of them that took longer than another Mac waits.
    public static let titleQuery = "SELECT \(columns) FROM articles WHERE title = ?1 COLLATE NOCASE ORDER BY (title = ?1) DESC LIMIT 1"
    /// Looks up by row, then exact title, then letter case, then (unless strict) the best title match.
    public func lookup(_ title: String, rowid: Int64? = nil, strict: Bool = false) throws -> WikiArticle? {
        let t = title.trimmed
        if let rowid, rowid != 0, let db = rowid < 0 ? own : adopted, let r = try db.run("SELECT \(Self.columns) FROM articles WHERE rowid = ? LIMIT 1", [.int(abs(rowid))]).first {
            // A row number from another copy of the library may name another article. The title settles it.
            let a = Self.make(r, rowid < 0 ? -1 : 1, text: true); if t.isEmpty || a.title.compare(t, options: .caseInsensitive) == .orderedSame { return a }
        }
        guard !t.isEmpty else { return nil }
        for (db, sign) in both { if let r = try db.run(Self.titleQuery, [.text(t)]).first { return Self.make(r, sign, text: true) } }
        let words = SearchIndex.terms(t); guard !strict, !words.isEmpty else { return nil }
        let m = "title : (" + words.map { "\"\($0)\"" }.joined(separator: " ") + ")"
        for (db, sign) in both {
            if let r = try db.run("SELECT a.rowid AS rowid, a.title AS title, a.url AS url, a.abstract AS abstract, a.text AS text FROM wiki_fts JOIN articles a ON a.rowid = wiki_fts.rowid WHERE wiki_fts MATCH ? ORDER BY bm25(wiki_fts, 10.0, 4.0, 1.0) LIMIT 1", [.text(m)]).first { return Self.make(r, sign, text: true) }
        }
        return nil
    }
    private var both: [(SQLite, Int64)] { [own.map { ($0, -1) }, adopted.map { ($0, 1) }].compactMap { $0 } }
    private static func make(_ r: SQLite.Row, _ sign: Int64, text: Bool) -> WikiArticle { WikiArticle(title: r.text("title"), url: r.text("url"), abstract: r.text("abstract"), text: text ? r.text("text") : "", rowid: Int64(r.int("rowid")) * sign) }

    /// Fetches one article from Wikipedia and keeps it for offline use.
    public func add(_ title: String, http: HTTPFetching = HTTPClient.shared) async throws -> WikiArticle {
        guard let own else { throw NuzevaError("The library file cannot be written.") }
        let t = title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? title
        let j = try JSON.parse(try await http.get("https://en.wikipedia.org/w/api.php?action=query&format=json&formatversion=2&redirects=1&prop=extracts%7Cinfo&explaintext=1&inprop=url&titles=\(t)", headers: [:]))["query"]?["pages"]?[0]
        guard let j, let text = j["extract"]?.string, !text.isEmpty else { throw NuzevaError("Wikipedia has no article called \(title).") }
        let a = WikiArticle(title: j["title"]?.string ?? title, url: j["fullurl"]?.string ?? "https://en.wikipedia.org/wiki/\(t)", abstract: text.components(separatedBy: "\n").first?.clipped(600) ?? "", text: text)
        if let have = try lookup(a.title, strict: true) { return have }
        try own.transaction {
            _ = try own.run("INSERT INTO articles(wid, title, url, abstract, text) VALUES(?,?,?,?,?)", [.int(Int64(j["pageid"]?.int ?? 0)), .text(a.title), .text(a.url), .text(a.abstract), .text(a.text)])
            _ = try own.run("INSERT INTO wiki_fts(rowid, title, abstract, text) SELECT rowid, title, abstract, text FROM articles WHERE title = ?", [.text(a.title)])
        }
        return try lookup(a.title, strict: true) ?? a
    }
}

/// What the Library tab says about the encyclopedia: the articles here, and the Primary's when this Mac is a client.
public struct WikiShown: Sendable, Equatable {
    public var local = WikiStatus(), primary: WikiStatus?, primaryName = "", primaryProblem: String?, isClient = false, checked = false
    public init() {}
    public var text: String {
        guard checked else { return "checking" }
        func n(_ i: Int) -> String { "\(i.formatted(.number.locale(Locale(identifier: "en_US")))) article\(i == 1 ? "" : "s")" }
        if isClient {
            if local.adopted > 0 { return "\(n(local.count)), local copy" }
            if let p = primary, p.count > 0 { return "\(n(p.count)) on \(primaryName)" + (local.own > 0 ? ", \(local.own) kept here" : "") }
            if local.own > 0 { return "\(n(local.own)) kept here" }
            if primaryProblem != nil { return "\(primaryName.isEmpty ? "Primary" : primaryName) not answering" }
            return "no library"
        }
        return local.count > 0 ? n(local.count) : local.problem != nil ? "not available" : "no library"
    }
    /// A line for the panel when something is wrong, or nil.
    public var hint: String? {
        if let p = local.problem { return p }
        if isClient, local.adopted == 0 {
            if let p = primaryProblem { return p }
            if let p = primary?.problem { return "\(primaryName): \(p)" }
            if primary?.count == 0 { return "\(primaryName) has no Wikipedia library. Adopt one there, or get single articles here." }
        }
        return !isClient && local.count == 0 && checked ? "No Wikipedia library is adopted. You can adopt one in Settings, or get single articles here." : nil
    }
}

/// Where the reader has been. Back from the first article leaves the encyclopedia.
public struct WikiTrail: Sendable, Equatable {
    public private(set) var current: WikiArticle?, earlier: [WikiArticle] = []
    public init() {}
    public mutating func open(_ a: WikiArticle) { if let c = current { if c.id == a.id { current = a; return }; earlier.append(c); if earlier.count > 60 { earlier.removeFirst() } }; current = a }
    /// Returns false when there is nothing earlier.
    @discardableResult public mutating func back() -> Bool { current = earlier.popLast(); return current != nil }
    public mutating func clear() { current = nil; earlier = [] }
}
