import Foundation
import Testing
@testable import MoorCat

@Suite struct CalendarDayTests {
    /// 23:30 UTC on 6 December is 12:30 on the 7th in Auckland (UTC+13) and 15:30 on the 6th in
    /// Los Angeles (UTC-8).
    @Test func theSameInstantIsADifferentDayAcrossTheDateLine() throws {
        let instant = try Date.ISO8601FormatStyle().parse("2026-12-06T23:30:00Z")
        let auckland = try #require(TimeZone(identifier: "Pacific/Auckland"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(CalendarDay(instant, in: auckland) == CalendarDay(2026, 12, 7))
        #expect(CalendarDay(instant, in: losAngeles) == CalendarDay(2026, 12, 6))
    }

    /// US clocks go forward on 8 March 2026; Europe's go back on 25 October 2026.
    @Test func aDaylightSavingChangeIsStillOneDay() {
        #expect(CalendarDay(2026, 3, 7).days(until: CalendarDay(2026, 3, 8)) == 1)
        #expect(CalendarDay(2026, 3, 8).days(until: CalendarDay(2026, 3, 9)) == 1)
        #expect(CalendarDay(2026, 10, 25).days(until: CalendarDay(2026, 10, 26)) == 1)
    }

    @Test func aYearIs365Or366Days() {
        #expect(CalendarDay(2026, 1, 1).days(until: CalendarDay(2027, 1, 1)) == 365)
        #expect(CalendarDay(2028, 1, 1).days(until: CalendarDay(2029, 1, 1)) == 366)
    }
}

@Suite struct NextOccurrenceTests {
    @Test func todaysBirthdayIsToday() {
        let today = CalendarDay(2026, 12, 6)
        #expect(date("--12-06").nextOccurrence(onOrAfter: today) == today)
    }

    @Test func yesterdaysBirthdayIsNextYear() {
        let today = CalendarDay(2026, 12, 6)
        let next = date("--12-05").nextOccurrence(onOrAfter: today)
        #expect(next == CalendarDay(2027, 12, 5))
        #expect(today.days(until: next) == 364)
    }

    @Test func yesterdaysBirthdayAcrossALeapDayIs365DaysAway() {
        let today = CalendarDay(2027, 3, 2)
        let next = date("--03-01").nextOccurrence(onOrAfter: today)
        #expect(next == CalendarDay(2028, 3, 1))
        #expect(today.days(until: next) == 365)
    }

    @Test func newYearsDayFollowsNewYearsEve() {
        let today = CalendarDay(2026, 12, 31)
        #expect(date("--01-01").nextOccurrence(onOrAfter: today) == CalendarDay(2027, 1, 1))
        #expect(date("--12-31").nextOccurrence(onOrAfter: today) == today)
    }

    @Test(arguments: ["2000-02-29", "--02-29"])
    func aLeapDayBirthdayIsMarch1InACommonYear(_ raw: String) {
        let leapling = date(raw)
        #expect(leapling.nextOccurrence(onOrAfter: CalendarDay(2027, 1, 10)) == CalendarDay(2027, 3, 1))
        #expect(leapling.nextOccurrence(onOrAfter: CalendarDay(2027, 2, 28)) == CalendarDay(2027, 3, 1))
        #expect(leapling.nextOccurrence(onOrAfter: CalendarDay(2027, 3, 1)) == CalendarDay(2027, 3, 1))
        #expect(leapling.nextOccurrence(onOrAfter: CalendarDay(2027, 3, 2)) == CalendarDay(2028, 2, 29))
        #expect(leapling.nextOccurrence(onOrAfter: CalendarDay(2028, 1, 10)) == CalendarDay(2028, 2, 29))
    }
}

