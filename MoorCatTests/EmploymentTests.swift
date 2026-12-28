import Testing
@testable import MoorCat

@Suite struct PeriodDateTests {
    @Test(arguments: [
        ("2019", PeriodDate.year(2019)),
        ("2019-03", .month(year: 2019, month: 3)),
        ("2019-03-15", .day(year: 2019, month: 3, day: 15)),
        ("2024-02-29", .day(year: 2024, month: 2, day: 29)),
        ("0999-12-31", .day(year: 999, month: 12, day: 31)),
    ])
    func parsesMeerkatsThreeFormsAndWritesThemBack(_ raw: String, _ expected: PeriodDate) {
        #expect(PeriodDate(meerkat: raw) == expected)
        #expect(expected.meerkatString == raw)
    }

    @Test(arguments: ["", "19", "2019-3", " 2019", "2019 ", "2019-13", "2019-00", "2019-03-00", "2019-02-30",
                      "2023-02-29", "2019-03-15T00:00:00Z", "--03-15", "2019/03", "-2019", "２０１９"])
    func rejectsAnythingElse(_ raw: String) {
        #expect(PeriodDate(meerkat: raw) == nil)
    }

    @Test func onlyAnEmptyEndIsCurrent() {
        #expect(PeriodEnd(meerkat: "") == .current)
        #expect(PeriodEnd(meerkat: "2019") == .ended(.year(2019)))
        #expect(PeriodEnd(meerkat: "someday") == .ended(nil))
        #expect(PeriodEnd(meerkat: " ") == .ended(nil))
    }
}

@Suite struct EmploymentOrderTests {
    @Test func currentJobsComeFirst() {
        let history = EmploymentHistory([
            job(1, start: "2010", end: "2024"),
            job(2, start: "2001", end: ""),
            job(3, start: "", end: "2025"),
        ])
        #expect(history.jobs.map(\.id) == [2, 3, 1])
        #expect(history.jobs.map(\.isCurrent) == [true, false, false])
    }

    @Test func currentJobsByLatestStartWithUnknownOrUnreadableStartLast() {
        let history = EmploymentHistory([
            job(1, start: "", end: ""),
            job(2, start: "2018", end: ""),
            job(3, start: "2018-13", end: ""),
            job(4, start: "2021-06", end: ""),
            job(5, start: "2021-06-02", end: ""),
        ])
        #expect(history.jobs.map(\.id) == [5, 4, 2, 1, 3])
    }

    @Test func currentStartIsTheFirstDayOfThePeriod() {
        let history = EmploymentHistory([
            job(1, start: "2019", end: ""),
            job(2, start: "2019-01-02", end: ""),
            job(3, start: "2019-01-01", end: ""),
            job(4, start: "2018-12-31", end: ""),
        ])
        #expect(history.jobs.map(\.id) == [2, 1, 3, 4])
    }

    @Test func endedEndIsTheLastDayOfThePeriod() {
        let history = EmploymentHistory([
            job(1, start: "2015", end: "2019-06"),
            job(2, start: "2015", end: "2019-12-30"),
            job(3, start: "2015", end: "2019-12-31"),
            job(4, start: "2015", end: "2019"),
            job(5, start: "2015", end: "2018"),
        ])
        #expect(history.jobs.map(\.id) == [3, 4, 2, 1, 5])
    }

    @Test func februaryEndsOnItsLastDayInLeapYears() {
        let leap = EmploymentHistory([
            job(1, start: "", end: "2024-02-28"),
            job(2, start: "", end: "2024-02"),
        ])
        #expect(leap.jobs.map(\.id) == [2, 1])

        let common = EmploymentHistory([
            job(2, start: "", end: "2023-02"),
            job(1, start: "", end: "2023-02-28"),
        ])
        #expect(common.jobs.map(\.id) == [1, 2])
    }

    @Test func endedWithUnreadableEndStaysEndedAndSortsAfterDatedEnds() {
        let history = EmploymentHistory([
            job(1, start: "2001", end: "someday"),
            job(2, start: "1990", end: "1995"),
            job(3, start: "", end: ""),
        ])
        #expect(history.jobs.map(\.id) == [3, 2, 1])
        #expect(history.jobs.last?.isCurrent == false)
    }

