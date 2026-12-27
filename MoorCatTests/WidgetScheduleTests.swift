import Foundation
import Testing
@testable import MoorCat

@Suite struct WidgetScheduleTests {
    /// US clocks go forward on 8 March 2026 and back on 1 November 2026. Chile's go forward at
    /// midnight, so 6 September 2026 starts at 01:00 there.
    @Test(arguments: [
        ("America/New_York", "2026-03-07T17:00:00Z", ["2026-03-08T05:00:00Z", "2026-03-09T04:00:00Z"]),
        ("America/New_York", "2026-10-31T17:00:00Z", ["2026-11-01T04:00:00Z", "2026-11-02T05:00:00Z"]),
        ("America/Santiago", "2026-09-05T15:00:00Z", ["2026-09-06T04:00:00Z", "2026-09-07T03:00:00Z"]),
        ("Pacific/Auckland", "2026-12-06T10:59:59Z", ["2026-12-06T11:00:00Z", "2026-12-07T11:00:00Z"]),
    ])
    func nowThenEachLocalMidnight(_ zone: String, _ now: String, _ midnights: [String]) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let instant = { try Date.ISO8601FormatStyle().parse($0) }

        let moments = WidgetSchedule.moments(from: try instant(now), days: 2, calendar: calendar)

        #expect(moments == [try instant(now)] + (try midnights.map(instant)))
    }

    @Test func eachMomentIsTheNextCalendarDayAllYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Santiago"))
        let start = try Date.ISO8601FormatStyle().parse("2026-01-01T15:00:00Z")
        let days = WidgetSchedule.moments(from: start, days: 400, calendar: calendar)
            .map { CalendarDay($0, in: calendar.timeZone) }
        #expect(zip(days, days.dropFirst()).allSatisfy { $0.days(until: $1) == 1 })
    }
}
