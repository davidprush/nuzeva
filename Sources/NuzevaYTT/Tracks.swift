import Foundation
import NuzevaCore

/// One caption track YouTube offers for a video.
public struct CaptionTrack: Sendable, Equatable {
    public var language: String, auto: Bool, url: String
    /// Belongs to the video's own audio, when YouTube says which audio is the default.
    public var isDefault = false
    public init(language: String, auto: Bool, url: String, isDefault: Bool = false) { self.language = language; self.auto = auto; self.url = url; self.isDefault = isDefault }
    /// "en-GB manual" or "en automatic".
    public var label: String { "\(language) \(auto ? "automatic" : "manual")" }
    /// A machine translation of another track. YouTube refuses most of these, and they are not what was said.
    public var isTranslated: Bool { CaptionURL.query(url, "tlang") != nil }
    public var needsPOToken: Bool { CaptionURL.query(url, "exp")?.contains("xpe") == true }
}

public enum CaptionURL {
    public static func query(_ url: String, _ name: String) -> String? {
        guard let q = url.firstIndex(of: "?") else { return nil }
        for p in url[url.index(after: q)...].split(separator: "&") where p.hasPrefix(name + "=") { let v = p.dropFirst(name.count + 1); return v.isEmpty ? nil : String(v).removingPercentEncoding }
        return nil
    }
    /// Asks for FORMAT. Any fmt that is already there is replaced, never repeated, and the signed rest of the address is left as it is.
    public static func with(format: String, _ url: String) -> String {
        guard let q = url.firstIndex(of: "?") else { return url + "?fmt=\(format)" }
        let rest = url[url.index(after: q)...].split(separator: "&").filter { !$0.hasPrefix("fmt=") && $0 != "fmt" }
        return url[..<q] + "?" + (rest.map(String.init) + ["fmt=\(format)"]).joined(separator: "&")
    }
    /// Only YouTube's own https addresses are followed.
    public static func allowed(_ raw: String) -> String? {
        let s = raw.hasPrefix("/") ? InnerTubeClient.origin + raw : raw
        guard let u = URL(string: s), u.scheme == "https", let h = u.host?.lowercased(), h == "youtube.com" || h.hasSuffix(".youtube.com") else { return nil }
        return s
    }
}

public enum TrackPicker {
    /// The original tracks worth trying, best first: manual in exactly a chosen language, manual in the same language (en-GB for en),
    /// then the original automatic track. If no track is in a chosen language, the video's own language is used. Translations are never used.
    public static func order(_ tracks: [CaptionTrack], languages: [String]) -> [CaptionTrack] {
        let originals = tracks.filter { !$0.isTranslated && !$0.url.isEmpty }
        var out: [CaptionTrack] = []
        func add(_ l: [CaptionTrack]) { for t in l where !out.contains(where: { $0.language == t.language && $0.auto == t.auto }) { out.append(t) } }
        func base(_ s: String) -> String { s.lowercased().split(separator: "-").first.map(String.init) ?? s.lowercased() }
        let wants = languages.map { $0.trimmed.lowercased() }.filter { !$0.isEmpty }
        for want in wants.isEmpty ? ["en"] : wants {
            add(originals.filter { !$0.auto && $0.language.lowercased() == want })
            add(originals.filter { !$0.auto && base($0.language) == base(want) }.sorted { $0.language < $1.language })
            add(originals.filter { $0.auto && $0.language.lowercased() == want })
            add(originals.filter { $0.auto && base($0.language) == base(want) })
        }
        if out.isEmpty { add(originals.filter { $0.auto && $0.isDefault }); add(originals.filter { !$0.auto }); add(originals.filter(\.auto)) }
        return out
    }
}
