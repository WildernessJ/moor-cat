import Foundation

/// The start or end of a period, such as a job, as Meerkat stores it: `YYYY`, `YYYY-MM` or
/// `YYYY-MM-DD`. Only real calendar dates parse (`2019-13` and `2019-02-30` are nil), as in
/// Meerkat's sort, which reads its dates with Go's `time.Parse` and gives such a date no sort key.
enum PeriodDate: Hashable, Sendable {
    case year(Int)
    case month(year: Int, month: Int)
    case day(year: Int, month: Int, day: Int)

    /// Strict, like Go's `time.Parse`: no trimming, ASCII digits only. `""` is nil (unknown).
    init?(meerkat raw: String) {
        let s = Array(raw.utf8)
        let dash = UInt8(ascii: "-")
        guard [4, 7, 10].contains(s.count), let year = asciiDecimal(s[0..<4]) else { return nil }
        if s.count == 4 {
            self = .year(year)
            return
        }
        guard s[4] == dash, let month = asciiDecimal(s[5..<7]), (1...12).contains(month) else { return nil }
        if s.count == 7 {
            self = .month(year: year, month: month)
            return
        }
        guard s[7] == dash, let day = asciiDecimal(s[8..<10]),
              (1...daysIn(month: month, year: year)).contains(day)
        else { return nil }
        self = .day(year: year, month: month, day: day)
    }

    var meerkatString: String {
        switch self {
        case .year(let year): String(format: "%04d", year)
        case .month(let year, let month): String(format: "%04d-%02d", year, month)
        case .day(let year, let month, let day): String(format: "%04d-%02d-%02d", year, month, day)
        }
    }
}

/// How a period ends. Meerkat's only test for "current" is `end_date == ""`: any other string ends
/// it, even one that isn't a date.
enum PeriodEnd: Hashable, Sendable {
    case current
    case ended(PeriodDate?)

    init(meerkat raw: String) {
        self = raw.isEmpty ? .current : .ended(PeriodDate(meerkat: raw))
    }
}

/// When a relationship began and ended. From Meerkat 2.0; 1.8.0 has no dates on a relationship.
struct Period: Hashable, Sendable {
    /// Nil is no start, and also a stored start that is no date.
    var start: PeriodDate?
    var end: PeriodEnd

    static let undated = Period(start: nil, end: .current)

    init(start: PeriodDate?, end: PeriodEnd) {
        self.start = start
        self.end = end
    }

    init(meerkatStart start: String, end: String) {
        self.init(start: PeriodDate(meerkat: start), end: PeriodEnd(meerkat: end))
    }

    /// Meerkat refuses such a period. A date that can't be read is before nothing.
    var endsBeforeItStarts: Bool {
        guard let start, case .ended(let end?) = end else { return false }
        return end.lastDay < start.firstDay
    }
}

/// The bounds Meerkat compares a period's dates with: a start counts from the first day of its period,
/// an end to the last.
extension PeriodDate {
    var firstDay: CalendarDay {
        switch self {
        case .year(let year): CalendarDay(year, 1, 1)
        case .month(let year, let month): CalendarDay(year, month, 1)
        case .day(let year, let month, let day): CalendarDay(year, month, day)
        }
    }

    var lastDay: CalendarDay {
        switch self {
        case .year(let year): CalendarDay(year, 12, 31)
        case .month(let year, let month): CalendarDay(year, month, daysIn(month: month, year: year))
        case .day(let year, let month, let day): CalendarDay(year, month, day)
        }
    }
}
