import Foundation
import NuzevaCore

public struct Story: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String { url }
    public var title: String, url: String, feedURL: String, source: String, summary: String, published: Date?, country: String?
    public init(title: String, url: String, feedURL: String = "", source: String, summary: String = "", published: Date? = nil, country: String? = nil) { self.title = title; self.url = url; self.feedURL = feedURL; self.source = source; self.summary = summary; self.published = published; self.country = country }
}

/// RSS 2.0, RSS 1.0 and Atom.
public final class FeedParser: NSObject, XMLParserDelegate {
    private var items: [[String: String]] = [], current: [String: String]?, text = "", stack: [String] = []
    public static func parse(_ data: Data, feed: FeedSource) throws -> [Story] {
        let p = FeedParser(), x = XMLParser(data: data)
        x.shouldResolveExternalEntities = false; x.delegate = p
        let ok = x.parse()
        guard ok || !p.items.isEmpty else { throw NuzevaError("\(feed.name) did not send a readable feed") }
        return p.items.compactMap { i in
            guard let raw = i["title"], let link = i["link"] ?? i["id"] ?? i["guid"], let u = URL(string: link.trimmed), u.scheme?.hasPrefix("http") == true else { return nil }
            var title = HTMLText.plain(raw)
            guard !title.isEmpty else { return nil }
            var source = feed.name
            if feed.url.contains("news.google.com"), let s = i["source"].map(HTMLText.plain), !s.isEmpty { source = s; if title.hasSuffix(" - " + s) { title = String(title.dropLast(s.count + 3)) } }
            let body = HTMLText.plain(i["description"] ?? i["summary"] ?? i["encoded"] ?? i["content"] ?? "")
            return Story(title: title, url: link.trimmed, feedURL: feed.url, source: source, summary: body == title ? "" : body.clipped(700), published: FeedDate.parse(i["pubdate"] ?? i["published"] ?? i["updated"] ?? i["date"]))
        }
    }
    private func local(_ n: String) -> String { (n.split(separator: ":").last.map(String.init) ?? n).lowercased() }
    public func parser(_ p: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        let e = local(n); stack.append(e); text = ""
        if e == "item" || e == "entry" { current = [:] }
        else if e == "link", current != nil, let h = a["href"], a["rel"] == nil || a["rel"] == "alternate" { current!["link"] = h }
    }
    public func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
    public func parser(_ p: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }
    public func parser(_ p: XMLParser, didEndElement n: String, namespaceURI: String?, qualifiedName: String?) {
        let e = local(n); _ = stack.popLast()
        if e == "item" || e == "entry" { if let c = current { items.append(c) }; current = nil }
        else if current != nil, stack.last == "item" || stack.last == "entry" { let t = text.trimmed; if !t.isEmpty, current![e] == nil || n == e { current![e] = t } }
        text = ""
    }
}

public enum FeedDate {
    public static func parse(_ s: String?) -> Date? {
        guard let s = s?.trimmed, !s.isEmpty else { return nil }
        if let d = Clock.date(s) { return d }
        for f in ["EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z", "EEE, d MMM yyyy HH:mm zzz"] { if let d = Clock.parse(s, f) { return d } }
        return nil
    }
}

public enum HTMLText {
    static let names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "rsquo": "\u{2019}", "lsquo": "\u{2018}", "rdquo": "\u{201D}", "ldquo": "\u{201C}", "ndash": "\u{2013}", "mdash": "\u{2014}", "hellip": "\u{2026}", "eacute": "é", "copy": "©", "reg": "®", "trade": "™", "deg": "°"]
    public static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = "", rest = Substring(s)
        while let a = rest.firstIndex(of: "&") {
            out += rest[..<a]; let after = rest[rest.index(after: a)...]
            if let end = after.prefix(10).firstIndex(of: ";") {
                let n = String(after[..<end])
                var r = names[n]
                if r == nil, n.hasPrefix("#") { let v = n.lowercased().hasPrefix("#x") ? UInt32(n.dropFirst(2), radix: 16) : UInt32(n.dropFirst()); r = v.flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
                if let r { out += r; rest = after[after.index(after: end)...]; continue }
            }
            out += "&"; rest = after
        }
        return out + rest
    }
    public static func plain(_ s: String) -> String {
        decode(decode(s).replacing(pattern: "(?is)<(script|style)[^>]*>.*?</\\1>", with: " ").replacing(pattern: "<[^>]+>", with: " ")).replacing(pattern: #"\s+"#, with: " ").trimmed
    }
    /// Pulls the readable paragraphs out of an article page. Returns nil when the page gives too little to read.
    public static func article(_ html: String) -> [String]? {
        var h = html.replacing(pattern: "(?is)<(script|style|nav|footer|aside|form|noscript|svg|header|figure)\\b[^>]*>.*?</\\1>", with: " ")
        if let m = h.matches("(?is)<article\\b[^>]*>(.*?)</article>").max(by: { $0[1].count < $1[1].count }), m[1].count > 800 { h = m[1] }
        let ps = h.matches("(?is)<p\\b[^>]*>(.*?)</p>").map { plain($0[1]) }.filter { $0.count > 45 && !$0.lowercased().contains("cookie") && !$0.lowercased().hasPrefix("sign up") }
        return ps.joined().count > 300 ? Array(ps.prefix(60)) : nil
    }
}

