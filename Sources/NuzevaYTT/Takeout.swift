import Foundation
import NuzevaCore

public struct TakeoutChannel: Sendable, Equatable { public var id: String, url: String, title: String }

/// Google Takeout YouTube subscriptions: subscriptions.csv, or the Takeout .zip that holds it. Also a plain list with one channel per line.
public enum Takeout {
    /// Splits CSV text into rows, honouring quotes and doubled quotes.
    public static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        let chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: ""))
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" { if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false } } else { field.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" { row.append(field); rows.append(row); row = []; field = "" }
            else { field.append(c) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    public static func parseCSV(_ text: String) -> [TakeoutChannel] {
        let r = rows(text)
        guard let head = r.first else { return [] }
        let h = head.map { $0.trimmed.lowercased() }
        let idAt = h.firstIndex { $0 == "channel id" || $0 == "channel_id" || $0 == "id" }
        let urlAt = h.firstIndex { $0.contains("url") }
        let titleAt = h.firstIndex { $0.contains("title") || $0 == "channel" || $0 == "name" }
        var out: [TakeoutChannel] = [], seen = Set<String>()
        if idAt == nil, urlAt == nil {
            // A plain list: one channel URL, id or @handle per line.
            for line in text.components(separatedBy: .newlines).map(\.trimmed) where !line.isEmpty && !line.hasPrefix("#") {
                guard let ref = YTRefs.parse(line.components(separatedBy: ",").first ?? line), ref.kind == .channel, seen.insert(ref.id).inserted else { continue }
                out.append(TakeoutChannel(id: ref.id, url: ref.url, title: ref.id))
            }
            return out
        }
        for row in r.dropFirst() {
            let id = idAt.flatMap { $0 < row.count ? row[$0].trimmed : nil } ?? ""
            let url = urlAt.flatMap { $0 < row.count ? row[$0].trimmed : nil } ?? ""
            let title = titleAt.flatMap { $0 < row.count ? row[$0].trimmed : nil } ?? ""
            let ref = YTRefs.parse(id.isEmpty ? url : id) ?? YTRefs.parse(url)
            guard let ref, ref.kind == .channel || id.hasPrefix("UC"), seen.insert(ref.id).inserted else { continue }
            out.append(TakeoutChannel(id: ref.id, url: url.isEmpty ? ref.url : url, title: title.isEmpty ? ref.id : title))
        }
        return out
    }

    /// Reads a .csv, .txt or Takeout .zip. The zip is read with the system unzip, read-only.
    public static func read(_ file: URL) throws -> [TakeoutChannel] {
        if file.pathExtension.lowercased() == "zip" {
            let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); p.arguments = ["-Z1", file.path]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice; try p.run()
            let names = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).components(separatedBy: "\n"); p.waitUntilExit()
            guard let name = names.first(where: { $0.lowercased().hasSuffix("subscriptions.csv") }) ?? names.first(where: { $0.lowercased().hasSuffix(".csv") }) else { throw NuzevaError("That zip has no subscriptions.csv from Google Takeout.") }
            let q = Process(), o = Pipe(); q.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); q.arguments = ["-p", file.path, name]; q.standardOutput = o; q.standardError = FileHandle.nullDevice; try q.run()
            let data = o.fileHandleForReading.readDataToEndOfFile(); q.waitUntilExit()
            return parseCSV(String(decoding: data, as: UTF8.self))
        }
        return parseCSV(try String(contentsOf: file, encoding: .utf8))
    }
}
