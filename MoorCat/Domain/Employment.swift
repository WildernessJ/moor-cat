import Foundation

/// An employment start or end date as Meerkat stores it: `YYYY`, `YYYY-MM` or `YYYY-MM-DD`.
/// Only real calendar dates parse (`2019-13` and `2019-02-30` are nil), as in Meerkat's sort,
/// which reads its dates with Go's `time.Parse` and gives such a date no sort key.
enum JobDate: Hashable, Sendable {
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

    /// The inverse of `init?(meerkat:)`.
    var meerkatString: String {
        switch self {
        case .year(let year): String(format: "%04d", year)
        case .month(let year, let month): String(format: "%04d-%02d", year, month)
        case .day(let year, let month, let day): String(format: "%04d-%02d-%02d", year, month, day)
        }
    }
}

/// How a job ends. Meerkat's only test for "current" is `end_date == ""`: any other string ends
/// the job, even one that isn't a date.
enum JobEnd: Hashable, Sendable {
    case current
    /// nil: the end date can't be read.
    case ended(JobDate?)

    init(meerkat raw: String) {
        self = raw.isEmpty ? .current : .ended(JobDate(meerkat: raw))
    }
}

/// One employment entry. Text fields are Meerkat's as sent.
struct Job: Identifiable, Hashable, Sendable {
    /// Meerkat's entry `ID`.
    let id: UInt
    let organization: String
    let department: String
    let jobTitle: String
    let role: String
    /// nil: unknown or unreadable.
    let start: JobDate?
    let end: JobEnd
    let notes: String

    var isCurrent: Bool { end == .current }
}

/// A contact's jobs, always in Meerkat's order: the only initializer sorts, and `jobs` is `let`.
struct EmploymentHistory: Hashable, Sendable {
    let jobs: [Job]

    init(_ jobs: [Job]) {
        self.jobs = jobs.sorted(by: Self.meerkatOrder)
    }

    static let empty = EmploymentHistory([])

    // Port of SortEmploymentHistory and sortKey from Meerkat's
    // backend/services/employment_history_service.go (v1.8.0).
    // MIT License, Copyright (c) 2024 Frederic Buchner.
    //
    // Meerkat breaks the last tie with a stable sort over the order the database returns, which
    // is ID order in practice. Breaking it by ID instead makes the order depend only on the set
    // of jobs, so sorting the snapshot's copy again on load changes nothing.
    private static func meerkatOrder(_ a: Job, _ b: Job) -> Bool {
        if a.isCurrent != b.isCurrent { return a.isCurrent }
        switch (sortKey(a), sortKey(b)) {
        case let (x?, y?) where x != y: return x > y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.id < b.id
        }
    }

    /// A current job sorts by the first day it started, an ended one by the last day it ended.
    private static func sortKey(_ job: Job) -> CalendarDay? {
        switch job.end {
        case .current: job.start?.firstDay
        case .ended(let date): date?.lastDay
        }
    }
}

/// A plain year, month and day: never a `Date`, so the phone's calendar and time zone can't
/// move a sort key.
private struct CalendarDay: Comparable {
    let year: Int
    let month: Int
    let day: Int

    static func < (a: Self, b: Self) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
}

private extension JobDate {
    /// Meerkat's `PartialDateStart`.
    var firstDay: CalendarDay {
        switch self {
        case .year(let year): CalendarDay(year: year, month: 1, day: 1)
        case .month(let year, let month): CalendarDay(year: year, month: month, day: 1)
        case .day(let year, let month, let day): CalendarDay(year: year, month: month, day: day)
        }
    }

    /// Meerkat's `PartialDateEnd`.
    var lastDay: CalendarDay {
        switch self {
        case .year(let year): CalendarDay(year: year, month: 12, day: 31)
        case .month(let year, let month): CalendarDay(year: year, month: month, day: daysIn(month: month, year: year))
        case .day(let year, let month, let day): CalendarDay(year: year, month: month, day: day)
        }
    }
}
