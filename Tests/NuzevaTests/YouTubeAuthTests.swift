import XCTest
import NuzevaCore
import NuzevaLibrary
import NuzevaYTT
@preconcurrency import NuzevaUI

final class YouTubeAuthTests: XCTestCase {
    let botStraight = "ERROR: [youtube] 4W8nqnWcDi0: Sign in to confirm you're not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication."
    let botCurly = "ERROR: [youtube] 4W8nqnWcDi0: Sign in to confirm you\u{2019}re not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication. See https://github.com/yt-dlp/yt-dlp/wiki/FAQ"

    func testArgumentsForNoneBrowserAndCookiesFile() {
        func args(_ a: YouTubeAuth) -> [String] { YtDlpProbe.trackArguments(video: "4W8nqnWcDi0", auth: a) }
        let none = args(.none), url = "https://www.youtube.com/watch?v=4W8nqnWcDi0"
        XCTAssertFalse(none.contains("--cookies")); XCTAssertFalse(none.contains("--cookies-from-browser")); XCTAssertEqual(Array(none.suffix(2)), ["--", url])
        // Warnings are where refusals arrive, and nothing but a list is asked for.
        for a in [none, YtDlpProbe.listArguments(url: url, limit: 5, auth: .none)] { XCTAssertFalse(a.contains("--no-warnings")); XCTAssertFalse(a.contains("--write-info-json")); XCTAssertFalse(a.contains("--sub-langs")); XCTAssertTrue(a.contains("--dump-single-json")) }
        XCTAssertTrue(none.contains("--skip-download"))
        for b in ["brave", "safari", "chrome", "firefox", "edge"] { XCTAssertEqual(Array(args(YouTubeAuth(mode: .browser, browser: b)).suffix(4)), ["--cookies-from-browser", b, "--", url], b) }
        // Arc is offered, but the bundled yt-dlp has no "arc" browser, so no browser argument is passed for it.
        XCTAssertTrue(YouTubeAuth.browsers.contains { $0.id == "arc" })
        XCTAssertEqual(YouTubeAuth(mode: .browser, browser: "arc").cookieArguments, [])
        XCTAssertEqual(YouTubeAuth(mode: .browser, browser: "").cookieArguments, [])
        XCTAssertEqual(YouTubeAuth(mode: .browser, browser: "netscape").cookieArguments, [])
        XCTAssertEqual(Array(args(YouTubeAuth(mode: .file, cookiesFile: "/tmp/nuzeva-demo/cookies.txt")).suffix(4)), ["--cookies", "/tmp/nuzeva-demo/cookies.txt", "--", url])
        XCTAssertEqual(YouTubeAuth(mode: .file).cookieArguments, [])
        XCTAssertEqual(YouTubeAuth(mode: .none, browser: "brave", cookiesFile: "/tmp/x").cookieArguments, [])
    }

    func testBotCheckDetection() {
        XCTAssertTrue(YouTubeFetch.isBotCheck(botStraight))
        XCTAssertTrue(YouTubeFetch.isBotCheck(botCurly))
        XCTAssertTrue(YouTubeFetch.noteIsBotCheck("Failed: " + botCurly))
        XCTAssertTrue(YouTubeFetch.noteIsBotCheck("Failed: " + YouTubeFetch.botCheckMessage))
        XCTAssertFalse(YouTubeFetch.isBotCheck("ERROR: [youtube:tab] @benchtalks: This channel does not have a videos tab"))
        XCTAssertFalse(YouTubeFetch.isBotCheck("ERROR: [youtube] abc: Private video. Sign in if you've been granted access"))
        XCTAssertFalse(YouTubeFetch.isBotCheck("ERROR: Unsupported browser: arc"))
        XCTAssertFalse(YouTubeFetch.isBotCheck(""))
        XCTAssertFalse(YouTubeFetch.noteIsBotCheck("2 new")); XCTAssertTrue(YouTubeFetch.noteIsBotCheck("2 new, 1 stopped by a bot check, next try 14:20"))
    }

