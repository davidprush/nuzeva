import Foundation
import NuzevaCore

public enum HazardKind: String, Codable, Sendable, CaseIterable { case quake, volcano, storm
    public var label: String { switch self { case .quake: return "Earthquakes"; case .volcano: return "Volcanoes"; case .storm: return "Storms" } } }
public enum Severity: Int, Codable, Sendable, Comparable { case low = 1, elevated, severe; public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue } }
public struct TrackPoint: Codable, Sendable, Equatable { public var lat: Double, lon: Double, at: Date?, forecast: Bool, wind: Double? }

public struct Hazard: Codable, Sendable, Identifiable, Equatable {
    public var id: String, kind: HazardKind, source: String, title: String, place: String, lat: Double, lon: Double, at: Date
    public var magnitude: Double?, depthKm: Double?, windKt: Double?, pressure: Double?, level: String, severity: Severity, url: String
    public var track: [TrackPoint] = [], cone: [[[Double]]] = [], alsoFrom: [String] = []
    public init(id: String, kind: HazardKind, source: String, title: String, place: String, lat: Double, lon: Double, at: Date, magnitude: Double? = nil, depthKm: Double? = nil, windKt: Double? = nil, pressure: Double? = nil, level: String = "", severity: Severity, url: String) {
        self.id = id; self.kind = kind; self.source = source; self.title = title; self.place = place; self.lat = lat; self.lon = lon; self.at = at; self.magnitude = magnitude; self.depthKm = depthKm; self.windKt = windKt; self.pressure = pressure; self.level = level; self.severity = severity; self.url = url
    }
    public var measure: String {
        switch kind { case .quake: return magnitude.map { String(format: "M %.1f", $0) } ?? "quake"; case .storm: return windKt.map { "\(Int($0)) kt" } ?? (level.isEmpty ? "storm" : level); case .volcano: return level.isEmpty ? "active" : level.lowercased() }
    }
}

public struct HazardSource: Sendable, Identifiable { public let id: String, kind: HazardKind, name: String, page: String
    public static let all = [
        HazardSource(id: "usgs", kind: .quake, name: "USGS earthquakes", page: "https://earthquake.usgs.gov"), HazardSource(id: "emsc", kind: .quake, name: "EMSC", page: "https://www.seismicportal.eu"), HazardSource(id: "gfz", kind: .quake, name: "GFZ GEOFON", page: "https://geofon.gfz.de"),
        HazardSource(id: "usgs-hans", kind: .volcano, name: "USGS volcanoes", page: "https://volcanoes.usgs.gov"), HazardSource(id: "gvp", kind: .volcano, name: "Smithsonian weekly report", page: "https://volcano.si.edu"), HazardSource(id: "eonet-volcanoes", kind: .volcano, name: "NASA EONET volcanoes", page: "https://eonet.gsfc.nasa.gov"),
        HazardSource(id: "gdacs-tc", kind: .storm, name: "GDACS cyclones", page: "https://www.gdacs.org"), HazardSource(id: "nhc", kind: .storm, name: "NOAA NHC", page: "https://www.nhc.noaa.gov"), HazardSource(id: "eonet-storms", kind: .storm, name: "NASA EONET storms", page: "https://eonet.gsfc.nasa.gov")]
    func url(_ now: Date) -> String {
        let day = { (n: Double) in Clock.iso(now.addingTimeInterval(-n * 86400)).prefix(10) }
        switch id {
        case "usgs": return "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_month.geojson"
        case "emsc": return "https://seismicportal.eu/fdsnws/event/1/query?format=json&orderby=time&limit=500&minmag=4&starttime=\(day(8))"
        case "gfz": return "https://geofon.gfz.de/fdsnws/event/1/query?format=text&orderby=time&limit=500&minmag=4.5&starttime=\(day(8))"
        case "usgs-hans": return "https://volcanoes.usgs.gov/hans-public/api/volcano/getCapElevated"
        case "gvp": return "https://volcano.si.edu/news/WeeklyVolcanoRSS.xml"
        case "eonet-volcanoes": return "https://eonet.gsfc.nasa.gov/api/v3/events?category=volcanoes&status=open&days=60"
        case "gdacs-tc": return "https://www.gdacs.org/gdacsapi/api/events/geteventlist/SEARCH?eventlist=TC&fromdate=\(day(14))&todate=\(day(-1))"
        case "nhc": return "https://www.nhc.noaa.gov/CurrentStorms.json"
        default: return "https://eonet.gsfc.nasa.gov/api/v3/events?category=severeStorms&status=open&days=30"
        }
    }
}