public struct FeedResult: Sendable { public var stories: [Story] = [], ok: Set<String> = [], failed: [String: String] = [:] }
public enum FeedFetcher {
    public static func fetch(_ feeds: [FeedSource], http: HTTPFetching = HTTPClient.shared, gazetteer: Gazetteer = .shared) async -> FeedResult {
        await withTaskGroup(of: (FeedSource, Result<[Story], Error>).self) { g in
            var out = FeedResult(), queue = feeds.filter(\.enabled)[...]
            func add() { if let f = queue.popFirst() { g.addTask { do { return (f, .success(try FeedParser.parse(try await http.get(f.url, headers: [:]), feed: f).map { var s = $0; s.country = gazetteer.country(in: "\(s.title) \(s.summary)"); return s })) } catch { return (f, .failure(error)) } } } }
            for _ in 0..<6 { add() }
            for await (f, r) in g { switch r { case .success(let s): out.ok.insert(f.id); out.stories += s; case .failure(let e): out.failed[f.id] = e.localizedDescription }; add() }
            var seen: Set<String> = []; out.stories = out.stories.filter { seen.insert($0.url).inserted }
            return out
        }
    }
}

/// Finds which country a story is about from country names, capitals and peoples.
public struct Gazetteer: Sendable {
    public struct Country: Sendable, Identifiable { public let id: String, code: String, name: String, lat: Double, lon: Double, words: [String] }
    public let list: [Country], byCode: [String: Country], byNumber: [String: Country]
    private let table: [String: String], longest: Int
    public static let shared = Gazetteer(Assets.url("World/countries-info.json").flatMap { try? Data(contentsOf: $0) } ?? Data("[]".utf8))
    public init(_ data: Data) {
        let rows = ((try? JSON.parse(data)) ?? .null).array
        list = rows.map { r in Country(id: r[0]?.string ?? "", code: r[1]?.string ?? "", name: r[2]?.string ?? "", lat: r[3]?.double ?? 0, lon: r[4]?.double ?? 0, words: [r[2]?.string ?? ""] + (r[5]?.string ?? "").split(separator: "|").map(String.init)) }
        byCode = Dictionary(list.map { ($0.code, $0) }) { a, _ in a }; byNumber = Dictionary(list.map { ($0.id, $0) }) { a, _ in a }
        var t: [String: String] = [:]; for c in list { for w in c.words { t[w.lowercased()] = c.code } }
        table = t; longest = t.keys.map { $0.split(separator: " ").count }.max() ?? 1
    }
    public func country(in text: String) -> String? {
        let w = text.matches(#"[\p{L}][\p{L}'’]*"#).map { $0[0].replacing(pattern: "['’]s$", with: "") }
        var score: [String: Int] = [:], first: [String: Int] = [:]
        for i in w.indices {
            for n in stride(from: min(longest, w.count - i), through: 1, by: -1) {
                let part = w[i..<(i + n)]
                guard part.first?.first?.isUppercase == true else { break }
                if let c = table[part.joined(separator: " ").lowercased()] { score[c, default: 0] += n; if first[c] == nil { first[c] = i }; break }
                // "Kenyan" and "Nigerians" point at Kenya and Nigeria.
                if n == 1, let c = ["ns", "ans", "n", "an"].lazy.compactMap({ e in w[i].hasSuffix(e) && w[i].count > e.count + 3 ? table[String(w[i].dropLast(e.count)).lowercased()] : nil }).first { score[c, default: 0] += 1; if first[c] == nil { first[c] = i } }
            }
            if w[i] == "US" || w[i] == "U.S" { score["US", default: 0] += 1; if first["US"] == nil { first["US"] = i } }
            if w[i] == "UK" { score["GB", default: 0] += 1; if first["GB"] == nil { first["GB"] = i } }
        }
        return score.max { ($0.value, -first[$0.key]!) < ($1.value, -first[$1.key]!) }?.key
    }
}
