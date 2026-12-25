import Foundation
import NuzevaCore

/// Optional YouTube authentication for yt-dlp, kept in this Mac's ui.json.
/// Nothing here reads, stores or logs cookie values. The cookies file is only ever shown by its file name.
public struct YouTubeAuth: Equatable, Sendable {
    public enum Mode: String, Sendable, CaseIterable { case none, browser, file }
    public var mode: Mode
    /// yt-dlp browser name: brave, safari, chrome, firefox, arc or edge.
    public var browser: String
    /// Full path of a Netscape cookies.txt. Never shown in full and never logged.
    public var cookiesFile: String

    public init(mode: Mode = .none, browser: String = "", cookiesFile: String = "") { self.mode = mode; self.browser = browser; self.cookiesFile = cookiesFile }
    public static let none = YouTubeAuth()

    /// Browsers offered in Settings, in display order.
    public static let browsers: [(id: String, name: String, app: String)] = [
        ("brave", "Brave", "Brave Browser.app"), ("safari", "Safari", "Safari.app"), ("chrome", "Chrome", "Google Chrome.app"),
        ("firefox", "Firefox", "Firefox.app"), ("arc", "Arc", "Arc.app"), ("edge", "Edge", "Microsoft Edge.app")]
    /// Browser names the bundled yt-dlp 2026.12.12 accepts for --cookies-from-browser (yt_dlp/cookies.py SUPPORTED_BROWSERS).
    /// Arc is not one of them, so Arc users are pointed at a cookies file.
    public static let ytDlpBrowsers: Set<String> = ["brave", "chrome", "chromium", "edge", "firefox", "opera", "safari", "vivaldi", "whale"]

    public static func browserName(_ id: String) -> String { browsers.first { $0.id == id }?.name ?? id }

    /// Browsers from the offered list that are installed in the standard application folders of this Mac.
    public static func installedBrowsers(fileManager fm: FileManager = .default) -> Set<String> {
        let roots = ["/Applications", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path, "/System/Applications",
                     "/System/Volumes/Preboot/Cryptexes/App/System/Applications", "/Applications/Utilities"]
        var out: Set<String> = []
        for b in browsers where roots.contains(where: { fm.fileExists(atPath: $0 + "/" + b.app) }) { out.insert(b.id) }
        return out
    }

    /// Reads the choice from ui.json. Missing keys, an unknown mode or an unreadable file mean None. This never writes.
    public static func load(from uiJSON: URL) -> YouTubeAuth {
        guard let data = try? Data(contentsOf: uiJSON), let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .none }
        let mode = Mode(rawValue: (o["youtubeAuthMode"] as? String) ?? "none") ?? .none
        let browser = (o["youtubeAuthBrowser"] as? String) ?? ""
        let file = (o["youtubeAuthFile"] as? String) ?? ""
        return YouTubeAuth(mode: mode, browser: browsers.contains { $0.id == browser } ? browser : "", cookiesFile: file)
    }
    /// The choice saved on this Mac (NUZEVA_HOME or the default state folder).
    public static func current() -> YouTubeAuth { load(from: AppPaths().file("ui.json")) }

    /// True when the choice gives yt-dlp cookie arguments.
    public var usesCookies: Bool { !cookieArguments.isEmpty }

    /// The --cookies-from-browser or --cookies arguments for this choice, or none.
    public var cookieArguments: [String] {
        switch mode {
        case .none: return []
        case .browser:
            guard !browser.isEmpty, Self.ytDlpBrowsers.contains(browser) else { return [] }
            return ["--cookies-from-browser", browser]
        case .file:
            guard !cookiesFile.isEmpty else { return [] }
            return ["--cookies", cookiesFile]
        }
    }

    /// A short description for the UI. Shows a cookies file by name only.
    public var summary: String {
        switch mode {
        case .none: return "None"
        case .browser: return browser.isEmpty ? "Browser cookies" : "Browser cookies: \(Self.browserName(browser))"
        case .file: return cookiesFile.isEmpty ? "Cookies file" : "Cookies file: \((cookiesFile as NSString).lastPathComponent)"
        }
    }
}

/// How Nuzeva calls yt-dlp for metadata and captions.
public enum YouTubeFetch {
    /// Cookie-free player clients tried, in order, after YouTube's bot check when no YouTube authentication is set.
    public static let fallbackClients = ["tv", "android", "ios"]

    /// Options for every metadata and caption fetch: nothing is downloaded, and a video with no downloadable
    /// formats still gives its metadata and captions.
    public static let metadataOptions = ["--skip-download", "--ignore-no-formats-error"]

