import Foundation

/// A birthday as Meerkat stores it: `YYYY-MM-DD`, or `--MM-DD` when the year is unknown.
/// Only real calendar dates are representable; anything else Meerkat holds (CardDAV can store
/// any string, the validator accepts `2023-02-30`) parses to nil and shows as no birthday.
struct PartialDate: Hashable, Sendable {
    let year: Int?
    let month: Int
    let day: Int

    init?(meerkat raw: String) {
        let s = Array(raw.trimmingCharacters(in: .whitespaces).utf8)
        func number(_ range: Range<Int>) -> Int? { asciiDecimal(s[range]) }
        let dash = UInt8(ascii: "-")
        let year: Int?
        let rest: Int
        if s.count == 10, s[4] == dash, s[7] == dash, let y = number(0..<4) {
            year = y
            rest = 5
        } else if s.count == 7, s[0] == dash, s[1] == dash, s[4] == dash {
            year = nil
            rest = 2
        } else {
            return nil
        }
        guard let month = number(rest..<rest + 2), let day = number(rest + 3..<rest + 5),
              (1...12).contains(month),
              (1...daysIn(month: month, year: year)).contains(day)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// A picked day, with or without its year.
    init(_ day: CalendarDay, yearKnown: Bool) {
        year = yearKnown ? day.year : nil
        month = day.month
        self.day = day.day
    }

    /// The inverse of `init?(meerkat:)`.
    var meerkatString: String {
        let monthDay = String(format: "%02d-%02d", month, day)
        guard let year else { return "--" + monthDay }
        return String(format: "%04d-", year) + monthDay
    }

    /// Completed years on `date`; nil when the year is unknown or `date` is before this date.
    func age(on date: CalendarDay) -> Int? {
        guard let year else { return nil }
        let reached = (date.month, date.day) >= (month, day)
        let age = date.year - year - (reached ? 0 : 1)
        return age >= 0 ? age : nil
    }
}

/// The day to which a person's age counts.
enum AgeReference: Hashable, Sendable {
    case today
    case death(CalendarDay)
    /// Deceased, with no date of death or one with no year.
    case unknown
}

extension PartialDate {
    /// The first day on or after `today` this date is celebrated. A Feb 29 birthday falls on
    /// Mar 1 in a common year, the day `age(on:)` counts the year as reached.
    func nextOccurrence(onOrAfter today: CalendarDay) -> CalendarDay {
        func on(_ year: Int) -> CalendarDay {
            day <= daysIn(month: month, year: year) ? CalendarDay(year, month, day) : CalendarDay(year, month + 1, 1)
        }
        let thisYear = on(today.year)
        return thisYear >= today ? thisYear : on(today.year + 1)
    }

    /// The age reached on `date`; nil when the year is unknown or the result is under 1.
    func turning(on date: CalendarDay) -> Int? {
        year.map { date.year - $0 }.flatMap { $0 >= 1 ? $0 : nil }
    }
}

func asciiDecimal(_ bytes: ArraySlice<UInt8>) -> Int? {
    var n = 0
    for byte in bytes {
        guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
        n = n * 10 + Int(byte - UInt8(ascii: "0"))
    }
    return n
}
