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
    case ended(JobDate?)

    init(meerkat raw: String) {
        self = raw.isEmpty ? .current : .ended(JobDate(meerkat: raw))
    }
}

struct Job: Identifiable, Hashable, Sendable {
    let id: UInt
    let organization: String
    let department: String
    let jobTitle: String
    let role: String
    let start: JobDate?
    let end: JobEnd
    let notes: String

    var isCurrent: Bool { end == .current }
}

struct EmploymentHistory: Hashable, Sendable {
    let jobs: [Job]

    init(_ jobs: [Job]) {
        self.jobs = jobs.sorted(by: Self.meerkatOrder)
    }

    static let empty = EmploymentHistory([])

    // Port of SortEmploymentHistory and sortKey from Meerkat's
    // backend/services/employment_history_service.go (v1.8.0).
    // MIT License, Copyright (c) 2024 Frederic Buchner.
    private static func meerkatOrder(_ a: Job, _ b: Job) -> Bool {
        if a.isCurrent != b.isCurrent { return a.isCurrent }
        switch (sortKey(a), sortKey(b)) {
        case let (x?, y?) where x != y: return x > y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.id < b.id
        }
    }

    private static func sortKey(_ job: Job) -> CalendarDay? {
        switch job.end {
        case .current: job.start?.firstDay
        case .ended(let date): date?.lastDay
        }
    }

    // Port of MostRecentOpenEntry from Meerkat's backend/models/contact.go, fed as
    // RecomputeContactEmploymentScalars in backend/services/employment_history_service.go feeds it:
    // the open entries, ordered by id (v1.8.0).
    // MIT License, Copyright (c) 2024 Frederic Buchner.
    /// The job whose organization, department, title and role Meerkat copies onto the contact after
    /// every job write; nil, which clears those four, when no job is current. The latest start wins
    /// and the lowest id breaks a tie. A job with no readable start loses to any job with one, and
    /// when none has one the lowest id wins.
    var mostRecentOpen: Job? {
        let open = jobs.filter(\.isCurrent).sorted { $0.id < $1.id }
        var best: (job: Job, start: CalendarDay)?
        for job in open {
            guard let start = job.start?.firstDay else { continue }
            if let held = best, start <= held.start { continue }
            best = (job, start)
        }
        return best?.job ?? open.first
    }
}

/// The bounds Meerkat compares a job's dates with: a start counts from the first day of its period,
/// an end to the last.
extension JobDate {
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