    public static func clientArguments(_ client: String?) -> [String] { client.map { ["--extractor-args", "youtube:player_client=\($0)"] } ?? [] }

    /// Arguments for one attempt. BASE is the caller's own yt-dlp options; --skip-download is added if missing.
    public static func arguments(base: [String], auth: YouTubeAuth, client: String? = nil) -> [String] {
        var a = base
        if !a.contains("--skip-download") { a.insert("--skip-download", at: 0) }
        if !a.contains("--ignore-no-formats-error") { a.insert("--ignore-no-formats-error", at: min(1, a.count)) }
        a += clientArguments(client)
        a += auth.cookieArguments
        return a
    }

    /// The attempts to make, in order: the normal call, then cookie-free client fallbacks after a bot check when no cookies are used.
    public static func attempts(auth: YouTubeAuth) -> [String?] { [nil] + (auth.usesCookies ? [] : fallbackClients.map { Optional($0) }) }

    static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'").replacingOccurrences(of: "\u{02BC}", with: "'")
    }

    /// True when yt-dlp output shows YouTube's "Sign in to confirm you're not a bot" check.
    public static func isBotCheck(_ output: String) -> Bool {
        let s = normalized(output)
        if s.contains("not a bot") { return true }
        if s.contains("sign in to confirm"), s.contains("bot") { return true }
        if s.contains("--cookies-from-browser"), s.contains("authentication") { return true }
        return false
    }

    public static let botCheckMessage = "YouTube asked to confirm you're not a bot before it would give Nuzeva this channel or video. Nuzeva tried again without signing in, and YouTube still asked. You can optionally let yt-dlp use cookies from a browser you are signed in to, or a cookies file."
    public static let botCheckMessageWithAuth = "YouTube asked to confirm you're not a bot, even with the YouTube authentication set in Settings. The browser or cookies file may be signed out of YouTube, or macOS may have blocked access to the browser's cookies."

    /// Turns yt-dlp stderr into a message that is safe to show and store: a bot check becomes a plain explanation,
    /// and any cookies file path is replaced by the file name.
    public static func friendlyError(_ stderr: String, auth: YouTubeAuth) -> String {
        if isBotCheck(stderr) { return auth.usesCookies ? botCheckMessageWithAuth : botCheckMessage }
        var line = stderr.split(separator: "\n").last.map(String.init) ?? "yt-dlp failed"
        if !auth.cookiesFile.isEmpty { line = line.replacingOccurrences(of: auth.cookiesFile, with: (auth.cookiesFile as NSString).lastPathComponent) }
        line = line.replacing(pattern: "--cookies(-from-browser)?\\s+\\S+", with: "--cookies [hidden]")
        return line.clipped(200)
    }

    /// True for a stored channel note that reports the bot check, raw or already replaced by Nuzeva's message.
    public static func noteIsBotCheck(_ note: String) -> Bool { isBotCheck(note) || note.contains("confirm you're not a bot") || note.contains("confirm you\u{2019}re not a bot") }

    public struct Run: Sendable { public var status: Int32, stderr: String, timedOut: Bool }

    /// Runs yt-dlp once in DIR and returns its exit status and stderr.
    public static func runOnce(tool: URL, arguments: [String], in dir: URL, timeout: TimeInterval) async -> Run {
        let p = Process(), err = Pipe(); p.executableURL = tool; p.currentDirectoryURL = dir; p.standardOutput = FileHandle.nullDevice; p.standardError = err
        p.arguments = arguments
        do { try p.run() } catch { return Run(status: -1, stderr: "yt-dlp could not start: \(error.localizedDescription)", timedOut: false) }
        let reader = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning, Date() < deadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        var timedOut = false
        if p.isRunning { p.terminate(); timedOut = true }
        let e = String(decoding: await reader.value, as: UTF8.self)
        return Run(status: p.terminationStatus, stderr: e, timedOut: timedOut)
    }

    /// Runs yt-dlp with BASE plus the saved YouTube authentication. DONE says whether the attempt brought back what was wanted.
    /// When nothing came back and yt-dlp reported YouTube's bot check, and no authentication is set, the cookie-free
    /// player clients tv, android and ios are tried in turn before giving up.
    public static func run(tool: URL, base: [String], url: String, in dir: URL, timeout: TimeInterval = 900, auth: YouTubeAuth = .current(), done: () -> Bool) async -> Run {
        var last = Run(status: -1, stderr: "", timedOut: false)
        for client in attempts(auth: auth) {
            last = await runOnce(tool: tool, arguments: arguments(base: base, auth: auth, client: client) + ["--", url], in: dir, timeout: timeout)
            if last.timedOut || done() || !isBotCheck(last.stderr) { break }
        }
        return last
    }
}
