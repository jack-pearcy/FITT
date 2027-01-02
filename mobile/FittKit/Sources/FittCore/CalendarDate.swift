import Foundation

/// A day with no time and no zone, matching a Java `LocalDate`. The API sends
/// and accepts it as `yyyy-MM-dd`.
public struct CalendarDate: Codable, Comparable, Hashable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on in `calendar`. The default is the Gregorian calendar in
    /// the device time zone, since the API means Gregorian whatever the user's settings.
    public init(_ date: Date, calendar: Calendar = CalendarDate.gregorian) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    public init?(iso: String) {
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    public static var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// The Gregorian calendar in UTC. The server works out "today" in UTC, so a
    /// rule that must agree with it to the day (the minimum age) uses this.
    public static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    public var iso: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Midnight at the start of this day, or nil when the day does not exist.
    public func date(in calendar: Calendar = CalendarDate.gregorian) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// The day this many days later, or earlier when negative.
    public func adding(days: Int) -> CalendarDate {
        // UTC has no clock changes, so a day there is always 24 hours.
        let calendar = CalendarDate.utc
        guard let start = date(in: calendar), let moved = calendar.date(byAdding: .day, value: days, to: start) else { return self }
        return CalendarDate(moved, calendar: calendar)
    }

    /// "Today", "Yesterday", "Tomorrow", or else the weekday and date, such as
    /// "Fri, Jan 1". A day of another year says which.
    public func relativeText(to today: CalendarDate) -> String {
        if self == today { return "Today" }
        if self == today.adding(days: -1) { return "Yesterday" }
        if self == today.adding(days: 1) { return "Tomorrow" }
        let style = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
        return text(year == today.year ? style : style.year())
    }

    /// In the user's language, whatever calendar their phone uses.
    func text(_ style: Date.FormatStyle) -> String {
        guard let date = date() else { return iso }
        var style = style
        style.calendar = CalendarDate.gregorian
        style.timeZone = CalendarDate.gregorian.timeZone
        return date.formatted(style)
    }

    public static func < (lhs: CalendarDate, rhs: CalendarDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let value = CalendarDate(iso: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected yyyy-MM-dd, got \(text)")
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(iso)
    }
}
