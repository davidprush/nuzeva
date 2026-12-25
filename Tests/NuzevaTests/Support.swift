import XCTest
@_exported import NuzevaCore
@_exported import NuzevaStore
@_exported import NuzevaBrain

let fm = FileManager.default
func tempDir(_ n: String = "t") -> URL { let u = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("nuzeva-tests/\(n)-\(UUID().uuidString.prefix(8))"); try! fm.createDirectory(at: u, withIntermediateDirectories: true); return u }
func put(_ s: String, _ u: URL) { try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! Data(s.utf8).write(to: u) }
func treeHash(_ root: URL) -> [String: String] {
    var o: [String: String] = [:]
    for case let u as URL in fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])! where (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { o[String(u.path.dropFirst(root.path.count + 1))] = try! Hash.file(u) }
    return o
}
func makeStore(_ n: String = "Mac", adopt: URL? = nil) throws -> DataStore { let h = tempDir(n); return try DataStore.create(paths: AppPaths(home: h.appendingPathComponent("home")), dataFolder: h.appendingPathComponent("Nuzeva"), adoptVault: adopt, device: n) }
func waitFor(_ s: Double = 15, _ what: String = "", file: StaticString = #filePath, line: UInt = #line, _ f: () -> Bool) async { let end = Date().addingTimeInterval(s); while Date() < end { if f() { return }; try? await Task.sleep(nanoseconds: 100_000_000) }; XCTFail("timed out: \(what)", file: file, line: line) }

/// A made-up vault with the awkward things a real one has.
func sampleVault() -> URL {
    let v = tempDir("vault")
    put("---\nid: 01AAA\ntitle: \"Thwaites notes\"\ntags: [\"climate\", \"ice\"]\nprivacy: cloud-ok\n---\n\n# Thwaites\n\nSee [[Sea level]] and [[Missing page|later]]. #antarctica\n\n- [ ] Read the paper\n- [x] Done thing\n", v.appendingPathComponent("10 Projects/Thwaites notes.md"))
    put("---\r\ntitle: Sea level\r\naliases:\r\n  - Ocean height\r\ntags:\r\n  - climate\r\n---\r\nWindows line ends. ![[chart.png]]\r\n", v.appendingPathComponent("30 Resources/Sea level.md"))
    put("---\ntitle: [broken\n: : :\n---\nOdd header but still a note [[Ocean height]].\n", v.appendingPathComponent("00 Inbox/Odd ünïcode – näme.md"))
    put("---\ntitle: Secret plan\nprivacy: secret\n---\nhidden words xylophone\n", v.appendingPathComponent("20 Areas/Secret plan.md"))
    put("---\ntitle: \"Demo talk\"\nchannel: Demo Channel\nduration: \"00:42\"\npublished: 2026-11-10\nvideo_id: vid1\nwatch_url: \"https://www.youtube.com/watch?v=vid1\"\ntags: [\"youtube\", \"transcript\"]\n---\n\n# Demo talk\n\n## Transcript\n\n- [00:00:03](https://www.youtube.com/watch?v=vid1&t=3s) Glaciers move slowly. ^s0000\n- [00:01:08](https://www.youtube.com/watch?v=vid1&t=68s) The shelf cracked in spring. ^s0001\n", v.appendingPathComponent("30 Resources/YouTube/Demo Channel/Demo talk.md"))
    try! fm.createDirectory(at: v.appendingPathComponent("Attachments"), withIntermediateDirectories: true); try! Data((0..<5000).map { UInt8($0 % 251) }).write(to: v.appendingPathComponent("Attachments/chart.png"))
    put("{\"theme\":\"x\"}", v.appendingPathComponent(".obsidian/app.json")); put("ref: refs/heads/main", v.appendingPathComponent(".git/HEAD"))
    return v
}
let hubJSON = """
{"desk":{"prefs":{"displayName":"Test","sources":[{"id":"s1","name":"BBC","url":"https://feeds.bbci.co.uk/news/world/rss.xml","enabled":true}],"topics":[{"id":"t1","name":"Climate","weight":8}],"blockKeywords":["celebrity"],"boostKeywords":["glacier"],"holdingsNote":"10 AAPL"},
"tasks":[{"id":"k1","title":"Pay rent","createdAt":"2026-12-01T10:00:00Z","recurrence":"monthly","priority":"high"}],"events":[{"id":"e1","title":"Dentist","start":"2026-12-24T14:00:00Z"}],
"watchlist":["AAPL","BTC-USD"],"alerts":[{"id":"a1","symbol":"AAPL","price":300,"direction":"below"}],"newsVotes":[{"url":"https://x.test/1","title":"Ice","summary":"","vote":1}],"clippings":[{"id":"c1","url":"https://x.test/2","title":"Clip","text":"words","at":"2026-12-02T10:00:00Z"}],"quoteNotes":[{"id":"q1","title":"Quote","text":"no address"}],
"savedLinks":[{"id":"l1","url":"https://x.test/3","title":"Link"}],"timeline":[{"id":"h1","at":"2026-12-03T10:00:00Z","brief":"Morning","headlines":[{"title":"A","url":"https://x.test/4","source":"X"}]}],"mapPins":[{"id":"m1","title":"Home","lat":40,"lon":-80}],
"automationNotices":[{"id":"n1","at":"2026-12-03T10:00:00Z","title":"Ran","body":"ok"}],"brief":{"text":"Yesterday's brief","at":"2026-12-04T10:00:00Z"},"chatLogs":[{"id":"g1","title":"Chat","turns":[{"role":"user","content":"hi"}]}],"mapArchive":{"keep":"me"}},
"brain":{"notes":[{"id":"01AAA","title":"Thwaites notes","body":"already in the vault","para":"projects"},{"id":"01BBB","title":"Only in NuzeHub","body":"body text","para":"inbox","tags":["x"]}]},
"aiKeys":{"openai":"sk-not-a-real-key"}}
"""
