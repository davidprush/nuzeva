import Foundation
import Accelerate
import NuzevaCore
import NuzevaStore

public struct SearchHit: Sendable, Identifiable, Equatable, Codable {
    public var id: String { path }
    public var path: String, title: String, snippet: String, score: Double, byMeaning: Bool
    public init(path: String, title: String, snippet: String, score: Double, byMeaning: Bool) { self.path = path; self.title = title; self.snippet = snippet; self.score = score; self.byMeaning = byMeaning }
}

/// Word search plus saved meaning vectors. Lives on this Mac only and can be rebuilt at any time. Secret notes never enter it.
public final class SearchIndex: @unchecked Sendable {
    private let db: SQLite
    private let lock = NSLock()
    private var vectors: [String: [Float]] = [:]
    /// Vectors saved by an earlier run, for the graph only. Reading them starts no model and does not change how search works.
    private var saved: [String: [Float]] = [:], pairs: (key: [Int], list: [(String, String, Float)])?, round = 0
    private var model = ""
    public var vectorModel: String { lock.withLock { model } }

    public init(_ url: URL) throws {
        db = try SQLite(url)
        try db.run("PRAGMA journal_mode=WAL")
        try db.run("CREATE TABLE IF NOT EXISTS seen(path TEXT PRIMARY KEY, sha TEXT NOT NULL)")
        try db.run("CREATE VIRTUAL TABLE IF NOT EXISTS notes USING fts5(path UNINDEXED, title, tags, body, tokenize='porter unicode61')")
        try db.run("CREATE TABLE IF NOT EXISTS vec(path TEXT, sha TEXT, model TEXT, v BLOB, PRIMARY KEY(path, model))")
    }

    public func update(_ index: BrainIndex) throws {
        let have = Dictionary(uniqueKeysWithValues: try db.run("SELECT path, sha FROM seen").map { ($0.text("path"), $0.text("sha")) })
        let want = index.notes.filter { $0.value.privacy != .secret }
        try db.transaction {
            for p in have.keys where want[p] == nil { try drop(p) }
            for (p, n) in want where have[p] != n.sha {
                try db.run("DELETE FROM notes WHERE path=?", [.text(p)])
                try db.run("INSERT INTO notes(path,title,tags,body) VALUES(?,?,?,?)", [.text(p), .text(n.title), .text(n.tags.joined(separator: " ")), .text(n.body)])
                try db.run("INSERT OR REPLACE INTO seen VALUES(?,?)", [.text(p), .text(n.sha)])
            }
        }
        lock.withLock { for p in vectors.keys where want[p] == nil { vectors[p] = nil }; for p in saved.keys where want[p] == nil { saved[p] = nil; round += 1 } }
    }
    private func drop(_ p: String) throws { for t in ["notes", "seen", "vec"] { try db.run("DELETE FROM \(t) WHERE path=?", [.text(p)]) } }
    public func count() -> Int { (try? db.run("SELECT count(*) n FROM seen").first?.int("n")) ?? 0 }