public enum HazardParser {
    static func ok(_ la: Double?, _ lo: Double?) -> Bool { guard let la, let lo else { return false }; return abs(la) <= 90 && abs(lo) <= 180 && !(la == 0 && lo == 0) }
    static func quake(_ m: Double?) -> Severity { (m ?? 0) >= 6.5 ? .severe : (m ?? 0) >= 5 ? .elevated : .low }
    static func storm(_ kt: Double?) -> Severity { (kt ?? 0) >= 64 ? .severe : (kt ?? 0) >= 34 ? .elevated : .low }
    static func alert(_ s: String) -> Severity { let u = s.uppercased(); return u.contains("RED") || u.contains("WARNING") ? .severe : u.contains("ORANGE") || u.contains("WATCH") ? .elevated : .low }

    public static func parse(_ data: Data, source: HazardSource, now: Date = Date()) throws -> [Hazard] {
        switch source.id {
        case "gfz": return text(String(decoding: data, as: UTF8.self))
        case "gvp": return weekly(String(decoding: data, as: UTF8.self), now: now)
        case "gdacs-tc" where data.isEmpty: return []
        default: break
        }
        let j = try JSON.parse(data)
        switch source.id {
        case "usgs":
            return j["features"]?.array.compactMap { f in
                let c = f["geometry"]?["coordinates"], p = f["properties"] ?? .null
                guard ok(c?[1]?.double, c?[0]?.double), let t = p["time"]?.double, p["type"]?.string ?? "earthquake" == "earthquake" else { return nil }
                let m = p["mag"]?.double, place = p["place"]?.string ?? ""
                return Hazard(id: "usgs:\(f["id"]?.text ?? "")", kind: .quake, source: "usgs", title: place, place: place, lat: c![1]!.double!, lon: c![0]!.double!, at: Date(timeIntervalSince1970: t / 1000), magnitude: m, depthKm: c?[2]?.double, level: p["alert"]?.string ?? "", severity: max(quake(m), alert(p["alert"]?.string ?? "")), url: p["url"]?.string ?? source.page)
            } ?? []
        case "emsc":
            return j["features"]?.array.compactMap { f in
                let p = f["properties"] ?? .null
                guard ok(p["lat"]?.double, p["lon"]?.double), let t = Clock.date(p["time"]?.string) else { return nil }
                let place = (p["flynn_region"]?.string ?? "").capitalized, m = p["mag"]?.double, id = p["unid"]?.text ?? ""
                return Hazard(id: "emsc:\(id)", kind: .quake, source: "emsc", title: place, place: place, lat: p["lat"]!.double!, lon: p["lon"]!.double!, at: t, magnitude: m, depthKm: p["depth"]?.double, severity: quake(m), url: "https://www.seismicportal.eu/eventdetails.html?unid=\(id)")
            } ?? []
        case "usgs-hans":
            return j.array.compactMap { v in
                guard ok(v["latitude"]?.double, v["longitude"]?.double) else { return nil }
                let l = "\(v["color_code"]?.text ?? "") / \(v["alert_level"]?.text ?? "")", n = v["volcano_name_appended"]?.text ?? "Volcano"
                return Hazard(id: "hans:\(v["vnum"]?.text ?? n)", kind: .volcano, source: "usgs-hans", title: n, place: v["obs_fullname"]?.text ?? "", lat: v["latitude"]!.double!, lon: v["longitude"]!.double!, at: Clock.date(v["sent_date_cap"]?.string) ?? now, level: v["color_code"]?.text ?? "", severity: alert(l), url: "https://volcanoes.usgs.gov/volcanoes/")
            }
        case "nhc":
            return j["activeStorms"]?.array.compactMap { s in
                guard ok(s["latitudeNumeric"]?.double, s["longitudeNumeric"]?.double) else { return nil }
                let w = s["intensity"]?.double, n = s["name"]?.text ?? "Storm"
                return Hazard(id: "nhc:\(s["id"]?.text ?? n)", kind: .storm, source: "nhc", title: n, place: "", lat: s["latitudeNumeric"]!.double!, lon: s["longitudeNumeric"]!.double!, at: Clock.date(s["lastUpdate"]?.string) ?? now, windKt: w, pressure: s["pressure"]?.double, level: s["classification"]?.text ?? "", severity: storm(w), url: s["publicAdvisory"]?["url"]?.string ?? source.page)
            } ?? []
        case "gdacs-tc":
            return j["features"]?.array.compactMap { f in
                let p = f["properties"] ?? .null, c = f["geometry"]?["coordinates"]
                guard ok(c?[1]?.double, c?[0]?.double), p["iscurrent"]?.text != "false" else { return nil }
                let kmh = p["severitydata"]?["severity"]?.double, kt = kmh.map { ($0 / 1.852).rounded() }, n = p["eventname"]?.text ?? p["name"]?.text ?? "Cyclone"
                return Hazard(id: "gdacs:\(p["eventid"]?.text ?? n)", kind: .storm, source: "gdacs-tc", title: n.isEmpty ? "Tropical cyclone" : n, place: p["country"]?.text ?? "", lat: c![1]!.double!, lon: c![0]!.double!, at: Clock.date(p["datemodified"]?.string ?? p["todate"]?.string) ?? now, windKt: kt, level: p["alertlevel"]?.text ?? "", severity: max(storm(kt), alert(p["alertlevel"]?.text ?? "")), url: p["url"]?["report"]?.string ?? source.page)
            } ?? []
        default:
            let volcano = source.kind == .volcano
            return j["events"]?.array.compactMap { e in
                let g = (e["geometry"]?.array ?? []).filter { $0["type"]?.string == "Point" && ok($0["coordinates"]?[1]?.double, $0["coordinates"]?[0]?.double) }
                guard let last = g.last else { return nil }
                let w = volcano ? nil : last["magnitudeValue"]?.double
                var h = Hazard(id: "eonet:\(e["id"]?.text ?? "")", kind: source.kind, source: source.id, title: (e["title"]?.text ?? "").replacing(pattern: #"\s*Volcano.*$"#, with: volcano ? " Volcano" : "$0"), place: "", lat: last["coordinates"]![1]!.double!, lon: last["coordinates"]![0]!.double!, at: Clock.date(last["date"]?.string) ?? now, windKt: w, severity: volcano ? .elevated : storm(w), url: e["sources"]?[0]?["url"]?.string ?? source.page)
                if !volcano { h.track = g.map { TrackPoint(lat: $0["coordinates"]![1]!.double!, lon: $0["coordinates"]![0]!.double!, at: Clock.date($0["date"]?.string), forecast: false, wind: $0["magnitudeValue"]?.double) } }
                return h
            } ?? []
        }
    }
    static func text(_ s: String) -> [Hazard] {
        s.split(separator: "\n").filter { !$0.hasPrefix("#") }.compactMap { l in
            let c = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard c.count >= 13, let la = Double(c[2]), let lo = Double(c[3]), ok(la, lo), let t = Clock.date(c[1].hasSuffix("Z") ? c[1] : c[1] + "Z") else { return nil }
            let m = Double(c[10])
            return Hazard(id: "gfz:\(c[0])", kind: .quake, source: "gfz", title: c[12], place: c[12], lat: la, lon: lo, at: t, magnitude: m, depthKm: Double(c[4]), severity: quake(m), url: "https://geofon.gfz.de/eqinfo/event.php?id=\(c[0])")
        }
    }
    static func weekly(_ s: String, now: Date) -> [Hazard] {
        s.matches("(?s)<item>(.*?)</item>").compactMap { m in
            func tag(_ n: String) -> String { m[1].matches("(?s)<\(n)[^>]*>(?:<!\\[CDATA\\[)?(.*?)(?:\\]\\]>)?</\(n)>").first?[1].trimmed ?? "" }
            let p = tag("georss:point").split(separator: " ").compactMap { Double($0) }, t = tag("title")
            guard p.count == 2, ok(p[0], p[1]) else { return nil }
            let n = t.components(separatedBy: " - ").first ?? t, fresh = t.localizedCaseInsensitiveContains("new")
            return Hazard(id: "gvp:\(n)", kind: .volcano, source: "gvp", title: n, place: "", lat: p[0], lon: p[1], at: Clock.parse(tag("pubDate"), "EEE, d MMM yyyy HH:mm:ss Z") ?? now, level: fresh ? "NEW" : "ONGOING", severity: fresh ? .elevated : .low, url: tag("link").hasPrefix("http") ? tag("link") : "https://volcano.si.edu/reports_weekly.cfm")
        }
    }

    public static func km(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let r = Double.pi / 180, dl = (b.0 - a.0) * r, dn = (b.1 - a.1) * r, h = sin(dl / 2) * sin(dl / 2) + cos(a.0 * r) * cos(b.0 * r) * sin(dn / 2) * sin(dn / 2)
        return 12742 * asin(min(1, sqrt(h)))
    }
    /// One event reported by several agencies becomes one entry. Earlier sources in the list are preferred.
    public static func merge(_ lists: [[Hazard]]) -> [Hazard] {
        var out: [Hazard] = []
        for h in lists.flatMap({ $0 }) {
            let i = out.firstIndex { o in
                guard o.kind == h.kind, o.source != h.source else { return false }
                let d = km((o.lat, o.lon), (h.lat, h.lon))
                switch h.kind {
                case .quake: return abs(o.at.timeIntervalSince(h.at)) < 90 && d < 200 && abs((o.magnitude ?? 0) - (h.magnitude ?? 0)) < 1.2
                case .volcano: return d < 25
                case .storm: return d < 450
                }
            }
            guard let i else { out.append(h); continue }
            out[i].alsoFrom.append(h.source)
            if out[i].track.isEmpty { out[i].track = h.track }; if out[i].cone.isEmpty { out[i].cone = h.cone }
            if out[i].windKt == nil { out[i].windKt = h.windKt }; if out[i].pressure == nil { out[i].pressure = h.pressure }
            out[i].severity = max(out[i].severity, h.severity)
        }
        return out.sorted { $0.at > $1.at }
    }
    /// GDACS forecast cone and track for one storm.
    public static func geometry(_ data: Data) -> (track: [TrackPoint], cone: [[[Double]]]) {
        guard let j = try? JSON.parse(data) else { return ([], []) }
        var t: [TrackPoint] = [], cone: [[[Double]]] = []
        for f in j["features"]?.array ?? [] {
            let cls = f["properties"]?["Class"]?.text ?? "", g = f["geometry"]
            if cls.hasPrefix("Poly_Cones"), g?["type"]?.string == "Polygon" { for r in g?["coordinates"]?.array ?? [] { cone.append(r.array.map { $0.array.compactMap(\.double) }.filter { $0.count >= 2 }) } }
            if cls.hasPrefix("Point_"), let la = g?["coordinates"]?[1]?.double, let lo = g?["coordinates"]?[0]?.double, ok(la, lo) {
                let at = Clock.date(f["properties"]?["trackdate"]?.string)
                t.append(TrackPoint(lat: la, lon: lo, at: at, forecast: at.map { $0 > Date() } ?? false, wind: nil))
            }
        }
        return (t.sorted { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }, cone)
    }
}

public struct HazardResult: Sendable { public var events: [Hazard] = [], ok: [String] = [], failed: [String: String] = [:] }
public enum HazardFetcher {
    public static func fetch(enabled: [String] = [], http: HTTPFetching = HTTPClient.shared, now: Date = Date()) async -> HazardResult {
        let sources = HazardSource.all.filter { enabled.isEmpty || enabled.contains($0.id) }
        var got: [String: [Hazard]] = [:], r = HazardResult()
        await withTaskGroup(of: (HazardSource, Result<[Hazard], Error>).self) { g in
            for s in sources { g.addTask { do { return (s, .success(try HazardParser.parse(try await http.get(s.url(now), headers: ["Accept": "application/json, text/xml, */*"]), source: s, now: now))) } catch { return (s, .failure(error)) } } }
            for await (s, x) in g { switch x { case .success(let l): got[s.id] = l; r.ok.append(s.id); case .failure(let e): r.failed[s.id] = e.localizedDescription } }
        }
        var list = HazardParser.merge(sources.compactMap { got[$0.id] })
        for i in list.indices where list[i].source == "gdacs-tc" {
            let id = list[i].id.replacingOccurrences(of: "gdacs:", with: "")
            if let d = try? await http.get("https://www.gdacs.org/gdacsapi/api/polygons/getgeometry?eventtype=TC&eventid=\(id)", headers: [:]) { let g = HazardParser.geometry(d); if !g.track.isEmpty { list[i].track = g.track }; list[i].cone = g.cone }
        }
        r.events = list
        return r
    }
    /// Region text: empty means anywhere, "lat,lon,km" is a circle, anything else is matched against the place name.
    public static func inRegion(_ h: Hazard, _ region: String) -> Bool {
        let t = region.trimmed; if t.isEmpty { return true }
        let n = t.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if n.count == 3 { return HazardParser.km((n[0], n[1]), (h.lat, h.lon)) <= n[2] }
        let blob = "\(h.title) \(h.place)".lowercased()
        return t.lowercased().split(separator: ",").contains { blob.contains($0.trimmingCharacters(in: .whitespaces)) }
    }
}
