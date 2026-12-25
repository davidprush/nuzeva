import Foundation
import NuzevaCore

public struct YTRequest: Sendable { public var url: String, body: Data?, headers: [String: String]
    public init(url: String, body: Data? = nil, headers: [String: String] = [:]) { self.url = url; self.body = body; self.headers = headers } }
public struct YTResponse: Sendable { public var status: Int, body: Data
    public init(status: Int, body: Data = Data()) { self.status = status; self.body = body }
    public var text: String { String(decoding: body, as: UTF8.self) } }

/// Requests to YouTube, with the status code kept so a refusal is never mistaken for an empty answer.
public protocol YTTransport: Sendable { func send(_ r: YTRequest) async throws -> YTResponse }

/// The real network. No cookies are kept or sent, and nothing is cached.
public struct YTNetwork: YTTransport {
    public static let shared = YTNetwork()
    private let session: URLSession
    public init(timeout: TimeInterval = 20) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout; c.timeoutIntervalForResource = timeout * 3; c.urlCache = nil
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never
        session = URLSession(configuration: c)
    }
    public func send(_ r: YTRequest) async throws -> YTResponse {
        guard let u = URL(string: r.url), u.scheme == "https", let h = u.host?.lowercased(), h == "youtube.com" || h.hasSuffix(".youtube.com") else { throw NuzevaError("That address is not on YouTube.") }
        var q = URLRequest(url: u); q.httpMethod = r.body == nil ? "GET" : "POST"; q.httpBody = r.body
        for (k, v) in r.headers { q.setValue(v, forHTTPHeaderField: k) }
        let (d, a) = try await session.data(for: q)
        return YTResponse(status: (a as? HTTPURLResponse)?.statusCode ?? 0, body: d)
    }
}

/// Politeness limits, in seconds. The defaults are NuzeHub's.
public struct YTTPace: Sendable {
    /// 2 seconds plus up to 1 more between requests, and 300 requests in any hour.
    public var gap = 2.0, jitter = 1.0, perHour = 300
    /// A client that is refused this many times in a row rests. Before that, Nuzeva only moves on to the next client.
    public var strikes = 3
    public var restBase = 900.0, restMax = 86400.0
    public var now: @Sendable () -> Date = { Date() }
    public var sleep: @Sendable (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) }
    public init() {}
    /// 15 minutes, doubling, never more than a day.
    public func rest(_ times: Int) -> Double { min(restMax, restBase * pow(2, Double(max(0, times - 1)))) }
}

/// What the Primary remembers about its requests to YouTube. Saved with the queue.
public struct YTTLimits: Codable, Sendable, Equatable {
    public struct Rest: Codable, Sendable, Equatable { public var refusals = 0, rests = 0, until: Date?; public init() {} }
    public var requests: [Date] = []
    public var clients: [String: Rest] = [:]
    /// Set when whole videos were refused by every method, so the queue waits.
    public var all = Rest()
    public init() {}
    public func resting(_ now: Date) -> [(name: String, until: Date)] { clients.compactMap { k, v in v.until.flatMap { $0 > now ? (k, $0) : nil } }.sorted { $0.0 < $1.0 } }
    public func lastHour(_ now: Date) -> Int { requests.filter { now.timeIntervalSince($0) < 3600 }.count }
}

/// The hourly limit was reached. The work waits until then.
public struct YTTHourlyLimit: Error, Sendable { public let until: Date }

/// Every request to YouTube goes through here, so there is one pace and one hourly count for the whole Primary.
public actor YTTGate {
    public let transport: YTTransport, pace: YTTPace
    public private(set) var limits: YTTLimits
    private var slot = Date.distantPast
    public init(transport: YTTransport, pace: YTTPace = YTTPace(), limits: YTTLimits = YTTLimits()) { self.transport = transport; self.pace = pace; self.limits = limits; slot = limits.requests.last ?? .distantPast }

    /// Waits for the next free moment and counts COST requests.
    public func wait(cost: Int = 1) async throws {
        let now = pace.now()
        limits.requests.removeAll { now.timeIntervalSince($0) >= 3600 }
        if pace.perHour > 0, limits.requests.count + cost > pace.perHour { throw YTTHourlyLimit(until: (limits.requests.first ?? now).addingTimeInterval(3600)) }
        let at = max(now, slot == .distantPast ? now : slot.addingTimeInterval(pace.gap + (pace.jitter > 0 ? Double.random(in: 0...pace.jitter) : 0)))
        slot = at; for _ in 0..<cost { limits.requests.append(at) }
        let w = at.timeIntervalSince(now); if w > 0 { await pace.sleep(w) }
    }
    public func send(_ r: YTRequest) async throws -> YTResponse { try await wait(); return try await transport.send(r) }

    public func isResting(_ client: String) -> Bool { (limits.clients[client]?.until ?? .distantPast) > pace.now() }
    public func accepted(_ client: String) { limits.clients[client] = nil }
    public func refused(_ client: String) {
        var r = limits.clients[client] ?? .init(); r.refusals += 1
        if r.refusals >= pace.strikes { r.rests += 1; r.refusals = 0; r.until = pace.now().addingTimeInterval(pace.rest(r.rests)) }
        limits.clients[client] = r
    }
    public func queueRefused() { limits.all.refusals += 1; if limits.all.refusals >= pace.strikes { limits.all.rests += 1; limits.all.refusals = 0; limits.all.until = pace.now().addingTimeInterval(pace.rest(limits.all.rests)) } }
    public func queueAccepted() { limits.all = .init() }
    /// When the queue may go on, or nil if it may now.
    public func blockedUntil() -> Date? {
        let now = pace.now(); if let u = limits.all.until, u > now { return u }
        limits.requests.removeAll { now.timeIntervalSince($0) >= 3600 }
        return pace.perHour > 0 && limits.requests.count >= pace.perHour ? limits.requests.first?.addingTimeInterval(3600) : nil
    }
    /// Takes over limits that were read from the queue file.
    func restore(_ l: YTTLimits) { limits = l; slot = l.requests.last ?? .distantPast }
    /// Clears the rests. The hourly count stays, because YouTube still remembers those requests.
    public func reset() { limits.clients = [:]; limits.all = .init() }
}