    @Test func equalKeysGoByID() {
        let history = EmploymentHistory([
            job(9, start: "2020", end: ""),
            job(4, start: "2020-01-01", end: ""),
            job(7, start: "", end: "2010"),
            job(5, start: "1999", end: "2010-12-31"),
            job(8, start: "", end: "x"),
            job(6, start: "", end: "y"),
        ])
        #expect(history.jobs.map(\.id) == [4, 9, 5, 7, 6, 8])
    }

    @Test func orderDependsOnlyOnTheSetOfJobs() {
        let set = [
            job(1, start: "", end: ""), job(2, start: "2020", end: ""), job(3, start: "2010", end: "2015"),
            job(4, start: "2012", end: "2015-12-31"), job(5, start: "2001", end: "unknown"),
        ]
        let expected = [2, 1, 3, 4, 5] as [UInt]
        for order in permutations(set) {
            let history = EmploymentHistory(order)
            #expect(history.jobs.map(\.id) == expected)
            #expect(EmploymentHistory(history.jobs) == history)
        }
    }

    @Test func devServerContactWithOneCurrentJob() {
        let history = EmploymentHistory([
            job(255, start: "1989", end: "1991"),
            job(256, start: "1991", end: "1993"),
            job(257, start: "1993", end: ""),
        ])
        #expect(history.jobs.map(\.id) == [257, 256, 255])
    }

    @Test func devServerContactWithAnUndatedOpenEntry() {
        let history = EmploymentHistory([
            job(2, start: "", end: ""),
            job(258, start: "1967-03", end: "1971"),
            job(259, start: "1971", end: ""),
        ])
        #expect(history.jobs.map(\.id) == [259, 2, 258])
    }
}

/// Cases from Meerkat 1.8.0's MostRecentOpenEntry and the open-entry query that feeds it.
@Suite struct MostRecentOpenJobTests {
    @Test func theLatestStartAmongCurrentJobsWins() {
        let history = EmploymentHistory([
            job(1, start: "2018", end: ""),
            job(2, start: "2021-06", end: ""),
            job(3, start: "2025", end: "2025-06"),
        ])
        #expect(history.mostRecentOpen?.id == 2, "an ended job never counts, however late it started")
    }

    @Test func startsCompareByTheFirstDayAndATieGoesToTheLowestID() {
        let history = EmploymentHistory([
            job(9, start: "2020", end: ""),
            job(4, start: "2020-01-01", end: ""),
            job(6, start: "2019-12", end: ""),
        ])
        #expect(history.mostRecentOpen?.id == 4)
    }

    @Test func aJobWithNoReadableStartLosesToAnyJobWithOne() {
        let history = EmploymentHistory([
            job(1, start: "", end: ""),
            job(2, start: "2019-13", end: ""),
            job(3, start: "1990", end: ""),
        ])
        #expect(history.mostRecentOpen?.id == 3)
    }

    @Test func withNoReadableStartTheLowestIDWins() {
        let history = EmploymentHistory([
            job(7, start: "", end: ""),
            job(3, start: "someday", end: ""),
            job(1, start: "2001", end: "2002"),
        ])
        #expect(history.mostRecentOpen?.id == 3)
    }

    @Test func noCurrentJobIsNone() {
        #expect(EmploymentHistory.empty.mostRecentOpen == nil)
        #expect(EmploymentHistory([job(1, start: "2001", end: "2002"), job(2, start: "", end: "x")]).mostRecentOpen
            == nil)
    }
}

private func job(_ id: UInt, start: String, end: String) -> Job {
    Job(id: id, organization: "Org \(id)", department: "", jobTitle: "", role: "",
        start: PeriodDate(meerkat: start), end: PeriodEnd(meerkat: end), notes: "")
}

private func permutations<T>(_ items: [T]) -> [[T]] {
    guard let first = items.first else { return [[]] }
    return permutations(Array(items.dropFirst())).flatMap { rest in
        (0...rest.count).map { i in
            var p = rest
            p.insert(first, at: i)
            return p
        }
    }
}