    static let common: Set<String> = Set("a an and are as at be by can did do does for from how i in is it me my of on or so that the this to was were what when where which who why will with you your about tell not has have had would could should".split(separator: " ").map(String.init))
    public static func terms(_ q: String) -> [String] {
        let all = q.lowercased().matches(#"[\p{L}\p{N}]+"#).map { $0[0] }
        let key = all.filter { !common.contains($0) }
        return key.isEmpty ? all : key
    }
    public func words(_ q: String, limit: Int = 30) -> [SearchHit] {
        let t = Self.terms(q)
        guard !t.isEmpty else { return [] }
        func go(_ join: String) -> [SearchHit] {
            let m = t.enumerated().map { "\"\($1)\"" + ($0 == t.count - 1 ? "*" : "") }.joined(separator: join)
            let rows = (try? db.run("SELECT path, title, snippet(notes,3,'','','…',16) s, bm25(notes,0,10,5,1) r FROM notes WHERE notes MATCH ? ORDER BY r LIMIT ?", [.text(m), .int(Int64(limit))])) ?? []
            return rows.map { SearchHit(path: $0.text("path"), title: $0.text("title"), snippet: Markdown.plain($0.text("s")), score: -$0.real("r"), byMeaning: false) }
        }
        let strict = go(" AND ")
        if strict.count >= 5 || t.count == 1 { return strict }
        let have = Set(strict.map(\.path))
        return strict + go(" OR ").filter { !have.contains($0.path) }.prefix(limit - strict.count)
    }

    // Meaning vectors
    private func stored(_ model: String) -> [String: [Float]] {
        let rows = (try? db.run("SELECT v.path p, v.v v FROM vec v JOIN seen s ON s.path=v.path AND s.sha=v.sha WHERE v.model=?", [.text(model)])) ?? []
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.text("p"), $0.blob("v").withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }) })
    }
    public func loadVectors(model: String) { let map = stored(model); lock.withLock { vectors = map; self.model = model; round += 1 } }
    /// Gets the graph's suggestions ready away from the main thread.
    public func prepareGraph(_ index: BrainIndex, model: String) {
        if !model.isEmpty, lock.withLock({ vectors.isEmpty }) { let map = stored(model); lock.withLock { if map != saved { saved = map; round += 1 } } }
        _ = graphPairs(index)
    }
    /// The same as suggestedPairs, also from saved vectors, and worked out once for each state of the Brain.
    public func graphPairs(_ index: BrainIndex) -> [(String, String, Float)] {
        let (v, key, have) = lock.withLock { () -> ([String: [Float]], [Int], [(String, String, Float)]?) in let k = [round, vectors.count, index.notes.count, index.linkCount]; return (vectors.isEmpty ? saved : vectors, k, pairs?.key == k ? pairs?.list : nil) }
        if let have { return have }; let l = Self.close(v, index, 0.6, 60); lock.withLock { pairs = (key, l) }; return l
    }
    public func graphVector(_ path: String) -> [Float]? { lock.withLock { vectors[path] ?? (vectors.isEmpty ? saved[path] : nil) } }
    public func needingVectors(_ index: BrainIndex, model: String) -> [Note] {
        let have = Dictionary(uniqueKeysWithValues: ((try? db.run("SELECT path, sha FROM vec WHERE model=?", [.text(model)])) ?? []).map { ($0.text("path"), $0.text("sha")) })
        return index.notes.values.filter { $0.privacy != .secret && have[$0.path] != $0.sha && !$0.body.trimmed.isEmpty }.sorted { $0.updated > $1.updated }
    }
    public func store(_ list: [(note: Note, vector: [Float])], model: String) throws {
        try db.transaction { for (n, v) in list { try db.run("INSERT OR REPLACE INTO vec VALUES(?,?,?,?)", [.text(n.path), .text(n.sha), .text(model), .blob(v.withUnsafeBytes { Data($0) })]) } }
        lock.withLock { round += 1; if self.model != model { vectors = [:]; self.model = model }; for (n, v) in list { vectors[n.path] = v } }
    }
    public var vectorCount: Int { lock.withLock { vectors.count } }
    static func dot(_ a: [Float], _ b: [Float]) -> Float { a.count == b.count && !a.isEmpty ? vDSP.dot(a, b) : 0 }
    public func nearest(_ v: [Float], limit: Int, minimum: Float = 0.25, skip: Set<String> = []) -> [(path: String, score: Float)] {
        Self.near(lock.withLock { vectors }, v, limit, minimum, skip)
    }
    public func graphNearest(_ v: [Float], limit: Int, minimum: Float, skip: Set<String>) -> [(path: String, score: Float)] { Self.near(lock.withLock { vectors.isEmpty ? saved : vectors }, v, limit, minimum, skip) }
    private static func near(_ l: [String: [Float]], _ v: [Float], _ limit: Int, _ minimum: Float, _ skip: Set<String>) -> [(path: String, score: Float)] {
        l.compactMap { p, x in let s = Self.dot(v, x); return s >= minimum && !skip.contains(p) ? (p, s) : nil }.sorted { $0.1 > $1.1 }.prefix(limit).map { ($0.0, $0.1) }
    }
    public func vector(_ path: String) -> [Float]? { lock.withLock { vectors[path] } }
    /// Close pairs that are not linked yet, best first.
    public func suggestedPairs(_ index: BrainIndex, minimum: Float = 0.6, limit: Int = 60) -> [(String, String, Float)] {
        Self.close(lock.withLock { vectors }, index, minimum, limit)
    }
    private static func close(_ all: [String: [Float]], _ index: BrainIndex, _ minimum: Float, _ limit: Int) -> [(String, String, Float)] {
        let v = all.filter { index.notes[$0.key]?.isTranscript == false }
        let keys = v.keys.sorted().prefix(3000).map { $0 }
        var out: [(String, String, Float)] = []
        for i in keys.indices { let linked = Set(index.neighbours(keys[i])); for j in keys.indices where j > i { let s = Self.dot(v[keys[i]]!, v[keys[j]]!); if s >= minimum, !linked.contains(keys[j]) { out.append((keys[i], keys[j], s)) } } }
        return Array(out.sorted { ($0.2, $1.0, $1.1) > ($1.2, $0.0, $0.1) }.prefix(limit))
    }
    /// Blends both lists by rank, so neither scale matters.
    public func blend(_ q: String, vector: [Float]?, index: BrainIndex, limit: Int = 20) -> [SearchHit] {
        let w = words(q, limit: 40)
        guard let vector else { return Array(w.prefix(limit)) }
        var score: [String: Double] = [:], hit: [String: SearchHit] = [:]
        for (i, h) in w.enumerated() { score[h.path, default: 0] += 1 / Double(30 + i); hit[h.path] = h }
        for (i, n) in nearest(vector, limit: 40).enumerated() {
            score[n.path, default: 0] += 1 / Double(30 + i)
            if hit[n.path] == nil, let note = index.notes[n.path] { hit[n.path] = SearchHit(path: n.path, title: note.title, snippet: note.excerpt, score: Double(n.score), byMeaning: true) }
        }
        return score.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).compactMap { hit[$0.key] }
    }
}
