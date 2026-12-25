import SwiftUI
import AppKit
import NuzevaCore
import NuzevaLibrary

/// Settings and Channels: optional YouTube authentication for yt-dlp. None by default.
/// Cookie values are never read by Nuzeva, and a cookies file is shown by its file name only.
struct YouTubeAuthPanel: View {
    @EnvironmentObject var e: Engine
    var body: some View {
        Panel("YouTube Authentication", !e.isPrimary ? "set on the Primary" : e.local.youtubeAuthMode == "none" ? "off by default" : "on") { ScrollView { YouTubeAuthControls().padding(.trailing, 4) } }
    }
}

struct YouTubeAuthControls: View {
    @EnvironmentObject var e: Engine
    @State private var installed = YouTubeAuth.installedBrowsers()
    var mode: String { e.local.youtubeAuthMode }
    var body: some View {
        if e.isPrimary { controls } else { Small("YouTube downloads run on the Primary, so the sign-in is set there: open Settings on the Primary. It is \(e.yttStatus.signIn ? "on" : "off") now. This Mac never uses a sign-in for YouTube.", C.sub).frame(maxWidth: .infinity, alignment: .leading) }
    }
    var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Small("Off by default, and used on this Primary only. Nuzeva first tries three ways that need no sign-in. The sign-in is the fourth and last, used only after YouTube asks to confirm you are not a bot.", C.sub)
            Flow(gap: 4) {
                choice("none", "None (default)")
                choice("browser", "Browser cookies")
                choice("file", "Cookies file")
            }
            if mode == "browser" { browserChoice }
            if mode == "file" { fileChoice }
            Small("Browser cookies: Chromium browsers (Brave, Chrome, Edge, Arc) may ask for Keychain access to unlock their cookies. Choose Always Allow. Safari needs Full Disk Access for Nuzeva in System Settings, Privacy & Security.", C.faint)
            Small("Nuzeva never shows or logs cookie values. A cookies file is shown by its name only.", C.faint)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    func choice(_ id: String, _ label: String) -> some View {
        Btn(label, mode == id ? .main : .plain) { e.local.youtubeAuthMode = id }
    }
    var browserChoice: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label2("Browser")
            Flow(gap: 4) {
                ForEach(YouTubeAuth.browsers, id: \.id) { b in
                    Btn(b.name + (installed.contains(b.id) ? "" : " (not found)"), e.local.youtubeAuthBrowser == b.id ? .main : .plain) { e.local.youtubeAuthBrowser = b.id }
                }
            }
            let here = YouTubeAuth.browsers.filter { installed.contains($0.id) }.map(\.name)
            Small(here.isEmpty ? "No supported browser was found in the Applications folders." : "Installed on this Mac: " + here.joined(separator: ", ") + ".", C.sub)
            if e.local.youtubeAuthBrowser == "arc" { Small("The bundled yt-dlp cannot read Arc cookies directly. Export a cookies.txt from Arc and choose Cookies file.", C.amber) }
            else if e.local.youtubeAuthBrowser.isEmpty { Small("Choose the browser where you are signed in to YouTube.", C.amber) }
        }
    }
    var fileChoice: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Btn("Choose cookies file\u{2026}") { if let u = pickFolder("Choose a cookies.txt file exported from your browser", files: true, folders: false) { e.local.youtubeAuthFile = u.path; e.local.youtubeAuthMode = "file" } }
                if !e.local.youtubeAuthFile.isEmpty { Btn("Clear") { e.local.youtubeAuthFile = "" } }
            }
            Small(e.local.youtubeAuthFile.isEmpty ? "No cookies file chosen. Use a Netscape cookies.txt exported from a browser signed in to YouTube." : "Cookies file: \((e.local.youtubeAuthFile as NSString).lastPathComponent)", C.sub)
        }
    }
}

/// Channels: opens the same YouTube Authentication controls in a sheet.
struct YouTubeAuthButton: View {
    @State private var show = ProcessInfo.processInfo.environment["NUZEVA_YTAUTH"] == "sheet"
    var title = "YouTube auth\u{2026}"
    var kind: Kind = .plain
    var body: some View {
        Btn(title, kind) { show = true }
            .sheet(isPresented: $show) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("YOUTUBE AUTHENTICATION").font(.ui(13, .semibold)).foregroundStyle(C.text)
                    YouTubeAuthControls()
                    HStack { Spacer(); Btn("Done", .main) { show = false } }
                }.padding(16).frame(width: 460).background(C.window)
            }
    }
}
