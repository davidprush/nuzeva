import Foundation
import NuzevaCore

public enum YTTDays {
    public static let all = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    public static let short = ["mon": "Mon", "tue": "Tue", "wed": "Wed", "thu": "Thu", "fri": "Fri", "sat": "Sat", "sun": "Sun"]
    /// Calendar weekday (1 = Sunday) to name.
    static func name(_ weekday: Int) -> String { ["sun", "mon", "tue", "wed", "thu", "fri", "sat"][(weekday - 1 + 7) % 7] }
}

public enum YTTSchedule {
    public static let minEvery = 15, maxEvery = 10080

    /// "HH:MM" to minutes after midnight.
    public static func minutes(_ s: String) -> Int? {
        let m = s.trimmed.matches(#"^(\d{1,2}):(\d\d)$"#).first
        guard let m, let h = Int(m[1]), let mi = Int(m[2]), h < 24, mi < 60 else { return nil }
        return h * 60 + mi
    }
    public static func hhmm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
    public static func parseTimes(_ s: String) -> [String]? {
        let parts = s.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init).filter { !$0.isEmpty }
        let mins = parts.compactMap(minutes); guard !parts.isEmpty, mins.count == parts.count else { return nil }
        return Array(Set(mins)).sorted().map(hhmm)
    }

    /// Checks an edited schedule. Returns the cleaned source or a reason.
    public static func check(_ s: YTTSource) -> Result<YTTSource, NuzevaError> {
        var x = s
        guard ["interval", "clock", "window"].contains(x.mode) else { return .failure(NuzevaError("The mode must be Interval, Clock or Window.")) }
        let usesEvery = x.mode == "interval" || (x.mode == "window" && x.windowBy != "times")
        if usesEvery, !(minEvery...maxEvery).contains(x.everyMinutes) { return .failure(NuzevaError("Every must be \(minEvery) to \(maxEvery) minutes.")) }
        if x.mode == "clock" || (x.mode == "window" && x.windowBy == "times") {
            guard let t = parseTimes(x.times.joined(separator: ",")), !t.isEmpty else { return .failure(NuzevaError("Times must look like 07:30, 18:00.")) }
            x.times = t
        }
        if x.mode == "window" {
            guard let a = minutes(x.windowStart), let b = minutes(x.windowEnd) else { return .failure(NuzevaError("Window times must look like 08:00.")) }
            guard a != b else { return .failure(NuzevaError("The window must start and end at different times.")) }
            x.windowStart = hhmm(a); x.windowEnd = hhmm(b)
        }
        if x.mode != "interval" {
            guard TimeZone(identifier: x.timezone.trimmed) != nil else { return .failure(NuzevaError("\(x.timezone) is not a time zone name, such as America/New_York.")) }
            x.timezone = x.timezone.trimmed
            x.days = YTTDays.all.filter { x.days.contains($0) }
        }
        return .success(x)
    }

    static func calendar(_ tz: String) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: tz) ?? .current; return c }
    static func dayAllowed(_ d: Date, _ days: [String], _ cal: Calendar) -> Bool { days.isEmpty || days.contains(YTTDays.name(cal.component(.weekday, from: d))) }
    static func inWindow(_ m: Int, _ a: Int, _ b: Int) -> Bool { a < b ? (m >= a && m < b) : (m >= a || m < b) }

    /// The run times from FROM (exclusive) to TO (inclusive), in order. Interval runs count from the last run.
    public static func runs(_ s: YTTSource, after from: Date, through to: Date, anchor: Date?) -> [Date] {
        guard to > from else { return [] }
        var out: [Date] = []
        if s.mode == "interval" || (s.mode == "window" && s.windowBy != "times") {
            let step = Double(max(YTTSchedule.minEvery, s.everyMinutes)) * 60
            var t = (anchor ?? from).addingTimeInterval(step)
            if t <= from { let n = ((from.timeIntervalSince(t)) / step).rounded(.down) + 1; t = t.addingTimeInterval(n * step) }
            let cal = calendar(s.timezone), a = minutes(s.windowStart) ?? 0, b = minutes(s.windowEnd) ?? 0
            while t <= to, out.count < 5000 {
                if s.mode == "interval" { out.append(t) }
                else { let m = cal.component(.hour, from: t) * 60 + cal.component(.minute, from: t); if inWindow(m, a, b), dayAllowed(t, s.days, cal) { out.append(t) } }
                t = t.addingTimeInterval(step)
            }
            return out
        }
        let cal = calendar(s.timezone), times = s.times.compactMap(minutes)
        let a = minutes(s.windowStart) ?? 0, b = minutes(s.windowEnd) ?? 0
        var day = cal.startOfDay(for: from.addingTimeInterval(-86400))
        while day <= to.addingTimeInterval(86400), out.count < 5000 {
            if dayAllowed(day, s.days, cal) {
                for m in times where s.mode != "window" || inWindow(m, a, b) {
                    // Build the wall-clock time in the schedule's zone; a missing hour on a clock change is skipped.
                    var c = cal.dateComponents([.year, .month, .day], from: day); c.hour = m / 60; c.minute = m % 60; c.second = 0
                    guard let t = cal.date(from: c), cal.component(.hour, from: t) == m / 60, cal.component(.minute, from: t) == m % 60 else { continue }
                    if t > from, t <= to { out.append(t) }
                }
            }
            guard let n = cal.date(byAdding: .day, value: 1, to: day) else { break }; day = n
        }
        return out.sorted()
    }

    /// True when a scheduled time passed after the last run (or after the schedule was switched on).
    public static func isDue(_ s: YTTSource, now: Date, since: Date? = nil) -> Bool {
        guard s.scheduleOn, !s.paused else { return false }
        let from = s.lastRun ?? since ?? s.addedAt
        if s.mode == "interval", s.lastRun == nil, since == nil { return true }
        return !runs(s, after: from, through: now, anchor: s.lastRun ?? since ?? s.addedAt).isEmpty
    }

    public static func next(_ s: YTTSource, now: Date) -> Date? {
        guard s.scheduleOn, !s.paused else { return nil }
        if s.mode == "interval", s.lastRun == nil { return now }
        let horizon = now.addingTimeInterval(86400 * 15)
        return runs(s, after: now, through: horizon, anchor: s.lastRun ?? s.addedAt).first
    }

    public static func summary(_ s: YTTSource) -> String {
        let days = s.days.isEmpty || s.days.count == 7 ? "" : " on " + YTTDays.all.filter { s.days.contains($0) }.map { YTTDays.short[$0] ?? $0 }.joined(separator: " ")
        switch s.mode {
        case "clock": return "At \(s.times.joined(separator: ", "))\(days) \u{00B7} \(s.timezone)"
        case "window": return s.windowBy == "times" ? "\(s.windowStart)\u{2013}\(s.windowEnd), at \(s.times.joined(separator: ", "))\(days) \u{00B7} \(s.timezone)" : "\(s.windowStart)\u{2013}\(s.windowEnd), every \(s.everyMinutes) min\(days) \u{00B7} \(s.timezone)"
        default: return "Every \(s.everyMinutes) min"
        }
    }
}
