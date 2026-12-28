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

    func adding(days: Int) -> CalendarDay {
        CalendarDay(Self.utc.date(byAdding: .day, value: days, to: utcMidnight)!, in: .gmt)
    }

    /// Formatted in UTC, the zone the day's instant is built in, so the day shown is this day.
    func formatted(_ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = .gmt
        return utcMidnight.formatted(style)
    }

    /// How a list names this day when it is `daysAway` days from today, for the days to come.
    func upcomingText(daysAway: Int) -> String {
        switch daysAway {
        case 0: "Today"
        case 1: "Tomorrow"
        default: formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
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

func daysIn(month: Int, year: Int?) -> Int {
    switch month {
    case 2:
        guard let year else { return 29 }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        return leap ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
}
