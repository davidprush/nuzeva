import Foundation
import CoreGraphics
import NuzevaCore

public struct LatLon: Sendable, Equatable, Hashable { public var lat: Double, lon: Double; public init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
    public static func wrap(_ lon: Double) -> Double { var l = (lon + 180).truncatingRemainder(dividingBy: 360); if l < 0 { l += 360 }; return l - 180 } }

public struct CountryShape: Sendable, Identifiable {
    public let id: String, name: String, polygons: [[[LatLon]]], box: (s: Double, w: Double, n: Double, e: Double)
    public func contains(_ p: LatLon) -> Bool {
        guard p.lat >= box.s, p.lat <= box.n, p.lon >= box.w, p.lon <= box.e else { return false }
        return polygons.contains { rings in var inside = false; for r in rings where Self.odd(p, r) { inside.toggle() }; return inside }
    }
    static func odd(_ p: LatLon, _ r: [LatLon]) -> Bool {
        var c = false, j = r.count - 1
        for i in r.indices { if (r[i].lat > p.lat) != (r[j].lat > p.lat), p.lon < (r[j].lon - r[i].lon) * (p.lat - r[i].lat) / (r[j].lat - r[i].lat) + r[i].lon { c.toggle() }; j = i }
        return c
    }
}
public struct WorldShapes: Sendable {
    public let countries: [CountryShape]
    public static let shared = WorldShapes(Assets.url("World/countries.json").flatMap { try? Data(contentsOf: $0) } ?? Data("[]".utf8))
    public init(_ data: Data) {
        struct Raw: Decodable { let id: String, name: String, polys: [[[Double]]] }
        countries = ((try? JSONDecoder().decode([Raw].self, from: data)) ?? []).map { c in
            let p = c.polys.map { $0.map { r in stride(from: 0, to: r.count - 1, by: 2).map { LatLon(r[$0 + 1], r[$0]) } } }.flatMap(Self.unwrap)
            let all = p.flatMap { $0 }.flatMap { $0 }, la = all.map(\.lat), lo = all.map(\.lon)
            return CountryShape(id: c.id, name: c.name, polygons: p, box: (la.min() ?? 0, lo.min() ?? 0, la.max() ?? 0, lo.max() ?? 0))
        }
    }
    /// A shape that crosses the 180th meridian is drawn twice, once at each edge of the map, instead of as a stripe across it.
    static func unwrap(_ poly: [[LatLon]]) -> [[[LatLon]]] {
        guard let outer = poly.first, zip(outer, outer.dropFirst()).contains(where: { abs($0.lon - $1.lon) > 180 }) else { return [poly] }
        func roll(_ r: [LatLon]) -> [LatLon] { var off = 0.0, last = r.first?.lon ?? 0; return r.map { p in if p.lon - last > 180 { off -= 360 } else if last - p.lon > 180 { off += 360 }; last = p.lon; return LatLon(p.lat, p.lon + off) } }
        let r = poly.map(roll); guard let a = r[0].first, let b = r[0].last, abs(a.lon - b.lon) < 180 else { return [poly] }
        let low = r[0].map(\.lon).min() ?? 0, shift = low < -180 ? 360.0 : -360.0
        return [r, r.map { $0.map { LatLon($0.lat, $0.lon + shift) } }]
    }
    public func country(at p: LatLon) -> CountryShape? { countries.first { $0.contains(p) } }
}

public enum Sun {
    /// Where the sun is overhead, close enough for shading day and night.
    public static func overhead(_ d: Date = Date()) -> LatLon {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let day = Double(c.ordinality(of: .day, in: .year, for: d) ?? 1), p = c.dateComponents([.hour, .minute], from: d), h = Double(p.hour ?? 0) + Double(p.minute ?? 0) / 60
        let g = 2 * Double.pi / 365 * (day - 1 + (h - 12) / 24)
        let dec = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g) + 0.000907 * sin(2 * g)
        let eq = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
        return LatLon(dec * 180 / .pi, LatLon.wrap(-15 * (h - 12 + eq / 60)))
    }
}

extension Sun {
    /// The line between day and night: every place a quarter turn from where the sun is overhead.
    public static func edge(_ d: Date = Date()) -> [LatLon] {
        let s = overhead(d), a = s.lat * .pi / 180
        return stride(from: 0.0, to: 360, by: 3).map { deg in let b = deg * .pi / 180, la = asin(cos(a) * cos(b)); return LatLon(la * 180 / .pi, LatLon.wrap(s.lon + atan2(sin(b) * cos(a), -sin(a) * sin(la)) * 180 / .pi)) }
    }
}