@Suite struct UpcomingBirthdaysTests {
    @Test func contactsAndRelativesSoonestFirst() {
        let snap = snapshot([person(1, "Alice", birthday: "1990-12-06"), person(2, "Bob", birthday: "--01-02")],
                            rows: [row(10, owner: 1, "Child", name: "Emma", birthday: "2019-12-25")])
        let list = entries(snap, CalendarDay(2026, 12, 6))
        #expect(list.map(\.celebrant.displayName) == ["Alice Smith", "Emma", "Bob Smith"])
        #expect(list.map(\.date) == [CalendarDay(2026, 12, 6), CalendarDay(2026, 12, 25), CalendarDay(2027, 1, 2)])
        #expect(list.map(\.daysAway) == [0, 19, 27])
        #expect(list.map(\.turning) == [36, 7, nil])
        #expect(list.map(\.celebrant.opens) == [id(1), id(1), id(2)])
        #expect(list.map(\.id) == [.contact(id(1)), .row(10), .contact(id(2))])
    }

    @Test func archivedDeceasedAndBirthdaylessContactsAreLeftOut() {
        let snap = snapshot([
            person(1, "Alice", birthday: "--03-01"),
            person(2, "Archie", birthday: "--03-02", archived: true),
            person(3, "Dora", birthday: "--03-03", deceased: true),
            person(4, "Nobby"),
        ])
        #expect(names(snap) == ["Alice Smith"])
    }

    @Test func unlinkedAndDanglingRowsAreRelatives() {
        let snap = snapshot([person(1, "Alice")], rows: [
            row(10, owner: 1, "Child", name: "Emma", birthday: "--03-01"),
            row(11, owner: 1, "Child", linked: 99, name: "Finn", birthday: "--03-02"),
            row(12, owner: 1, "Child", name: "Gus"),
        ])
        #expect(names(snap) == ["Emma", "Finn"])
    }

    /// The contact is the entry; the row's copy of the birthday is stale by design.
    @Test func aRowLinkedToAContactInTheSnapshotIsThatContact() {
        let snap = snapshot([person(1, "Alice"), person(2, "Bob", birthday: "--05-05")],
                            rows: [row(10, owner: 1, "Child", linked: 2, name: "Bobby", birthday: "--04-04")])
        let list = entries(snap, CalendarDay(2026, 1, 1))
        #expect(list.map(\.celebrant.displayName) == ["Bob Smith"])
        #expect(list.map(\.date) == [CalendarDay(2026, 5, 5)])
    }

    @Test func archivedAndDeceasedOwnersRelativesAreLeftOut() {
        let snap = snapshot([person(1, "Archie", archived: true), person(2, "Dora", deceased: true)], rows: [
            row(10, owner: 1, "Child", name: "Emma", birthday: "--03-01"),
            row(11, owner: 2, "Child", name: "Finn", birthday: "--03-02"),
        ])
        #expect(names(snap).isEmpty)
    }

