import Foundation
import NuzevaCore
import NuzevaBrain
import NuzevaStore
import NuzevaLibrary

public enum YTTDownloader { public static func find() -> URL? { YtDlp.find() } }

/// Writes transcript notes in the Library's existing format, so adopted transcripts and new ones read the same.
public enum YTTNotes {
    public static let oneOffFolder = "30 Resources/YouTube/One-Off"

    /// Video ids already in the vault.
    public static func have(_ vault: Vault) -> Set<String> {
        var s: Set<String> = []
        for p in ((try? vault.scan()) ?? [:]).keys where p.hasPrefix(TranscriptNotes.folder + "/") && p.hasSuffix(".md") { if let id = (try? vault.text(p)).flatMap({ FrontMatter($0).string("video_id") }) { s.insert(id) } }
        return s
    }

    /// Saves one video once. An existing note for that video is left exactly as it is.
    public static func save(_ v: YTTVideo, vault: Vault, have: inout Set<String>, oneOff: Bool, playlist: String?) throws -> String? {
        guard !have.contains(v.id) else { return nil }
        var text = TranscriptNotes.note(id: v.id, title: v.title, channel: v.channel, published: v.published, duration: v.duration, origin: v.source, lines: v.lines)
        var f = FrontMatter(text)
        if !v.language.isEmpty { f.set("language", v.language) }
        if let playlist { f.set("playlist_id", playlist) }
        if oneOff { f.set("ytt_origin", "one-off"); f.set("tags", Array(Set(f.list("tags") + ["one-off"])).sorted()) }
        text = f.text
        let folder = oneOff ? oneOffFolder : "\(TranscriptNotes.folder)/\(VaultRules.fileName(v.channel))"
        let p = vault.newPath(folder: folder, title: v.title)
        _ = try vault.save(Data(text.utf8), to: p, expected: nil)
        have.insert(v.id); return p
    }
}