/// The globe is an orthographic view. The Metal shader and the marker overlay use the same numbers.
public struct GlobeCamera: Sendable, Equatable {
    public var lat = 25.0, lon = -40.0, zoom = 1.0
    public init(lat: Double = 25, lon: Double = -40, zoom: Double = 1) { self.lat = lat; self.lon = lon; self.zoom = zoom }
    public func radius(_ s: CGSize) -> Double { Double(min(s.width, s.height)) * 0.44 * zoom }
    public func vector(_ p: LatLon) -> (x: Double, y: Double, z: Double) {
        let r = Double.pi / 180, a = p.lat * r, d = (p.lon - lon) * r, c = lat * r
        return (cos(a) * sin(d), cos(c) * sin(a) - sin(c) * cos(a) * cos(d), sin(c) * sin(a) + cos(c) * cos(a) * cos(d))
    }
    /// Nil when the place is on the far side.
    public func project(_ p: LatLon, in s: CGSize) -> CGPoint? {
        let v = vector(p); guard v.z > 0.02 else { return nil }
        let r = radius(s); return CGPoint(x: Double(s.width) / 2 + v.x * r, y: Double(s.height) / 2 - v.y * r)
    }
    public func place(at q: CGPoint, in s: CGSize) -> LatLon? {
        let r = radius(s), x = (Double(q.x) - Double(s.width) / 2) / r, y = (Double(s.height) / 2 - Double(q.y)) / r, h = x * x + y * y
        guard h < 1 else { return nil }
        let z = sqrt(1 - h), c = lat * .pi / 180, sinA = y * cos(c) + z * sin(c), k = z * cos(c) - y * sin(c)
        return LatLon(asin(max(-1, min(1, sinA))) * 180 / .pi, LatLon.wrap(lon + atan2(x, k) * 180 / .pi))
    }
    public mutating func drag(dx: Double, dy: Double, in s: CGSize) { let k = 57.3 / radius(s); lon = LatLon.wrap(lon - dx * k); lat = max(-89, min(89, lat + dy * k)) }
    public mutating func magnify(_ f: Double) { zoom = max(0.6, min(12, zoom * f)) }
}

public enum Projection: String, Sendable, CaseIterable, Codable { case naturalEarth, mercator
    public var label: String { self == .naturalEarth ? "Natural Earth" : "Mercator" }
    static let maxLat = 82.0
    /// x is -1...1 across the world; y uses the same unit, up is positive.
    func forward(_ p: LatLon) -> (Double, Double) {
        let l = p.lon / 180, a = p.lat * .pi / 180
        if self == .mercator { let b = max(-Self.maxLat, min(Self.maxLat, p.lat)) * .pi / 180; return (l, log(tan(.pi / 4 + b / 2)) / .pi) }
        let a2 = a * a, a4 = a2 * a2
        return (l * (0.8707 - 0.131979 * a2 + a4 * (-0.013791 + a4 * (0.003971 * a2 - 0.001529 * a4))), a * (1.007226 + a2 * (0.015085 + a4 * (-0.044475 + 0.028874 * a2 - 0.005916 * a4))) / .pi)
    }
    func inverse(_ x: Double, _ y: Double) -> LatLon? {
        if self == .mercator { guard abs(x) <= 1 else { return nil }; return LatLon((2 * atan(exp(y * .pi)) - .pi / 2) * 180 / .pi, x * 180) }
        var lo = -90.0, hi = 90.0
        guard abs(y) <= forward(LatLon(90, 0)).1 else { return nil }
        for _ in 0..<40 { let m = (lo + hi) / 2; if forward(LatLon(m, 0)).1 < y { lo = m } else { hi = m } }
        let w = forward(LatLon(lo, 180)).0, l = x / w
        return abs(l) <= 1 ? LatLon(lo, l * 180) : nil
    }
}
public struct MapCamera: Sendable, Equatable {
    public var x = 0.0, y = 0.08, zoom = 1.0, projection = Projection.naturalEarth
    public init(projection: Projection = .naturalEarth) { self.projection = projection }
    public func scale(_ s: CGSize) -> Double { let half = projection == .mercator ? 0.8 : 0.52; return min(Double(s.width) / 1.78, Double(s.height) / (2 * half)) * zoom }
    public func project(_ p: LatLon, in s: CGSize) -> CGPoint { let f = projection.forward(p), k = scale(s); return CGPoint(x: Double(s.width) / 2 + (f.0 - x) * k, y: Double(s.height) / 2 - (f.1 - y) * k) }
    public func place(at q: CGPoint, in s: CGSize) -> LatLon? { let k = scale(s); return projection.inverse((Double(q.x) - Double(s.width) / 2) / k + x, (Double(s.height) / 2 - Double(q.y)) / k + y) }
    public mutating func drag(dx: Double, dy: Double, in s: CGSize) { let k = scale(s); x = max(-1, min(1, x - dx / k)); y = max(-0.8, min(0.8, y + dy / k)) }
    public mutating func magnify(_ f: Double) { zoom = max(0.8, min(24, zoom * f)) }
    public mutating func show(_ b: (s: Double, w: Double, n: Double, e: Double)) {
        let a = projection.forward(LatLon(b.s, b.w)), c = projection.forward(LatLon(b.n, b.e))
        x = (a.0 + c.0) / 2; y = (a.1 + c.1) / 2; zoom = max(1, min(10, 0.9 / max(abs(c.0 - a.0), abs(c.1 - a.1) * 1.6, 0.08)))
    }
}
