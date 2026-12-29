import Foundation

/// Civil dates always travel in the household's calendar, even when a phone is travelling.
struct HomeClock: Sendable, Hashable {
    let timezone: TimeZone
    let today: String
    let weekStart: String
    init(timezone: TimeZone, today: String, weekStart: String) {
        self.timezone = timezone
        self.today = today
        self.weekStart = weekStart
    }
    var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        cal.firstWeekday = 2
        return cal
    }
    static func instant(_ string: String?) -> Date? {
        guard let string else { return nil }
        guard string.contains("T") else { return nil }
        return (try? fractionalInstant.parse(string)) ?? (try? Date(string, strategy: .iso8601))
    }
    private static let fractionalInstant = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    static func timestamp(_ date: Date) -> String { fractionalInstant.format(date) }
    static func padded(_ n: Int) -> String { String(format: "%02d", n) }
    func date(_ day: String, at time: String = "12:00") -> Date {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let hours = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3, hours.count == 2 else { return .distantPast }
        return calendar.date(
            from: DateComponents(
                year: parts[0], month: parts[1], day: parts[2],
                hour: hours[0], minute: hours[1])) ?? .distantPast
    }
    func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    func adding(_ days: Int, to day: String) -> String {
        key(calendar.date(byAdding: .day, value: days, to: date(day)) ?? date(day))
    }
    func monday(_ day: String) -> String {
        adding(-((calendar.component(.weekday, from: date(day)) + 5) % 7), to: day)
    }
    func timeKey(_ date: Date) -> String {
        Self.padded(calendar.component(.hour, from: date)) + ":"
            + Self.padded(calendar.component(.minute, from: date))
    }
    func format(_ value: Date, _ format: Date.FormatStyle) -> String {
        var style = format
        style.timeZone = timezone
        style.calendar = calendar
        return value.formatted(style)
    }
    func dayLabel(_ day: String) -> String { format(date(day), .dateTime.weekday().day().month()) }
    func time(_ date: Date) -> String { format(date, .dateTime.hour().minute()) }
    func time(_ value: String) -> String {
        if let d = Self.instant(value) { return time(d) }
        if value.wholeMatch(of: /[0-2][0-9]:[0-5][0-9]/) != nil { return time(date(today, at: value)) }
        return "—"
    }
    func stamp(_ value: String?) -> String {
        guard let d = Self.instant(value) else { return "—" }
        return format(d, .dateTime.day().month().hour().minute())
    }
}
