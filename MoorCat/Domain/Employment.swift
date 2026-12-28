import Foundation

struct Job: Identifiable, Hashable, Sendable {
    let id: UInt
    let organization: String
    let department: String
    let jobTitle: String
    let role: String
    let start: PeriodDate?
    let end: PeriodEnd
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
