import XCTest
import NuzevaCore
import NuzevaLibrary
import NuzevaYTT
@preconcurrency import NuzevaUI

final class YouTubeAuthTests: XCTestCase {
    let botStraight = "ERROR: [youtube] 4W8nqnWcDi0: Sign in to confirm you're not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication."
    let botCurly = "ERROR: [youtube] 4W8nqnWcDi0: Sign in to confirm you\u{2019}re not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication. See https://github.com/yt-dlp/yt-dlp/wiki/FAQ"

    func testArgumentsForNoneBrowserAndCookiesFile() {
        let base = ["--skip-download", "--write-subs", "--write-info-json"]
        let none = YouTubeFetch.arguments(base: base, auth: .none)
        XCTAssertEqual(none, ["--skip-download", "--ignore-no-formats-error", "--write-subs", "--write-info-json"])
        XCTAssertFalse(none.contains("--cookies")); XCTAssertFalse(none.contains("--cookies-from-browser"))
        for b in ["brave", "safari", "chrome", "firefox", "edge"] {
            let a = YouTubeFetch.arguments(base: base, auth: YouTubeAuth(mode: .browser, browser: b))
            XCTAssertEqual(Array(a.suffix(2)), ["--cookies-from-browser", b], b)
            XCTAssertFalse(a.contains("--cookies"))
        }
        // Arc is offered, but the bundled yt-dlp has no "arc" browser, so no browser argument is passed for it.
        XCTAssertTrue(YouTubeAuth.browsers.contains { $0.id == "arc" })
        XCTAssertEqual(YouTubeAuth(mode: .browser, browser: "arc").cookieArguments, [])
        XCTAssertEqual(YouTubeAuth(mode: .browser, browser: "").cookieArguments, [])
        XCTAssertEqual(YouTubeAuth(mode: .browser, browser: "netscape").cookieArguments, [])
        let file = YouTubeAuth(mode: .file, cookiesFile: "/tmp/nuzeva-demo/cookies.txt")
        XCTAssertEqual(Array(YouTubeFetch.arguments(base: base, auth: file).suffix(2)), ["--cookies", "/tmp/nuzeva-demo/cookies.txt"])
        XCTAssertEqual(YouTubeAuth(mode: .file).cookieArguments, [])
        XCTAssertEqual(YouTubeAuth(mode: .none, browser: "brave", cookiesFile: "/tmp/x").cookieArguments, [])
    }

    func testCookieFreeFallbackArguments() {
        XCTAssertEqual(YouTubeFetch.attempts(auth: .none), [nil, "tv", "android", "ios"])
        XCTAssertEqual(YouTubeFetch.attempts(auth: YouTubeAuth(mode: .browser, browser: "brave")), [nil])
        XCTAssertEqual(YouTubeFetch.attempts(auth: YouTubeAuth(mode: .file, cookiesFile: "/tmp/c.txt")), [nil])
        XCTAssertEqual(YouTubeFetch.attempts(auth: YouTubeAuth(mode: .browser, browser: "arc")), [nil, "tv", "android", "ios"])
        for c in YouTubeFetch.fallbackClients {
            let a = YouTubeFetch.arguments(base: ["--write-subs"], auth: .none, client: c)
            XCTAssertEqual(a, ["--skip-download", "--ignore-no-formats-error", "--write-subs", "--extractor-args", "youtube:player_client=\(c)"])
        }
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
        XCTAssertFalse(YouTubeFetch.noteIsBotCheck("2 new"))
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

    /// A stand-in yt-dlp: logs its arguments, reports the bot check unless a fallback client or cookies are given.
    func botTool(_ dir: URL, log: URL, alwaysBot: Bool = false) throws -> URL {
        let tool = dir.appendingPathComponent("bot-yt-dlp")
        let s = """
        #!/bin/sh
        echo "$@" >> "\(log.path)"
        client=""; cookies=0
        for a in "$@"; do case "$a" in youtube:player_client=*) client=yes;; --cookies|--cookies-from-browser) cookies=1;; esac; done
        if [ \(alwaysBot ? 1 : 0) = 1 ] || { [ -z "$client" ] && [ $cookies = 0 ]; }; then
          echo "ERROR: [youtube] 4W8nqnWcDi0: Sign in to confirm you’re not a bot. Use --cookies-from-browser or --cookies for the authentication." >&2; exit 1
        fi
        printf '{"id":"vid00000001","title":"Talk","channel":"Demo","upload_date":"20261201","duration":60,"subtitles":{"en":[{}]}}' > vid00000001.info.json
        printf 'WEBVTT\\n\\n00:00:01.000 --> 00:00:03.000\\nHello there.\\n' > vid00000001.en.vtt

        """
        try s.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return tool
    }

    func testFallbackRunsCookieFreeClientsAfterBotCheck() async throws {
        let d = tempDir("bot"), log = d.appendingPathComponent("args.log")
        let tool = try botTool(d, log: log)
        let ref = YTRef(kind: .video, id: "vid00000001", url: "https://www.youtube.com/watch?v=vid00000001")
        let f = await YTTDownloader.fetch(ref, limit: 1, languages: ["en"], tool: tool, skip: [])
        let calls = (try String(contentsOf: log, encoding: .utf8)).split(separator: "\n").map(String.init)
        if YouTubeAuth.current().usesCookies { XCTAssertEqual(calls.count, 1); return }
        XCTAssertEqual(calls.count, 2, calls.joined(separator: " | "))
        XCTAssertFalse(calls[0].contains("player_client"))
        XCTAssertTrue(calls[1].contains("youtube:player_client=tv"))
        XCTAssertTrue(calls.allSatisfy { $0.contains("--ignore-no-formats-error") && $0.contains("--skip-download") && !$0.contains("--cookies") })
        XCTAssertNil(f.error); XCTAssertEqual(f.videos.map(\.id), ["vid00000001"])
    }

    func testBotCheckThatKeepsFailingBecomesFriendlyMessage() async throws {
        let d = tempDir("bot2"), log = d.appendingPathComponent("args.log")
        let tool = try botTool(d, log: log, alwaysBot: true)
        let ref = YTRef(kind: .channel, id: "@demo", url: "https://www.youtube.com/@demo/videos")
        let f = await YTTDownloader.fetch(ref, limit: 2, languages: ["en"], tool: tool, skip: [])
        let calls = (try String(contentsOf: log, encoding: .utf8)).split(separator: "\n")
        XCTAssertEqual(calls.count, YouTubeAuth.current().usesCookies ? 1 : 4)
        let e = try XCTUnwrap(f.error)
        XCTAssertFalse(e.contains("ERROR")); XCTAssertFalse(e.contains("--cookies"))
        XCTAssertTrue(YouTubeFetch.noteIsBotCheck(e))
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
