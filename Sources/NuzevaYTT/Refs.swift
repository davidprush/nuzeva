import Foundation
import NuzevaCore

/// What a pasted YouTube address, id or handle points at.
public struct YTRef: Sendable, Equatable {
    public enum Kind: String, Sendable, Codable { case video, playlist, channel }
    public var kind: Kind
    /// Video id, playlist id, channel id (UC...) or @handle.
    public var id: String
    /// The address yt-dlp is given.
    public var url: String
    public init(kind: Kind, id: String, url: String) { self.kind = kind; self.id = id; self.url = url }
}

public enum YTRefs {
    static let idChars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
    static func isID(_ s: String, _ n: Int? = nil) -> Bool { !s.isEmpty && (n == nil || s.count == n!) && s.unicodeScalars.allSatisfy { idChars.contains($0) } }

    /// Reads a video link (watch, youtu.be, shorts, live, embed), a playlist link, a channel link, a bare id or an @handle.
    /// A watch link that also names a list is one video, unless preferPlaylist is set.
    public static func parse(_ raw: String, preferPlaylist: Bool = false) -> YTRef? {
        let s = raw.trimmed
        guard !s.isEmpty, s.count < 2000 else { return nil }
        if s.hasPrefix("@"), s.count > 1, !s.contains(" ") { return YTRef(kind: .channel, id: s, url: "https://www.youtube.com/\(s)/videos") }
        if s.hasPrefix("UC"), isID(s, 24) { return YTRef(kind: .channel, id: s, url: "https://www.youtube.com/channel/\(s)/videos") }
        if ["PL", "UU", "LL", "FL", "OL"].contains(where: { s.hasPrefix($0) }), isID(s), s.count >= 13 { return YTRef(kind: .playlist, id: s, url: "https://www.youtube.com/playlist?list=\(s)") }
        if isID(s, 11) { return YTRef(kind: .video, id: s, url: "https://www.youtube.com/watch?v=\(s)") }
        var t = s
        if !t.contains("://") { t = "https://" + t }
        guard let c = URLComponents(string: t), let host = c.host?.lowercased() else { return nil }
        let hosts = ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be", "www.youtu.be", "youtube-nocookie.com", "www.youtube-nocookie.com"]
        guard hosts.contains(host) else { return nil }
        let parts = c.path.split(separator: "/").map(String.init)
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let list = q["list"].flatMap { isID($0) && $0.count >= 2 ? $0 : nil }
        if host.hasSuffix("youtu.be"), let v = parts.first, isID(v, 11) { return YTRef(kind: .video, id: v, url: "https://www.youtube.com/watch?v=\(v)") }
        if let v = q["v"], isID(v, 11), !preferPlaylist || list == nil { return YTRef(kind: .video, id: v, url: "https://www.youtube.com/watch?v=\(v)") }
        if ["shorts", "live", "embed", "v"].contains(parts.first ?? ""), parts.count >= 2, isID(parts[1], 11) { return YTRef(kind: .video, id: parts[1], url: "https://www.youtube.com/watch?v=\(parts[1])") }
        if let list, parts.first == "playlist" || q["v"] == nil || preferPlaylist { return YTRef(kind: .playlist, id: list, url: "https://www.youtube.com/playlist?list=\(list)") }
        if let f = parts.first {
            if f.hasPrefix("@") { return YTRef(kind: .channel, id: f, url: "https://www.youtube.com/\(f)/videos") }
            if ["channel", "c", "user"].contains(f), parts.count >= 2 { return YTRef(kind: .channel, id: parts[1], url: "https://www.youtube.com/\(f)/\(parts[1])/videos") }
        }
        return nil
    }
}