    func testFriendlyErrorHidesRawStderrAndCookiePaths() {
        let secret = "/tmp/nuzeva-demo/private-folder/cookies.txt"
        let auth = YouTubeAuth(mode: .file, cookiesFile: secret)
        let m = YouTubeFetch.friendlyError(botCurly, auth: auth)
        XCTAssertEqual(m, YouTubeFetch.botCheckMessageWithAuth)
        XCTAssertFalse(m.contains("ERROR")); XCTAssertFalse(m.contains("--cookies"))
        XCTAssertEqual(YouTubeFetch.friendlyError(botStraight, auth: .none), YouTubeFetch.botCheckMessage)
        let missing = YouTubeFetch.friendlyError("ERROR: could not read cookies from \(secret)", auth: auth)
        XCTAssertFalse(missing.contains("private-folder")); XCTAssertTrue(missing.contains("cookies.txt"))
        let other = YouTubeFetch.friendlyError("ERROR: failed with --cookies /tmp/elsewhere/jar.txt", auth: .none)
        XCTAssertFalse(other.contains("elsewhere"))
        XCTAssertEqual(YouTubeAuth(mode: .file, cookiesFile: secret).summary, "Cookies file: cookies.txt")
    }

    func testUIPrefsYouTubeAuthDefaultsAndUnreadableFileIsNeverWritten() throws {
        let h = tempDir("prefs"), paths = AppPaths(home: h)
        try FileManager.default.createDirectory(at: h, withIntermediateDirectories: true)
        let ui = paths.file("ui.json")
        try Data(#"{"theme":"dark","themeSystemMoved":true}"#.utf8).write(to: ui)
        XCTAssertEqual(YouTubeAuth.load(from: ui), .none)
        let p = try JSONDecoder().decode(LocalPrefs.self, from: Data(#"{"theme":"dark"}"#.utf8))
        XCTAssertEqual(p.youtubeAuthMode, "none"); XCTAssertEqual(p.youtubeAuthBrowser, ""); XCTAssertEqual(p.youtubeAuthFile, "")
        XCTAssertEqual(p.theme, "dark")
        var q = p; q.youtubeAuthMode = "browser"; q.youtubeAuthBrowser = "firefox"
        try SafeFile.save(q, to: ui)
        XCTAssertEqual(YouTubeAuth.load(from: ui), YouTubeAuth(mode: .browser, browser: "firefox"))
        q.youtubeAuthMode = "file"; q.youtubeAuthFile = "/tmp/nuzeva-demo/cookies.txt"
        try SafeFile.save(q, to: ui)
        XCTAssertEqual(YouTubeAuth.load(from: ui).cookieArguments, ["--cookies", "/tmp/nuzeva-demo/cookies.txt"])
        let back = try JSONDecoder().decode(LocalPrefs.self, from: Data(contentsOf: ui))
        XCTAssertEqual(back.youtubeAuthMode, "file"); XCTAssertEqual(back.youtubeAuthFile, "/tmp/nuzeva-demo/cookies.txt")
        try Data(#"{"youtubeAuthMode": 5}"#.utf8).write(to: ui)
        XCTAssertEqual(YouTubeAuth.load(from: ui), .none)
        let bad = Data("{not json".utf8); try bad.write(to: ui)
        XCTAssertEqual(YouTubeAuth.load(from: ui), .none)
        XCTAssertEqual(try Data(contentsOf: ui), bad)
    }

    @MainActor func testEngineDoesNotSaveOverUnreadableUIPrefsWhenYouTubeAuthChanges() throws {
        let h = tempDir("prefs2")
        try FileManager.default.createDirectory(at: h, withIntermediateDirectories: true)
        let paths = AppPaths(home: h), ui = paths.file("ui.json")
        let bad = Data("{not json at all".utf8); try bad.write(to: ui)
        let e = Engine(paths: paths, headless: true)
        e.local.youtubeAuthMode = "browser"; e.local.youtubeAuthBrowser = "chrome"
        XCTAssertEqual(try Data(contentsOf: ui), bad)
    }
}
