import Foundation
import NuzevaCore

/// One cue of a caption file. endMs is nil when the file gives no duration and no later line closed it.
public struct CaptionSegment: Sendable, Equatable {
    public var startMs: Int, endMs: Int?, text: String
    public init(_ start: Int, _ end: Int?, _ text: String) { startMs = start; endMs = end; self.text = text }
}

/// A caption body that could not be read. This is a failure of one download, never proof that a video has no captions.
public struct CaptionError: Error, LocalizedError, Equatable { public let message: String; public init(_ m: String) { message = m }; public var errorDescription: String? { message } }

/// Reads YouTube JSON3, WebVTT, SRT, srv1, srv2, srv3 and TTML. Ported from NuzeHub's captions-parse.ts (MIT, David P. Rush).
public enum CaptionFormats {
    public enum Format: String, Sendable { case json3, vtt, srt, srv1, srv2, srv3, ttml, xml }

    /// Reads a caption body. The format is detected when it is not given.
    public static func parse(_ body: String, as given: Format? = nil) throws -> [CaptionSegment] {
        guard !body.trimmed.isEmpty else { throw CaptionError("empty caption body") }
        guard let f = given ?? detect(body) else { throw CaptionError("unknown caption format") }
        let cues: [CaptionSegment]
        switch f {
        case .vtt, .srt: cues = try cuesText(body)
        case .json3: cues = try cuesJSON3(body)
        case .srv1, .srv2, .srv3, .ttml, .xml: cues = try cuesXML(body)
        }
        let out = dedupeRolling(cues)
        guard !out.isEmpty else { throw CaptionError("caption body has no text") }
        return out
    }

