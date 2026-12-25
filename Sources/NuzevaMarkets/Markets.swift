import Foundation
import NuzevaCore

public struct PricePoint: Codable, Sendable, Equatable { public var t: Date, close: Double; public init(t: Date, close: Double) { self.t = t; self.close = close } }
public struct Quote: Codable, Sendable, Identifiable, Equatable {
    public var id: String { symbol }
    public var symbol: String, name: String, price: Double, change: Double, percent: Double, currency: String, points: [PricePoint], source: String, at: Date, open: Bool?
    public init(symbol: String, name: String, price: Double, change: Double, percent: Double, currency: String = "USD", points: [PricePoint] = [], source: String, at: Date = Date(), open: Bool? = nil) { self.symbol = symbol; self.name = name; self.price = price; self.change = change; self.percent = percent; self.currency = currency; self.points = points; self.source = source; self.at = at; self.open = open }
}
public enum ChartRange: String, CaseIterable, Sendable, Codable { case fiveDays = "5d", month = "1mo", sixMonths = "6mo", year = "1y"
    public var label: String { switch self { case .fiveDays: return "5 D"; case .month: return "1 M"; case .sixMonths: return "6 M"; case .year: return "1 Y" } }
    var days: Int { switch self { case .fiveDays: return 7; case .month: return 31; case .sixMonths: return 183; case .year: return 366 } } }

public struct MarketSource: Sendable, Identifiable { public let id: String, name: String
    public static let all = [MarketSource(id: "yahoo", name: "Yahoo Finance"), MarketSource(id: "nasdaq", name: "Nasdaq"), MarketSource(id: "stooq", name: "Stooq"), MarketSource(id: "coingecko", name: "CoinGecko")] }

