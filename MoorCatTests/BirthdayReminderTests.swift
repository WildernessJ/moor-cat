import Foundation
import Testing
@testable import MoorCat

private func date(_ raw: String) -> PartialDate { PartialDate(meerkat: raw)! }

private func reminder(_ id: UInt, _ remindAt: String, _ recurrence: Recurrence = .yearly,
                      fromCompletion: Bool = false) -> Reminder {
    Reminder(id: id, message: "Birthday of Ann Smith", remindAt: WireTime.parse(remindAt)!, recurrence: recurrence,
             byMail: true, reoccursFromCompletion: fromCompletion)
}

@Suite struct BirthdayReminderTests {
    @Test func theBirthdayReminderIsAYearlyOneOnTheBirthdaysUTCDate() {
        let birthday = date("1990-07-04")
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-07-04T00:00:00Z")], for: birthday)?.id == 1)
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-07-04T00:00:00Z", .monthly)], for: birthday) == nil,
                "not yearly")
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-07-04T00:00:00Z", fromCompletion: true)],
                                      for: birthday) == nil, "counted from completion")
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-07-05T00:00:00Z")], for: birthday) == nil)
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-07-05T00:30:00+02:00")], for: birthday)?.id == 1,
                "July 4 in UTC")
    }

    @Test func aYearlessBirthdayMatchesTheSameWay() {
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-07-04T00:00:00Z")], for: date("--07-04"))?.id == 1)
    }

    @Test func theEarliestOfSeveralIsTheBirthdayReminder() {
        let reminders = [reminder(5, "2028-07-04T00:00:00Z"), reminder(9, "2027-07-04T00:00:00Z"),
                         reminder(2, "2029-07-04T00:00:00Z")]
        #expect(BirthdayReminder.find(in: reminders, for: date("1990-07-04"))?.id == 9)
    }

    @Test func aLeapDayBirthdayAlsoMatchesFeb28AndMar1() {
        let leapDay = date("2000-02-29")
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-02-28T00:00:00Z")], for: leapDay)?.id == 1)
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-03-01T00:00:00Z")], for: leapDay)?.id == 1)
        #expect(BirthdayReminder.find(in: [reminder(1, "2028-02-29T00:00:00Z")], for: leapDay)?.id == 1)
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-03-02T00:00:00Z")], for: leapDay) == nil)
        #expect(BirthdayReminder.find(in: [reminder(1, "2027-02-28T00:00:00Z")], for: date("1990-03-01")) == nil,
                "only a Feb 29 birthday reaches to Feb 28")
    }

    @Test func theNextOccurrenceIsTheFirstBirthdayAfterToday() {
        let today = CalendarDay(2026, 12, 18)
        #expect(BirthdayReminder.nextOccurrence(of: date("1990-12-25"), after: today) == CalendarDay(2026, 12, 25))
        #expect(BirthdayReminder.nextOccurrence(of: date("1990-12-18"), after: today) == CalendarDay(2027, 12, 18),
                "on the birthday itself, next year")
        #expect(BirthdayReminder.nextOccurrence(of: date("--03-01"), after: today) == CalendarDay(2027, 3, 1))
    }

    @Test func aLeapDayBirthdayFallsOnFeb28InACommonYear() {
        let leapDay = date("2000-02-29")
        #expect(BirthdayReminder.nextOccurrence(of: leapDay, after: CalendarDay(2026, 12, 18)) == CalendarDay(2027, 2, 28))
        #expect(BirthdayReminder.nextOccurrence(of: leapDay, after: CalendarDay(2027, 2, 28)) == CalendarDay(2028, 2, 29))
        #expect(BirthdayReminder.nextOccurrence(of: leapDay, after: CalendarDay(2028, 1, 10)) == CalendarDay(2028, 2, 29))
    }

    @Test func theSwitchMakesTheWebAppsReminder() {
        let draft = BirthdayReminder.newDraft(for: date("1990-12-25"), name: "Ann Smith", today: CalendarDay(2026, 12, 18))
        #expect(draft == ReminderDraft(message: "Birthday of Ann Smith", day: CalendarDay(2026, 12, 25),
                                       recurrence: .yearly, byMail: true, countsFromCompletion: false))
    }

    @Test func aChangedBirthdayMovesItsReminderAndAClearedOneDeletesIt() throws {
        let today = CalendarDay(2026, 12, 18)
        let held = reminder(7, "2027-07-04T00:00:00Z")
        let others = [reminder(8, "2027-01-02T00:00:00Z", .once), held]

        let moved = try #require(BirthdayChange(from: date("1990-07-04"), to: date("1990-09-01")))
        #expect(moved.step(for: others, today: today) == .move(held, to: CalendarDay(2027, 9, 1)))

        let cleared = try #require(BirthdayChange(from: date("1990-07-04"), to: nil))
        #expect(cleared.step(for: others, today: today) == .delete(held))

        #expect(moved.step(for: [reminder(8, "2027-01-02T00:00:00Z", .once)], today: today) == nil,
                "no birthday reminder, nothing to do")
    }

    @Test func nothingFollowsWithoutAnOldBirthdayOrAChange() {
        #expect(BirthdayChange(from: nil, to: date("1990-07-04")) == nil)
        #expect(BirthdayChange(from: nil, to: nil) == nil)
        #expect(BirthdayChange(from: date("1990-07-04"), to: date("1990-07-04")) == nil)
        #expect(BirthdayChange(from: date("1990-07-04"), to: date("1990-07-05")) != nil)
    }

    @Test func aYearOnlyChangeMovesAReminderOffTheNextOccurrence() throws {
        let today = CalendarDay(2026, 12, 18)
        let later = reminder(7, "2029-07-04T00:00:00Z")
        let change = try #require(BirthdayChange(from: date("1990-07-04"), to: date("1991-07-04")))
        #expect(change.step(for: [later], today: today) == .move(later, to: CalendarDay(2027, 7, 4)))

        let yearless = try #require(BirthdayChange(from: date("1990-07-04"), to: date("--07-04")))
        #expect(yearless.step(for: [later], today: today) == .move(later, to: CalendarDay(2027, 7, 4)))
    }

    @Test func aReminderAlreadyOnTheNextOccurrenceStays() throws {
        let today = CalendarDay(2026, 12, 18)
        let change = try #require(BirthdayChange(from: date("1990-07-04"), to: date("1991-07-04")))
        #expect(change.step(for: [reminder(7, "2027-07-04T00:00:00Z")], today: today) == nil)
        #expect(change.step(for: [reminder(7, "2027-07-05T00:30:00+02:00")], today: today) == nil,
                "July 4 in UTC")
    }
}
