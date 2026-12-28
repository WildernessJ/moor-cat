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

@Suite struct PeriodCaptionTests {
    private let today = CalendarDay(2026, 12, 28)

    @Test(arguments: [
        ("", "", nil),
        ("2010", "", "Since 2010"),
        ("2026", "", "Since 2026"),
        ("2026-12-28", "", "Since \(day(2026, 12, 28))"),
        ("2026-12-29", "", "Starting \(day(2026, 12, 29))"),
        ("2027-06", "", "Starting June 2027"),
        ("", "2018-06", "Ended June 2018"),
        ("2010", "2018-06", "2010 – June 2018"),
        ("", "someday", "Ended"),
        ("2010", "someday", "Ended"),
        ("someday", "", nil),
    ] as [(String, String, String?)])
    func wordsTheDatesAsTheWebAppDoes(_ start: String, _ end: String, _ caption: String?) {
        #expect(Period(meerkatStart: start, end: end).caption(today: today) == caption)
    }
}

/// How this phone writes a whole day.
private func day(_ year: Int, _ month: Int, _ day: Int) -> String {
    CalendarDay(year, month, day).formatted(.dateTime.day().month(.wide).year())
}
