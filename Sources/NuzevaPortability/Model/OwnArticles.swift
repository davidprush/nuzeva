import Foundation
import NuzevaCore
import NuzevaBrain

/// The small file of Wikipedia articles you added yourself (wiki-own.sqlite). The adopted library is never touched.
enum OwnArticles {
    private static func open(_ u: URL) throws -> SQLite {
        let db = try SQLite(u)
        try db.run("CREATE TABLE IF NOT EXISTS articles(rowid INTEGER PRIMARY KEY, wid INTEGER, title TEXT UNIQUE, url TEXT, abstract TEXT, text TEXT)"); try db.run("CREATE VIRTUAL TABLE IF NOT EXISTS wiki_fts USING fts5(title, abstract, text)")
        return db
    }
    static func count(_ u: URL) throws -> Int { FileManager.default.fileExists(atPath: u.path) ? try open(u).run("SELECT count(*) n FROM articles").first?.int("n") ?? 0 : 0 }
    static func read(_ u: URL) throws -> [PortableArticle] {
        guard FileManager.default.fileExists(atPath: u.path) else { return [] }
        return try open(u).run("SELECT wid, title, url, abstract, text FROM articles ORDER BY title").map { PortableArticle(wid: Int64($0.int("wid")), title: $0.text("title"), url: $0.text("url"), abstract: $0.text("abstract"), text: $0.text("text")) }
    }
    /// Adds articles, after emptying the file when it should hold exactly these.
    static func write(_ l: [PortableArticle], to u: URL, replacing: Bool) throws {
        let db = try open(u)
        try db.transaction {
            if replacing { try db.run("DELETE FROM articles"); try db.run("DELETE FROM wiki_fts") }
            for a in l {
                try db.run("INSERT OR IGNORE INTO articles(wid, title, url, abstract, text) VALUES(?,?,?,?,?)", [.int(a.wid), .text(a.title), .text(a.url), .text(a.abstract), .text(a.text)])
                try db.run("INSERT INTO wiki_fts(rowid, title, abstract, text) SELECT rowid, title, abstract, text FROM articles WHERE title = ? AND rowid NOT IN (SELECT rowid FROM wiki_fts)", [.text(a.title)])
            }
        }
    }
}