/// Tries each source in order. The first that answers for a symbol wins and is named on screen.
public struct MarketFetcher: Sendable {
    let http: HTTPFetching
    public init(http: HTTPFetching = HTTPClient.shared) { self.http = http }
    public static func valid(_ s: String) -> Bool { s.range(of: #"^\^?[A-Z0-9.^=-]{1,32}$"#, options: .regularExpression) != nil }

    public func quote(_ symbol: String, range: ChartRange = .month, sources: [String]) async throws -> Quote {
        var why: [String] = []
        for s in sources.isEmpty ? ["yahoo"] : sources {
            do {
                switch s {
                case "yahoo": return try await yahoo(symbol, range)
                case "nasdaq": return try await nasdaq(symbol, range)
                case "stooq": return try await stooq(symbol, range)
                case "coingecko": return try await gecko(symbol, range)
                default: continue
                }
            } catch { why.append("\(s): \(error.localizedDescription)") }
        }
        throw NuzevaError("No source has \(symbol). \(why.joined(separator: "; "))")
    }
    public func quotes(_ symbols: [String], range: ChartRange = .month, sources: [String]) async -> (quotes: [Quote], failed: [String: String]) {
        await withTaskGroup(of: (String, Result<Quote, Error>).self) { g in
            var q = symbols[...], out: [String: Quote] = [:], bad: [String: String] = [:]
            func add() { if let s = q.popFirst() { g.addTask { do { return (s, .success(try await quote(s, range: range, sources: sources))) } catch { return (s, .failure(error)) } } } }
            for _ in 0..<4 { add() }
            for await (s, r) in g { switch r { case .success(let v): out[s] = v; case .failure(let e): bad[s] = e.localizedDescription }; add() }
            return (symbols.compactMap { out[$0] }, bad)
        }
    }
    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
    static let json = ["Accept": "application/json, text/plain, */*"]

    public static func parseYahoo(_ d: Data, symbol: String, range: ChartRange) throws -> Quote {
        let r = try JSON.parse(d)["chart"]?["result"]?[0], m = r?["meta"]
        guard let r, let m, let price = m["regularMarketPrice"]?.double else { throw NuzevaError("no price") }
        let t = r["timestamp"]?.array ?? [], c = r["indicators"]?["quote"]?[0]?["close"]?.array ?? []
        var pts = zip(t, c).compactMap { a, b in a.double.flatMap { x in b.double.map { PricePoint(t: Date(timeIntervalSince1970: x), close: $0) } } }
        let at = Date(timeIntervalSince1970: m["regularMarketTime"]?.double ?? Date().timeIntervalSince1970)
        // Yahoo's "previous close" covers the whole range, so the day change uses the last daily close before today.
        let cal = Calendar.current, prev = pts.last { !cal.isDate($0.t, inSameDayAs: at) && $0.t < at }?.close ?? m["previousClose"]?.double ?? m["chartPreviousClose"]?.double ?? price
        if let l = pts.last, cal.isDate(l.t, inSameDayAs: at) { pts[pts.count - 1].close = price } else { pts.append(PricePoint(t: at, close: price)) }
        let now = Date().timeIntervalSince1970, reg = m["currentTradingPeriod"]?["regular"]
        let open = reg?["start"]?.double.flatMap { s in reg?["end"]?.double.map { now >= s && now < $0 } }
        return Quote(symbol: symbol, name: m["shortName"]?.string ?? m["longName"]?.string ?? symbol, price: price, change: price - prev, percent: prev == 0 ? 0 : (price - prev) / prev * 100, currency: m["currency"]?.string ?? "", points: pts, source: "yahoo", at: at, open: open)
    }
    func yahoo(_ s: String, _ r: ChartRange) async throws -> Quote { try Self.parseYahoo(try await http.get("https://query1.finance.yahoo.com/v8/finance/chart/\(Self.enc(s))?range=\(r.rawValue)&interval=1d", headers: Self.json), symbol: s, range: r) }

    func nasdaq(_ s: String, _ r: ChartRange) async throws -> Quote {
        guard s.range(of: "^[A-Z]{1,5}$", options: .regularExpression) != nil else { throw NuzevaError("US stocks only") }
        for cls in ["stocks", "etf"] {
            guard let i = try? JSON.parse(try await http.get("https://api.nasdaq.com/api/quote/\(s)/info?assetclass=\(cls)", headers: Self.json))["data"], let p = i["primaryData"]?["lastSalePrice"]?.double else { continue }
            let ch = i["primaryData"]?["netChange"]?.double ?? 0, pc = i["primaryData"]?["percentageChange"]?.double ?? 0
            let from = Clock.day(Date().addingTimeInterval(-Double(r.days) * 86400)), h = try? JSON.parse(try await http.get("https://api.nasdaq.com/api/quote/\(s)/historical?assetclass=\(cls)&fromdate=\(from)&todate=\(Clock.day())&limit=400", headers: Self.json))
            let pts = (h?["data"]?["tradesTable"]?["rows"]?.array ?? []).compactMap { x in Clock.parse(x["date"]?.text ?? "", "MM/dd/yyyy").flatMap { d in x["close"]?.double.map { PricePoint(t: d, close: $0) } } }.sorted { $0.t < $1.t }
            return Quote(symbol: s, name: i["companyName"]?.string ?? s, price: p, change: ch, percent: pc, points: pts, source: "nasdaq")
        }
        throw NuzevaError("not listed")
    }
    func stooq(_ s: String, _ r: ChartRange) async throws -> Quote {
        let map = ["^GSPC": "^spx", "^DJI": "^dji", "^IXIC": "^ndq", "GC=F": "gc.f", "CL=F": "cl.f"], code = map[s] ?? (s.range(of: "^[A-Z]{1,5}$", options: .regularExpression) != nil ? s.lowercased() + ".us" : "")
        guard !code.isEmpty else { throw NuzevaError("not covered") }
        let f = { Clock.format($0, "yyyyMMdd") }
        let csv = String(decoding: try await http.get("https://stooq.com/q/d/l/?s=\(Self.enc(code))&d1=\(f(Date().addingTimeInterval(-Double(r.days + 5) * 86400)))&d2=\(f(Date()))&i=d", headers: ["Accept": "text/csv"]), as: UTF8.self)
        guard csv.hasPrefix("Date") else { throw NuzevaError("no data sent") }
        let pts = csv.split(whereSeparator: \.isNewline).dropFirst().compactMap { l -> PricePoint? in let c = l.split(separator: ","); return c.count > 4 ? Clock.date(String(c[0])).flatMap { d in Double(c[4]).map { PricePoint(t: d, close: $0) } } : nil }
        guard let l = pts.last else { throw NuzevaError("no data") }
        let p = pts.dropLast().last?.close ?? l.close
        return Quote(symbol: s, name: s, price: l.close, change: l.close - p, percent: p == 0 ? 0 : (l.close - p) / p * 100, points: pts, source: "stooq", at: l.t)
    }
    func gecko(_ s: String, _ r: ChartRange) async throws -> Quote {
        let ids = ["BTC": "bitcoin", "ETH": "ethereum", "SOL": "solana", "XRP": "ripple", "DOGE": "dogecoin", "ADA": "cardano", "LTC": "litecoin"], p = s.split(separator: "-").map(String.init)
        guard p.count == 2, let id = ids[p[0]] else { throw NuzevaError("crypto pairs only") }
        let vs = p[1].lowercased(), j = try JSON.parse(try await http.get("https://api.coingecko.com/api/v3/coins/\(id)/market_chart?vs_currency=\(vs)&days=\(r.days)&interval=daily", headers: Self.json))
        let pts = (j["prices"]?.array ?? []).compactMap { x in x[0]?.double.flatMap { t in x[1]?.double.map { PricePoint(t: Date(timeIntervalSince1970: t / 1000), close: $0) } } }
        guard let l = pts.last, let b = pts.dropLast().last else { throw NuzevaError("no data") }
        return Quote(symbol: s, name: id.capitalized, price: l.close, change: l.close - b.close, percent: (l.close - b.close) / b.close * 100, currency: p[1], points: pts, source: "coingecko", at: l.t)
    }
}

public enum Alerts {
    /// Returns alerts that crossed now. Each fires once.
    public static func crossed(_ alerts: [PriceAlert], quotes: [Quote], now: Date = Date()) -> [PriceAlert] {
        let q = Dictionary(quotes.map { ($0.symbol, $0.price) }) { a, _ in a }
        return alerts.compactMap { a in guard a.firedAt == nil, let p = q[a.symbol], a.above ? p >= a.price : p <= a.price else { return nil }; var f = a; f.firedAt = now; return f }
    }
}
public enum Portfolio {
    public struct Share: Sendable, Identifiable, Equatable { public var id: String { label }; public let label: String, value: Double, part: Double }
    public static func sum(_ h: [Holding], cash: Double, quotes: [Quote]) -> (value: Double, dayPercent: Double, shares: [Share], unpriced: [String]) {
        let q = Dictionary(quotes.map { ($0.symbol, $0) }) { a, _ in a }
        var v: [String: Double] = [:], before = cash, bad: [String] = []
        for x in h { guard let k = q[x.symbol] else { bad.append(x.symbol); continue }; v[x.symbol, default: 0] += k.price * x.quantity; before += (k.price - k.change) * x.quantity }
        if cash != 0 { v["CASH"] = cash }
        let t = v.values.reduce(0, +)
        return (t, before == 0 ? 0 : (t - before) / before * 100, v.map { Share(label: $0.key, value: $0.value, part: t == 0 ? 0 : $0.value / t) }.sorted { $0.value > $1.value }, bad)
    }
}
