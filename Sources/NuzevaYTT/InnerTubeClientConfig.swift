import Foundation

/// The YouTube app clients Nuzeva speaks as. Update versions here, and nowhere else.
/// Last checked against YouTube on Dec 25, 2026: ANDROID and IOS list caption tracks with no sign-in, no JavaScript and no PO token.
public struct InnerTubeClient: Sendable, Equatable {
    public let name: String, number: String, version: String, userAgent: String, extra: [String: String]

    public static let android = InnerTubeClient(name: "ANDROID", number: "3", version: "20.10.38", userAgent: "com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip", extra: ["androidSdkVersion": "30", "osName": "Android", "osVersion": "11"])
    public static let ios = InnerTubeClient(name: "IOS", number: "5", version: "20.10.4", userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X)", extra: ["deviceModel": "iPhone16,2"])
    public static let androidVR = InnerTubeClient(name: "ANDROID_VR", number: "28", version: "1.65.10", userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip", extra: ["deviceMake": "Oculus", "deviceModel": "Quest 3", "androidSdkVersion": "32", "osName": "Android", "osVersion": "12L"])
    /// Used for a video's exact publish date only. YouTube does not give this client captions without a PO token.
    public static let web = InnerTubeClient(name: "WEB", number: "1", version: "2.20261120.01.00", userAgent: browser, extra: [:])

    /// Tier 1, in the order they are tried.
    public static let captionOrder = [android, ios, androidVR]
    public static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"
    public static let origin = "https://www.youtube.com"

    func playerRequest(_ video: String) -> YTRequest {
        var c: [String: Any] = ["clientName": name, "clientVersion": version, "hl": "en"]
        for (k, v) in extra { c[k] = k == "androidSdkVersion" ? Int(v) ?? 30 : v }
        let body = try? JSONSerialization.data(withJSONObject: ["context": ["client": c], "videoId": video, "contentCheckOk": true, "racyCheckOk": true], options: [.sortedKeys])
        return YTRequest(url: "\(Self.origin)/youtubei/v1/player?prettyPrint=false", body: body, headers: ["Content-Type": "application/json", "User-Agent": userAgent, "X-YouTube-Client-Name": number, "X-YouTube-Client-Version": version])
    }
}