    public static func detect(_ body: String) -> Format? {
        let s = String(body.replacingOccurrences(of: "\r\n", with: "\n").drop { $0 == "\u{FEFF}" || $0.isWhitespace })
        if s.hasPrefix("WEBVTT") { return .vtt }
        if s.hasPrefix("{") { return .json3 }
        if s.hasPrefix("<") {
            let head = s.prefix(600)
            if head.contains("<timedtext") { return .srv3 }
            if head.contains("<transcript") { return .srv1 }
            if head.contains("<tt") { return .ttml }
            return .xml
        }
        if s.contains("-->"), s.range(of: #"^\d+\s*\n\s*\d"#, options: .regularExpression) != nil || s.range(of: #"^(\d+:)?\d{1,2}:\d{2}[.,]\d{1,3}\s*-->"#, options: .regularExpression) != nil { return .srt }
        return nil
    }

    // MARK: Text

    static func stamp(_ s: String) throws -> Int {
        guard let m = s.matches(#"(?:(\d+):)?(\d{1,2}):(\d{2})[.,](\d{1,3})"#).first else { throw CaptionError("bad timestamp") }
        let ms = Int((m[4] + "000").prefix(3)) ?? 0
        return (((Int(m[1]) ?? 0) * 60 + (Int(m[2]) ?? 0)) * 60 + (Int(m[3]) ?? 0)) * 1000 + ms
    }

    /// Cues of a WebVTT or SRT body. A cue ends at an empty line, not at a line of spaces: YouTube puts a " " line right under
    /// the first timing line of automatic captions, and splitting there would lose the first spoken line.
    static func cuesText(_ body: String) throws -> [CaptionSegment] {
        var out: [CaptionSegment] = []
        let text = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n"), arrows = lines.indices.filter { lines[$0].contains("-->") }
            for (k, i) in arrows.enumerated() {
                var stop = k + 1 < arrows.count ? arrows[k + 1] : lines.count
                if k + 1 < arrows.count { while stop > i + 1, lines[stop - 1].trimmed.isEmpty || lines[stop - 1].range(of: #"^\s*\d+\s*$"#, options: .regularExpression) != nil { stop -= 1 } }
                let halves = lines[i].components(separatedBy: "-->")
                let start = try stamp(halves[0]), end = try stamp(halves[1])
                let t = lines[(i + 1)..<stop].map(clean).filter { !$0.isEmpty }
                if !t.isEmpty { out.append(CaptionSegment(start, end, t.joined(separator: "\n"))) }
            }
        }
        return out
    }

    // MARK: JSON3

    static func cuesJSON3(_ body: String) throws -> [CaptionSegment] {
        guard let j = try? JSON.parse(Data(body.utf8)), case .object = j else { throw CaptionError("caption JSON does not parse") }
        return (j["events"]?.array ?? []).compactMap { e in
            let t = clean((e["segs"]?.array ?? []).map { $0["utf8"]?.text ?? "" }.joined())
            guard !t.isEmpty else { return nil }
            let start = e["tStartMs"]?.int ?? 0
            return CaptionSegment(start, e["dDurationMs"]?.int.map { start + $0 }, t)
        }
    }

    // MARK: XML: srv1 and srv2 <text>, srv3 <p t d>, TTML <p begin end>

    static func time(_ v: String) throws -> Int {
        let s = v.trimmed
        if s.contains(":") { return try stamp(s.contains(".") || s.contains(",") ? s : s + ".000") }
        if s.hasSuffix("ms"), let n = Double(s.dropLast(2)) { return Int(n) }
        guard let n = Double(s.hasSuffix("s") ? String(s.dropLast()) : s), n.isFinite, abs(n) < 1e9 else { throw CaptionError("bad time") }
        return Int((n * 1000).rounded(.toNearestOrEven))
    }
    private static func whole(_ v: String) throws -> Int { guard let n = Double(v.trimmed), n.isFinite, abs(n) < 1e12 else { throw CaptionError("bad time") }; return Int(n) }

    private final class Reader: NSObject, XMLParserDelegate {
        var out: [CaptionSegment] = [], open: (Int, Int?)?, text = "", depth = 0, failed: Error?
        func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            let tag = name.split(separator: ":").last.map(String.init) ?? name
            if open != nil { depth += 1; if tag == "br" { text += " " }; return }
            do {
                if tag == "text", let s = a["start"] { let t = try CaptionFormats.time(s); open = (t, try a["dur"].map { t + (try CaptionFormats.time($0)) }) }
                // srv2 gives milliseconds as t and d on <text>.
                else if tag == "text" || tag == "p", let s = a["t"] { let t = try CaptionFormats.whole(s); open = (t, try a["d"].map { t + (try CaptionFormats.whole($0)) }) }
                else if tag == "p", let s = a["begin"] { let t = try CaptionFormats.time(s); open = (t, try a["end"].map(CaptionFormats.time) ?? a["dur"].map { t + (try CaptionFormats.time($0)) }) }
                text = ""; depth = 0
            } catch { failed = error; p.abortParsing() }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if open != nil { text += s } }
        func parser(_ p: XMLParser, foundCDATA d: Data) { if open != nil { text += String(decoding: d, as: UTF8.self) } }
        func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard let o = open else { return }
            if depth > 0 { depth -= 1; return }
            let t = CaptionFormats.clean(text.replacingOccurrences(of: "\n", with: " ")); if !t.isEmpty { out.append(CaptionSegment(o.0, o.1, t)) }
            open = nil
        }
    }

    static func cuesXML(_ body: String) throws -> [CaptionSegment] {
        // No caption file needs its own entities, so a document type with an internal part is refused.
        if let d = body.range(of: "<!DOCTYPE", options: .caseInsensitive), body[d.upperBound...].prefix(while: { $0 != ">" }).contains("[") { throw CaptionError("caption XML has its own document type") }
        let r = Reader(), p = XMLParser(data: Data(body.trimmed.utf8)); p.delegate = r; p.shouldResolveExternalEntities = false
        guard p.parse() else { throw r.failed ?? CaptionError("caption XML does not parse") }
        return r.out
    }

    // MARK: Cleaning

    /// Tags out, entities decoded, zero-width spaces dropped, runs of spaces folded.
    public static func clean(_ s: String) -> String {
        decodeEntities(s.replacing(pattern: "<[^>]*>", with: "")).replacingOccurrences(of: "\u{200B}", with: "").replacingOccurrences(of: "\u{00A0}", with: " ").replacing(pattern: #"\s+"#, with: " ").trimmed
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "hellip": "\u{2026}", "mdash": "\u{2014}", "ndash": "\u{2013}", "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}",
        "laquo": "\u{AB}", "raquo": "\u{BB}", "bull": "\u{2022}", "middot": "\u{B7}", "copy": "\u{A9}", "reg": "\u{AE}", "trade": "\u{2122}", "deg": "\u{B0}", "euro": "\u{20AC}", "pound": "\u{A3}", "yen": "\u{A5}", "cent": "\u{A2}", "sect": "\u{A7}",
        "para": "\u{B6}", "times": "\u{D7}", "divide": "\u{F7}", "plusmn": "\u{B1}", "frac12": "\u{BD}", "frac14": "\u{BC}", "frac34": "\u{BE}", "iexcl": "\u{A1}", "iquest": "\u{BF}", "shy": "\u{AD}", "zwj": "\u{200D}", "zwnj": "\u{200C}", "lrm": "\u{200E}",
        "rlm": "\u{200F}", "thinsp": "\u{2009}", "ensp": "\u{2002}", "emsp": "\u{2003}", "sung": "\u{266A}", "aacute": "\u{E1}", "eacute": "\u{E9}", "iacute": "\u{ED}", "oacute": "\u{F3}", "uacute": "\u{FA}", "agrave": "\u{E0}", "egrave": "\u{E8}",
        "ccedil": "\u{E7}", "ntilde": "\u{F1}", "uuml": "\u{FC}", "ouml": "\u{F6}", "auml": "\u{E4}", "szlig": "\u{DF}", "Eacute": "\u{C9}", "Aacute": "\u{C1}", "Ntilde": "\u{D1}", "Uuml": "\u{DC}", "Ouml": "\u{D6}", "Auml": "\u{C4}", "ecirc": "\u{EA}", "acirc": "\u{E2}", "ocirc": "\u{F4}"]
    /// Numbers 0x80 to 0x9F are read as Windows-1252, as browsers do.
    private static let c1: [UInt32: UInt32] = [0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021, 0x88: 0x2C6, 0x89: 0x2030, 0x8A: 0x160, 0x8B: 0x2039, 0x8C: 0x152, 0x8E: 0x17D, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x2DC, 0x99: 0x2122, 0x9A: 0x161, 0x9B: 0x203A, 0x9C: 0x153, 0x9E: 0x17E, 0x9F: 0x178]
    private static let entity = try! NSRegularExpression(pattern: "&(#[0-9]+;?|#[xX][0-9a-fA-F]+;?|[A-Za-z][A-Za-z0-9]{1,31};)")

    public static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let ns = s as NSString; var out = "", at = 0
        for m in entity.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at)); at = m.range.location + m.range.length
            let whole = ns.substring(with: m.range), ref = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ";", with: "")
            if ref.hasPrefix("#") {
                let d = ref.dropFirst(), n = d.first == "x" || d.first == "X" ? UInt32(d.dropFirst(), radix: 16) : UInt32(d)
                out += n.flatMap { $0 == 0 ? nil : Unicode.Scalar(c1[$0] ?? $0) }.map(String.init) ?? "\u{FFFD}"
            } else { out += named[ref] ?? whole }
        }
        return out + ns.substring(from: at)
    }

    /// Automatic captions repeat each line while it scrolls. A line that is one of the last three is dropped, and a cue ends where the next starts.
    public static func dedupeRolling(_ cues: [CaptionSegment]) -> [CaptionSegment] {
        var out: [CaptionSegment] = []
        for c in cues { for raw in c.text.components(separatedBy: "\n") {
            let t = raw.trimmed; if t.isEmpty || out.suffix(3).contains(where: { $0.text == t }) { continue }
            out.append(CaptionSegment(c.startMs, c.endMs, t))
        } }
        for i in out.indices.dropLast() { let n = out[i + 1].startMs; if out[i].endMs == nil || out[i].endMs! > n { out[i].endMs = max(out[i].startMs, n) } }
        return out
    }

    /// Short cues are joined into readable lines, the way Nuzeva's transcript notes have always been written.
    public static func lines(_ segments: [CaptionSegment]) -> [TranscriptLine] {
        var out: [TranscriptLine] = []
        for s in segments {
            let t = s.startMs / 1000
            if var l = out.last, l.text.count < 90, t - l.seconds < 12, !l.text.hasSuffix("."), !l.text.hasSuffix("?") { l.text += " " + s.text; out[out.count - 1] = l } else { out.append(TranscriptLine(id: out.count, seconds: t, text: s.text)) }
        }
        return out
    }
}