    @Test func oneRelativeOnTwoOwnersIsOneEntry() {
        let bob = person(1, "Bob")
        let alice = person(2, "Alice")
        let snap = snapshot([bob, alice], rows: [
            row(10, owner: 1, "Daughter", name: "zoë ", birthday: "2019-05-01"),
            row(30, owner: 2, "Child", name: "Zoe", birthday: "2019-05-01"),
        ])
        let list = entries(snap, CalendarDay(2026, 1, 1))
        #expect(list.map(\.celebrant) == [
            .relative(name: "Zoe", via: Via(owner: alice, label: "Child", rowID: 30),
                      alsoVia: [Via(owner: bob, label: "Daughter", rowID: 10)]),
        ])
        #expect(list.first?.id == .row(30))
        #expect(list.first?.celebrant.opens == id(2))
    }

    @Test func sameNameWithADifferentBirthdayIsTwoPeople() {
        let snap = snapshot([person(1, "Alice"), person(2, "Bob")], rows: [
            row(10, owner: 1, "Child", name: "Emma", birthday: "2019-05-01"),
            row(20, owner: 2, "Child", name: "Emma", birthday: "2019-05-02"),
        ])
        #expect(entries(snap, CalendarDay(2026, 1, 1)).map(\.id) == [.row(10), .row(20)])
    }

    @Test func blankNamesAreNeverMerged() {
        let snap = snapshot([person(1, "Alice"), person(2, "Bob")], rows: [
            row(10, owner: 1, "Child", name: "", birthday: "2019-05-01"),
            row(20, owner: 2, "Child", name: " ", birthday: "2019-05-01"),
        ])
        let list = entries(snap, CalendarDay(2026, 1, 1))
        #expect(list.map(\.id) == [.row(10), .row(20)])
        #expect(list.map(\.celebrant.displayName) == ["Unnamed", "Unnamed"])
    }

    @Test func turningIsUnknownWithoutAYearAndBelowOne() {
        let snap = snapshot([
            person(1, "A", birthday: "--01-05"),
            person(2, "B", birthday: "2026-01-10"),
            person(3, "C", birthday: "2027-01-15"),
            person(4, "D", birthday: "2030-01-20"),
        ])
        let list = entries(snap, CalendarDay(2026, 12, 6))
        #expect(list.map(\.celebrant.displayName) == ["A Smith", "B Smith", "C Smith", "D Smith"])
        #expect(list.map(\.turning) == [nil, 1, nil, nil])
    }

    @Test func aLeaplingTurnsOnTheDayAgeCountsIt() throws {
        let snap = snapshot([person(1, "Leap", birthday: "2000-02-29")])
        let entry = try #require(entries(snap, CalendarDay(2027, 2, 20)).first)
        #expect(entry.date == CalendarDay(2027, 3, 1))
        #expect(entry.turning == 27)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        func instant(_ day: CalendarDay) -> Date {
            utc.date(from: DateComponents(year: day.year, month: day.month, day: day.day))!
        }
        #expect(entry.birthday.age(on: instant(entry.date), calendar: utc) == entry.turning)
        #expect(entry.birthday.age(on: instant(CalendarDay(2027, 2, 28)), calendar: utc) == 26)
    }

    @Test func sameDayOrdersByNameThenContactsThenId() {
        let people = [
            person(5, "Bob", birthday: "--12-24"), person(3, "Bob", birthday: "--12-24"),
            person(9, "amy", birthday: "--12-24"), person(7, "Zed", birthday: "--12-07"),
        ]
        let rows = [row(40, owner: 9, "Child", name: "Bob Smith", birthday: "2010-12-24"),
                    row(20, owner: 3, "Child", name: "Bob Smith", birthday: "2011-12-24")]
        let expected: [UpcomingBirthday.ID] = [.contact(id(7)), .contact(id(9)), .contact(id(3)), .contact(id(5)),
                                               .row(20), .row(40)]
        #expect(entries(snapshot(people, rows: rows), CalendarDay(2026, 12, 6)).map(\.id) == expected)
        #expect(entries(snapshot(people.reversed(), rows: rows.reversed()), CalendarDay(2026, 12, 6)).map(\.id)
                == expected)
    }

    @Test func everyBirthdayAppearsOnceWithinAYear() {
        let raws = ["--01-01", "--02-28", "--02-29", "2000-02-29", "--03-01", "--12-31"]
        let snap = snapshot(raws.enumerated().map { person(UInt($0 + 1), "P\($0)", birthday: $1) })
        for year in [2027, 2028] {
            for month in 1...12 {
                for day in 1...daysIn(month: month, year: year) {
                    let today = CalendarDay(year, month, day)
                    let list = entries(snap, today)
                    #expect(Set(list.map(\.id)).count == raws.count, "\(today)")
                    #expect(list.allSatisfy { (0...365).contains($0.daysAway) && $0.date >= today }, "\(today)")
                }
            }
        }
    }
}

private func entries(_ snapshot: Snapshot, _ today: CalendarDay) -> [UpcomingBirthday] {
    snapshot.upcomingBirthdays(from: today)
}

private func names(_ snapshot: Snapshot) -> [String] {
    entries(snapshot, CalendarDay(2026, 1, 1)).map(\.celebrant.displayName)
}

