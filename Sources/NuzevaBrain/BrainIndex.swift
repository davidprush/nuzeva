import Foundation
import NuzevaCore
import NuzevaStore

/// Every note in memory, with links resolved both ways. Rebuilt off the main thread, reusing notes that did not change.
public struct BrainIndex: Sendable {
    public private(set) var notes: [String: Note] = [:]
    public private(set) var files: [String: FileStamp] = [:]
    public private(set) var outgoing: [String: [String]] = [:]
    public private(set) var incoming: [String: [String]] = [:]
    public private(set) var missing: [String: [String]] = [:]
    private var names: [String: String] = [:]

    public init() {}
    public init(vault: Vault, files: [String: FileStamp], previous: BrainIndex? = nil) {
        self.files = files
        for (rel, s) in files where VaultRules.isNote(rel) {
            if let old = previous?.notes[rel], old.sha == s.sha { notes[rel] = old }
            else if s.size < 8_000_000, let d = try? vault.read(rel) { notes[rel] = Note(path: rel, text: String(decoding: d, as: UTF8.self), sha: s.sha, modified: s.modified) }
        }
        link()
    }
    /// For tests and the example graph.
    public init(notes list: [Note]) { for n in list { notes[n.path] = n }; link() }

    private mutating func link() {
        // Short paths win when two notes share a name, as in Obsidian.
        for n in notes.values.sorted(by: { ($0.path.count, $0.path) > ($1.path.count, $1.path) }) { for a in n.aliases { names[a.lowercased()] = n.path } }
        for n in notes.values.sorted(by: { ($0.path.count, $0.path) > ($1.path.count, $1.path) }) { names[n.title.lowercased()] = n.path }
        for n in notes.values.sorted(by: { ($0.path.count, $0.path) > ($1.path.count, $1.path) }) { names[((n.path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()] = n.path; names[n.path.lowercased()] = n.path; names[(n.path as NSString).deletingPathExtension.lowercased()] = n.path }
        for n in notes.values {
            var seen: Set<String> = []
            for t in n.links + n.embeds {
                if let p = resolve(t, from: n.path) { if p != n.path, seen.insert(p).inserted { outgoing[n.path, default: []].append(p); incoming[p, default: []].append(n.path) } }
                else if !t.contains(".") || t.hasSuffix(".md") { missing[t, default: []].append(n.path) }
            }
        }
        for k in incoming.keys { incoming[k]!.sort() }
    }
    public func resolve(_ target: String, from: String? = nil) -> String? {
        let t = target.components(separatedBy: CharacterSet(charactersIn: "#^")).first!.trimmed.precomposedStringWithCanonicalMapping.lowercased()
        if let p = names[t] { return p }
        if let from, t.hasSuffix(".md") { return names[((from as NSString).deletingLastPathComponent as NSString).appendingPathComponent(t).lowercased()] }
        return nil
    }
    public func attachment(_ target: String) -> String? {
        let t = target.components(separatedBy: "|").first!.trimmed.lowercased()
        return files.keys.filter { !VaultRules.isNote($0) && ($0.lowercased() == t || ($0 as NSString).lastPathComponent.lowercased() == (t as NSString).lastPathComponent) }.min { $0.count < $1.count }
    }
    /// Secret notes stay out of every list until the user unlocks them.
    public func visible(unlocked: Bool) -> [Note] { notes.values.filter { unlocked || $0.privacy != .secret }.sorted { $0.updated > $1.updated } }
    public func tags(unlocked: Bool = false) -> [(tag: String, count: Int)] {
        var c: [String: Int] = [:]
        for n in visible(unlocked: unlocked) where !n.isTranscript { for t in n.tags { c[t, default: 0] += 1 } }
        return c.map { ($0.key, $0.value) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }
    }
    public var linkCount: Int { outgoing.values.reduce(0) { $0 + $1.count } }
    public func neighbours(_ path: String) -> [String] { Array(Set((outgoing[path] ?? []) + (incoming[path] ?? []))).sorted() }
}
