import Foundation
import NuzevaCore

/// The part of ui.json that makes sense on another Mac. It is a fixed list, so a setting added later stays home until someone decides otherwise.
public enum PortableSettings {
    static let keys = ["theme", "textScale", "answerModel", "searchModel", "projection", "hiddenPanels", "panelOrder", "panelHeights", "hotkey", "lastTab", "modelsOnRequestOnly", "themeSystemMoved", "youtubeAuthMode", "youtubeAuthBrowser"]
    static let looks: Set<String> = ["system", "dark", "light", "huddy", "slate"]

    static func isPath(_ s: String) -> Bool { s.hasPrefix("/") || s.hasPrefix("~") || s.lowercased().hasPrefix("file:") || s.contains("/Users/") || s.contains("/Volumes/") }
    static func dropPaths(_ j: JSON) -> JSON? {
        switch j { case .string(let s): return isPath(s) ? nil : j; case .array(let a): return .array(a.compactMap(dropPaths)); case .object(let o): return .object(o.filter { !isPath($0.key) }.compactMapValues(dropPaths)); default: return j }
    }
    /// The cookies file is a path on this Mac, so it is never written, and a choice that needs it becomes None.
    public static func portable(_ ui: JSON) -> JSON {
        var o: [String: JSON] = [:]
        for k in keys { if let v = ui[k].flatMap(dropPaths) { o[k] = v } }
        if !["none", "browser"].contains(o["youtubeAuthMode"]?.string ?? "none") { o["youtubeAuthMode"] = .string("none"); o["youtubeAuthBrowser"] = .string("") }
        return .object(o)
    }
    /// This Mac's settings with the bundle's on top, and what was left as it is.
    static func apply(_ bundle: JSON, over mine: JSON, tabs: Set<String>, models: Set<String>, browsers: Set<String>) -> (JSON, [String]) {
        var out = mine.object, notes: [String] = []; let b = portable(bundle).object
        func same(_ a: JSON, _ b: JSON?) -> Bool { switch (a, b) { case (.bool, .bool), (.number, .number), (.string, .string), (.array, .array), (.object, .object): return true; case (_, nil): return true; default: return false } }
        for k in keys where !["answerModel", "searchModel", "lastTab", "theme", "textScale", "youtubeAuthMode", "youtubeAuthBrowser", "themeSystemMoved"].contains(k) { if let v = b[k], same(v, out[k]) { out[k] = v } }
        if let t = b["theme"]?.string, looks.contains(t) {
            // Before build 22 HUDdy was not always a choice someone made. Such a bundle gets the same one-time move to System.
            out["theme"] = .string(["huddy", "slate"].contains(t) && b["themeSystemMoved"]?.bool != true ? "system" : t); out["themeSystemMoved"] = .bool(true)
        }
        if case .number(let s)? = b["textScale"], s >= 0.5, s <= 2 { out["textScale"] = .number(s) }
        if let t = b["lastTab"]?.string, tabs.contains(t) { out["lastTab"] = .string(t) }
        for k in ["answerModel", "searchModel"] { if let m = b[k]?.string, m != out[k]?.string { if m.isEmpty || m == "-" || models.contains(m) { out[k] = .string(m) } else { notes.append("The model \u{201C}\(m.clipped(60))\u{201D} is not on this Mac, so the current choice stays.") } } }
        // A cookies file chosen here belongs to this Mac and stays.
        if out["youtubeAuthMode"]?.string != "file", let m = b["youtubeAuthMode"]?.string {
            let w = b["youtubeAuthBrowser"]?.string ?? ""
            if m == "none" || browsers.contains(w) { out["youtubeAuthMode"] = .string(m); out["youtubeAuthBrowser"] = .string(w) } else { notes.append("The browser chosen for YouTube sign-in is not on this Mac, so that choice stays as it is.") }
        }
        return (.object(out), notes)
    }
}