private func snapshot(_ people: [Person], rows: [RelationshipRow] = []) -> Snapshot {
    Snapshot(directory: Directory(people: people, rows: rows), journal: .empty, fieldSettings: .default, fetchedAt: .now)
}

private func date(_ raw: String) -> PartialDate { PartialDate(meerkat: raw)! }

private func id(_ raw: UInt) -> ContactID { ContactID(rawValue: raw) }

private func person(_ raw: UInt, _ first: String, birthday: String = "", archived: Bool = false,
                    deceased: Bool = false) -> Person {
    Person(id: id(raw), firstName: first, lastName: "Smith", nickname: "", birthday: PartialDate(meerkat: birthday),
           isArchived: archived, thumbnail: .none, photo: nil, details: ContactDetails(isDeceased: deceased))
}

private func row(_ rowID: UInt, owner: UInt, _ label: String, linked: UInt? = nil, name: String,
                 birthday: String = "") -> RelationshipRow {
    RelationshipRow(id: rowID, owner: id(owner), label: label, linked: linked.map(id), name: name,
                    birthday: PartialDate(meerkat: birthday))
}

@Suite struct RootTabTests {
    private static let all: [RootTab] = [.contacts, .reminders, .birthdays, .activities, .journal]
    private static let noBirthdayField = FieldSettings(
        enabled: FieldSettings.default.enabled.subtracting([.birthday]), customFieldNames: [])

    @Test func everyTabShowsByDefault() {
        #expect(RootTab.visible(for: snapshot(.default)) == Self.all)
    }

    /// ADR-0007 addendum 2026-12-09: an empty journal still gets its tab, so the app can make the
    /// first journal note.
    @Test func theJournalTabShowsWithNoJournalNotes() {
        #expect(RootTab.visible(for: snapshot(.default, journal: .empty)).contains(.journal))
    }

    @Test func beforeTheFirstSnapshotMeerkatsDefaults() {
        #expect(RootTab.visible(for: nil) == Self.all)
    }

    @Test func birthdayFieldOffHidesBirthdaysWhateverItsSwitchSays() {
        #expect(RootTab.visible(for: snapshot(Self.noBirthdayField)) == [.contacts, .reminders, .activities, .journal])
        let none = FieldSettings(enabled: [], customFieldNames: [])
        #expect(RootTab.visible(for: snapshot(none)) == [.contacts, .reminders, .activities, .journal])
    }

    @Test(arguments: RootTab.optional)
    func eachSwitchHidesOnlyItsTab(_ tab: RootTab) {
        #expect(RootTab.visible(for: snapshot(.default), hidden: [tab]) == Self.all.filter { $0 != tab })
    }

    @Test func onlyContactsShowsNoTabBar() {
        let onlyContacts = RootTab.visible(for: snapshot(.default), hidden: Set(RootTab.optional))
        #expect(!RootTab.showsTabBar(onlyContacts))
        let birthdaysOnly = RootTab.visible(for: snapshot(Self.noBirthdayField), hidden: [.reminders, .activities, .journal])
        #expect(!RootTab.showsTabBar(birthdaysOnly), "the birthday field off leaves only Contacts")
        #expect(RootTab.showsTabBar(RootTab.visible(for: snapshot(.default), hidden: [.reminders, .birthdays, .activities])))
    }

    @Test func contactsCantBeHidden() {
        #expect(RootTab.visible(for: snapshot(.default), hidden: Set(Self.all)) == [.contacts])
    }

    @Test func hidingBirthdaysWithTheFieldOffChangesNothing() {
        #expect(RootTab.visible(for: snapshot(Self.noBirthdayField), hidden: [.birthdays])
            == RootTab.visible(for: snapshot(Self.noBirthdayField)))
    }

    private func snapshot(_ settings: FieldSettings, journal: Journal = .empty) -> Snapshot {
        Snapshot(directory: .empty, journal: journal, fieldSettings: settings, fetchedAt: .now)
    }
}
