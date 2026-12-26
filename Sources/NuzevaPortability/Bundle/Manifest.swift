import Foundation
import NuzevaCore
import NuzevaStore

/// manifest.json inside a bundle. Keys a later version adds are ignored here.
public struct Manifest: Codable, Sendable, Equatable {
    public struct App: Codable, Sendable, Equatable { public var name: String, version: String, build: String }
    public struct From: Codable, Sendable, Equatable { public var role: String }
    public struct Scope: Codable, Sendable, Equatable { public var settings: Bool, deskKinds: [String], notes: Bool, secretNotes: Bool, attachments: Bool, noteHistory: Bool, wikiOwnArticles: Bool, tombstones: Bool }
    public struct Counts: Codable, Sendable, Equatable { public var deskRecords = 0, notes = 0, attachments = 0, wikiArticles = 0, secretNotesExcluded = 0, recordsWithheld = 0; public init() {} }
    /// "updated" is the note's own date from its header, "modified" the file's. Both in seconds since 1970.
    public struct File: Codable, Sendable, Equatable { public var path: String, bytes: Int64, sha256: String, updated: Double?, modified: Double? }
    public static let format = "nuzeva-bundle", schema = 1, name = "manifest.json"
    public var format: String, schemaVersion: Int, app: App, createdAt: String, exportedFrom: From, scope: Scope, counts: Counts, files: [File], contentSHA256: String, excluded: [String]

    static func content(_ files: [File]) -> String { Hash.sha256(Data(files.map { "\($0.sha256)  \($0.path)" }.sorted().joined(separator: "\n").utf8)) }
    /// UTC, so a bundle does not tell the time zone of the Mac that made it.
    static func utc(_ d: Date) -> String { let f = ISO8601DateFormatter(); f.timeZone = TimeZone(identifier: "UTC"); return f.string(from: d) }
    public var created: Date? { Clock.date(createdAt) }
}

/// Ordered steps from older bundle layouts to the current one. Version 1 is the first, so there are none yet.
enum SchemaMigrator {
    static let steps: [Int: (inout Manifest) throws -> Void] = [:]
    static func check(_ found: Int) throws {
        guard found <= Manifest.schema else { throw NuzevaError("This bundle was made by a newer Nuzeva. Update Nuzeva and try again.") }
        guard found >= 1 else { throw ZipReader.damaged }
    }
    static func migrate(_ m: inout Manifest) throws { while m.schemaVersion < Manifest.schema { guard let s = steps[m.schemaVersion] else { throw ZipReader.damaged }; try s(&m); m.schemaVersion += 1 } }
}

/// One added Wikipedia article.
public struct PortableArticle: Codable, Sendable, Equatable { public var wid: Int64, title: String, url: String, abstract: String, text: String }
/// One earlier version of a note. The text is in history/objects under its hash.
struct PortableVersion: Codable, Sendable, Equatable { var path: String, sha: String, at: Date }

/// A checked bundle, unpacked in a private temporary folder that goes away with this object.
public final class OpenBundle: @unchecked Sendable {
    public let name: String, manifest: Manifest
    let root: URL, files: [String: Manifest.File]
    /// Places in the bundle this version does not know. They are skipped and named in the preview.
    let unknown: [String]

    /// Checks everything before a number is shown: format, version, names, sizes, every hash, and nothing unlisted.
    public init(_ url: URL, limits: BundleLimits = BundleLimits()) throws {
        let fm = FileManager.default, zip = try ZipReader(url, limits: limits)
        guard let m = zip.entries.first(where: { $0.name == Manifest.name }) else { throw ZipReader.notBundle }
        guard m.size <= limits.manifestBytes else { throw ZipReader.tooBig }
        let raw = try zip.data(m)
        guard let j = try? JSON.parse(raw), j["format"]?.string == Manifest.format else { throw ZipReader.notBundle }
        guard let v = j["schemaVersion"]?.double, v == v.rounded(), abs(v) < 1e6 else { throw ZipReader.damaged }
        try SchemaMigrator.check(Int(v))
        guard var man = try? Coding.decoder.decode(Manifest.self, from: raw) else { throw ZipReader.damaged }
        try SchemaMigrator.migrate(&man)
        let listed = Dictionary(man.files.map { ($0.path, $0) }) { a, _ in a }
        guard listed.count == man.files.count, Set(zip.entries.map(\.name)).subtracting([Manifest.name]) == Set(listed.keys), Manifest.content(man.files) == man.contentSHA256 else { throw ZipReader.damaged }
        for e in zip.entries where e.name != Manifest.name { guard listed[e.name]!.bytes == e.size else { throw ZipReader.damaged } }
        for p in listed.keys where p.hasPrefix("vault/") { guard VaultRules.safe(String(p.dropFirst(6))) else { throw ZipReader.unsafe } }
        let dir = fm.temporaryDirectory.appendingPathComponent("nuzeva-import-\(UUID().uuidString)", isDirectory: true)
        let need = zip.entries.reduce(Int64(100_000_000)) { $0 + $1.size }
        if let free = VolumeInfo.of(fm.temporaryDirectory)?.free, free < need { throw NuzevaError("There is not enough room for this import and its backup.") }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do { for e in zip.entries where e.name != Manifest.name { guard try zip.extract(e, to: dir.appendingPathComponent(e.name)) == listed[e.name]!.sha256 else { throw ZipReader.damaged } } } catch { try? fm.removeItem(at: dir); throw error }
        name = url.lastPathComponent; manifest = man; files = listed; root = dir
        unknown = listed.keys.filter { p in !(p.hasPrefix("vault/") || p.hasPrefix("history/") || ["settings/appearance.json", "settings/local.json", "library/wiki-own.json"].contains(p) || p.range(of: #"^desk/[a-z][a-z0-9-]{0,40}\.json$"#, options: .regularExpression) != nil) }.sorted()
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    /// Reads a file again and checks it again, so nothing that changed since the preview is imported.
    func data(_ path: String) throws -> Data {
        guard let f = files[path], let d = try? Data(contentsOf: root.appendingPathComponent(path)), Hash.sha256(d) == f.sha256 else { throw ZipReader.damaged }; return d
    }
    func load<T: Decodable>(_ type: T.Type, _ path: String) throws -> T? { guard files[path] != nil else { return nil }; guard let v = try? Coding.decoder.decode(type, from: try data(path)) else { throw ZipReader.damaged }; return v }
    /// Records of one kind. A record of another kind, or one without an id, means the file was not written by Nuzeva.
    func records(_ kind: String, now: Date = Date()) throws -> [DeskRecord] {
        let l = try load([DeskRecord].self, "desk/\(kind).json") ?? []; var seen: Set<String> = []
        for r in l { guard r.kind == kind, !r.id.isEmpty, r.id.utf8.count <= 4000, seen.insert(r.id).inserted, r.updated.timeIntervalSince1970.isFinite else { throw ZipReader.damaged }; if !r.deleted { guard case .object = r.body else { throw ZipReader.damaged } } }
        // A date in the future would win every later edit, so it counts as now.
        return l.map { var r = $0; r.updated = min(r.updated, now); return r }
    }
    var deskKinds: [String] { files.keys.filter { $0.hasPrefix("desk/") && $0.hasSuffix(".json") }.map { String($0.dropFirst(5).dropLast(5)) }.sorted() }
    var vaultPaths: [String] { files.keys.filter { $0.hasPrefix("vault/") }.map { String($0.dropFirst(6)) }.sorted() }
}
