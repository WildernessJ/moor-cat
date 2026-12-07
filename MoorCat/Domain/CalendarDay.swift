import Foundation

/// A Gregorian civil date with no time and no zone. Meerkat's dates are Gregorian whatever
/// calendar the phone uses; only the zone comes from the device, and only in `init(_:in:)`.
struct CalendarDay: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init(_ year: Int, _ month: Int, _ day: Int) {
        precondition((1...12).contains(month) && (1...daysIn(month: month, year: year)).contains(day),
                     "not a calendar date: \(year)-\(month)-\(day)")
        self.year = year
        self.month = month
        self.day = day
    }

    init(_ instant: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: instant)
        self.init(parts.year!, parts.month!, parts.day!)
    }

    static func < (a: Self, b: Self) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    /// Counted on a UTC calendar, so a daylight saving change can't make a day 23 or 25 hours.
    func days(until later: CalendarDay) -> Int {
        Self.utc.dateComponents([.day], from: utcMidnight, to: later.utcMidnight).day!
    }

    /// Formatted in UTC, the zone the day's instant is built in, so the day shown is this day.
    func formatted(_ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = .gmt
        return utcMidnight.formatted(style)
    }

    private var utcMidnight: Date {
        Self.utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
}
