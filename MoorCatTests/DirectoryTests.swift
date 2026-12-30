import Foundation
import Testing
@testable import MoorCat

@Suite struct PartialDateTests {
    @Test(arguments: [
        ("1990-04-17", 1990, 4, 17),
        ("2024-02-29", 2024, 2, 29),
        (" 1990-04-17 ", 1990, 4, 17),
    ])
    func parsesFullDate(_ raw: String, _ year: Int, _ month: Int, _ day: Int) throws {
        let date = try #require(PartialDate(meerkat: raw))
        #expect(date.year == year && date.month == month && date.day == day)
    }

    @Test(arguments: [("--04-17", 4, 17), ("--02-29", 2, 29)])
    func parsesYearlessDate(_ raw: String, _ month: Int, _ day: Int) throws {
        let date = try #require(PartialDate(meerkat: raw))
        #expect(date.year == nil && date.month == month && date.day == day)
    }

    @Test(arguments: ["", "1990-02-30", "2023-02-29", "17.04.1990", "19900417", "--0417",
                      "--13-01", "1990-00-10", "1990-04-31", " junk ", "199a-04-17", "1990-4-17"])
    func rejects(_ raw: String) {
        #expect(PartialDate(meerkat: raw) == nil)
    }

    @Test func ageCountsCompletedYears() throws {
        let birthday = try #require(PartialDate(meerkat: "1990-04-17"))
        #expect(birthday.age(on: CalendarDay(2026, 4, 16)) == 35)
        #expect(birthday.age(on: CalendarDay(2026, 4, 17)) == 36)

        let leapling = try #require(PartialDate(meerkat: "2000-02-29"))
        #expect(leapling.age(on: CalendarDay(2026, 2, 28)) == 25)
        #expect(leapling.age(on: CalendarDay(2026, 3, 1)) == 26)

        #expect(PartialDate(meerkat: "--04-17")?.age(on: CalendarDay(2026, 5, 1)) == nil)
        #expect(birthday.age(on: CalendarDay(1990, 4, 17)) == 0)
        #expect(birthday.age(on: CalendarDay(1990, 4, 16)) == nil, "never negative")
    }
}

/// The birthday line of the contact page and of a relationship row.
@Suite struct BirthdayAgeTests {
    private static let born = PartialDate(meerkat: "1950-06-15")!
    /// Noon, so the day is the same in every zone that the tests run in.
    private static let now = Calendar(identifier: .gregorian)
        .date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!

    private func contact(deceased: Bool, on date: String = "") -> Person {
        var ada = person(1, "Ada")
        ada.details = ContactDetails(isDeceased: deceased, deceasedDate: PartialDate(meerkat: date))
        return ada
    }

    private func line(_ reference: AgeReference, born: PartialDate = born) -> String {
        born.formatted(ageOn: reference, now: Self.now)
    }

    @Test(arguments: [("2020-06-14", 69), ("2020-06-15", 70), ("2020-06-16", 70), ("1950-06-15", 0)])
    func aDeceasedContactShowsTheAgeAtDeath(_ death: String, _ age: Int) {
        #expect(line(contact(deceased: true, on: death).ageReference)
            == "\(Self.born.formattedDate()) (died at age \(age))")
    }

    @Test(arguments: ["", "--06-14", "1950-06-14"])
    func aDeathWithNoDateNoYearOrBeforeTheBirthShowsNoAge(_ death: String) {
        #expect(line(contact(deceased: true, on: death).ageReference) == Self.born.formattedDate())
    }

    @Test func aBirthdayWithNoYearShowsNoAge() {
        let born = PartialDate(meerkat: "--06-15")!
        #expect(line(contact(deceased: true, on: "2020-06-14").ageReference, born: born) == born.formattedDate())
        #expect(line(contact(deceased: false).ageReference, born: born) == born.formattedDate())
    }

    @Test func aLivingContactShowsTodaysAge() {
        #expect(line(contact(deceased: false).ageReference) == "\(Self.born.formattedDate()) (age 76)")
        #expect(line(contact(deceased: false, on: "2020-06-14").ageReference)
            == "\(Self.born.formattedDate()) (age 76)", "a leftover date of death counts only with the flag")
        let unborn = PartialDate(meerkat: "2027-01-01")!
        #expect(line(.today, born: unborn) == unborn.formattedDate())
    }

    @Test func aRelativeCountsAsDeceasedOnlyWhenLinkedToADeceasedContact() {
        let linked = RelatedPerson.contact(contact(deceased: true, on: "2020-06-14"))
        #expect(line(linked.ageReference) == "\(Self.born.formattedDate()) (died at age 69)")
        let unlinked = RelatedPerson.unlinked(name: "Bob", birthday: Self.born)
        #expect(line(unlinked.ageReference) == "\(Self.born.formattedDate()) (age 76)")
    }
}

@Suite struct DirectoryTests {
    @Test func linkedRowPrefersLinkedContactsNameAndBirthday() throws {
        let directory = Directory(
            people: [person(1, "Alice"), person(2, "Bob", birthday: "2015-06-01")],
            rows: [row(10, owner: 1, "Child", linked: 2, name: "Bobby (old)", birthday: "2014-01-01")]
        )
        let tie = try #require(directory.page(for: id(1))?.outgoing.first)
        #expect(tie.other == .contact(person(2, "Bob", birthday: "2015-06-01")))
        #expect(tie.other.displayName == "Bob Smith")
        #expect(tie.other.birthday == PartialDate(meerkat: "2015-06-01"))
        #expect(tie.caption == "Child")
    }

    @Test func birthdayFieldOffHidesRelativesBirthdays() throws {
        let directory = Directory(
            people: [person(1, "Alice"), person(2, "Bob", birthday: "2015-06-01")],
            rows: [row(10, owner: 1, "Child", linked: 2, name: "Bob"),
                   row(11, owner: 1, "Child", name: "Carol", birthday: "2018-03-04")]
        )
        let ties = try #require(directory.page(for: id(1))?.outgoing)
        #expect(ties.count == 2)
        let off = FieldSettings(enabled: FieldSettings.default.enabled.subtracting([.birthday]), customFieldNames: [])
        for tie in ties {
            #expect(tie.other.birthday != nil)
            #expect(off.shownBirthday(tie.other.birthday) == nil)
            #expect(FieldSettings.default.shownBirthday(tie.other.birthday) == tie.other.birthday)
        }
    }

    @Test func relatedGenderComesFromLinkedContactOrRow() throws {
        let directory = Directory(
            people: [person(1, "Alice"), person(2, "Bob", gender: "male"), person(3, "Cy")],
            rows: [row(10, owner: 1, "Child", linked: 2, name: "Bob", gender: "other"),
                   row(11, owner: 1, "Child", name: "Carol", gender: "female"),
                   row(12, owner: 1, "Friend", linked: 3, name: "Cy", gender: "male")]
        )
        let ties = try #require(directory.page(for: id(1))?.outgoing)
        // A linked row shows the contact's gender, never the row's copy, as with birthdays.
        #expect(ties.map(\.other.gender) == ["male", "female", ""])
        #expect(ties.map { FieldSettings.default.shownGender($0.other.gender) } == ["Male", "Female", nil])
        let off = FieldSettings(enabled: FieldSettings.default.enabled.subtracting([.gender]), customFieldNames: [])
        #expect(ties.map { off.shownGender($0.other.gender) } == [nil, nil, nil])
        #expect(FieldSettings.default.shownGender("nonbinary") == "nonbinary")
    }

    @Test func circlesAreDistinctSortedAndSkipArchived() {
        let directory = Directory(people: [
            person(1, "Alice", circles: ["work", "Family"]),
            person(2, "Bob", circles: ["Family", "book club"]),
            person(3, "Cy", archived: true, circles: ["Old Job"]),
            person(4, "Dee"),
        ], rows: [])
        #expect(directory.circles == ["book club", "Family", "work"])
        #expect(Directory(people: [person(1, "Alice")], rows: []).circles.isEmpty)
    }

    @Test func searchFiltersByOneCircleExactly() {
        let directory = Directory(people: [
            person(1, "Zoe", circles: ["Family"]),
            person(2, "Anna", circles: ["Family", "Work"]),
            person(3, "Ben", archived: true, circles: ["Family"]),
            person(4, "Cara", circles: ["Work"]),
        ], rows: [])
        #expect(directory.search("", circle: "Family").map(\.id) == [id(2), id(1)])
        #expect(directory.search("", circle: "family").isEmpty)
        #expect(directory.search("", circle: nil).map(\.id) == [id(2), id(4), id(1)])
        #expect(directory.search("b", circle: "Family").map(\.id) == [id(3)])
        #expect(directory.search("a", circle: "Work").map(\.id) == [id(2), id(4)])
    }

    @Test func unlinkedRowShowsItsOwnNameAndBirthday() throws {
        let directory = Directory(
            people: [person(1, "Alice")],
            rows: [row(10, owner: 1, "Child", name: "Bob", birthday: "--03-04")]
        )
        let tie = try #require(directory.page(for: id(1))?.outgoing.first)
        #expect(tie.other == .unlinked(name: "Bob", birthday: PartialDate(meerkat: "--03-04")))
    }

    @Test func danglingLinkFallsBackToRowCopy() throws {
        let directory = Directory(
            people: [person(1, "Alice")],
            rows: [row(10, owner: 1, "Child", linked: 99, name: "Bob", birthday: "2015-06-01")]
        )
        let tie = try #require(directory.page(for: id(1))?.outgoing.first)
        #expect(tie.other == .unlinked(name: "Bob", birthday: PartialDate(meerkat: "2015-06-01")))
    }

    @Test func incomingTieComesFromOtherContactsRow() throws {
        let directory = Directory(
            people: [person(1, "Carol"), person(2, "Dave")],
            rows: [row(10, owner: 2, "Spouse", linked: 1, name: "Carol")]
        )
        let carol = try #require(directory.page(for: id(1)))
        #expect(carol.outgoing.isEmpty)
        let tie = try #require(carol.incoming.first)
        #expect(carol.incoming.count == 1)
        #expect(tie.direction == .incoming)
        #expect(tie.other == .contact(person(2, "Dave")))
        #expect(tie.caption == "Spouse of")

        let dave = try #require(directory.page(for: id(2)))
        #expect(dave.outgoing.map(\.caption) == ["Spouse"])
        #expect(dave.incoming.isEmpty)
    }

    @Test func reciprocalIncomingRowCollapsesIntoOutgoing() throws {
        let directory = Directory(
            people: [person(1, "Alice"), person(2, "Bob"), person(3, "Carol")],
            rows: [
                row(10, owner: 1, "Spouse", linked: 2, name: "Bob"),
                row(11, owner: 2, "Spouse", linked: 1, name: "Alice"),
                row(12, owner: 3, "Friend", linked: 1, name: "Alice"),
            ]
        )
        let alice = try #require(directory.page(for: id(1)))
        #expect(alice.outgoing.map(\.rowID) == [10])
        #expect(alice.incoming.map(\.rowID) == [12])
        let bob = try #require(directory.page(for: id(2)))
        #expect(bob.outgoing.map(\.rowID) == [11])
        #expect(bob.incoming.isEmpty)
    }

    @Test func outgoingRowsKeepServerOrder() throws {
        let directory = Directory(
            people: [person(1, "Alice")],
            rows: [row(12, owner: 1, "Child", name: "Zed"), row(11, owner: 1, "Child", name: "Amy")]
        )
        #expect(directory.page(for: id(1))?.outgoing.map(\.rowID) == [12, 11])
    }

    @Test func unknownContactHasNoPage() {
        #expect(Directory(people: [person(1, "Alice")], rows: []).page(for: id(2)) == nil)
    }

    @Test func duplicateIdsFromOverlappingPagesKeepTheLastCopy() throws {
        let directory = Directory(
            people: [person(1, "Old"), person(1, "New")],
            rows: [row(10, owner: 1, "Child", name: "Old"), row(10, owner: 1, "Child", name: "New")]
        )
        #expect(directory.search("").map(\.firstName) == ["New"])
        let page = try #require(directory.page(for: id(1)))
        #expect(page.outgoing.map(\.other) == [.unlinked(name: "New", birthday: nil)])
    }

    @Test func emptyQueryListsNonArchivedByDisplayName() {
        let directory = Directory(people: [
            person(1, "Zoe"), person(2, "anna"), person(3, "Ben", archived: true),
            person(4, "Robert", nickname: "Al"),
        ], rows: [])
        // Robert "Al" sorts under R, by first name, not under A.
        #expect(directory.search("  ").map(\.id) == [id(2), id(4), id(1)])
    }

    @Test func searchFindsParentByUnlinkedChildsName() {
        let directory = Directory(
            people: [person(1, "Alice"), person(2, "Carol")],
            rows: [
                row(10, owner: 1, "Child", name: "Theodore"),
                row(11, owner: 2, "Friend", linked: 1, name: "Theodore"),
            ]
        )
        #expect(directory.search("theo").map(\.id) == [id(1)])
    }

    @Test func searchIsCaseAndDiacriticInsensitive() {
        let directory = Directory(people: [person(1, "Zoë", last: "Ångström"), person(2, "Zoe")], rows: [])
        #expect(directory.search("ZOE angstr").map(\.id) == [id(1)])
        #expect(directory.search("zoë").map(\.id) == [id(1), id(2)])
    }

    @Test func searchMatchesEmailPhoneAndNickname() {
        let directory = Directory(people: [
            person(1, "Alice", emails: ["alice@example.org"], phones: ["+1 555 0100"]),
            person(2, "Robert", nickname: "Bobby"),
        ], rows: [])
        #expect(directory.search("example.org").map(\.id) == [id(1)])
        #expect(directory.search("555 0100").map(\.id) == [id(1)])
        #expect(directory.search("bobby").map(\.id) == [id(2)])
    }

    @Test(arguments: [
        (ContactSort.nameAscending, [2, 4, 3, 1], [2, 3, 4]),
        (.nameDescending, [1, 3, 4, 2], [3, 2, 4]),
        (.newestFirst, [4, 3, 2, 1], [3, 2, 4]),
        (.oldestFirst, [1, 2, 3, 4], [2, 3, 4]),
    ])
    func theSortOrdersTheListAndASearchStillPutsArchivedLast(sort: ContactSort, all: [UInt], hits: [UInt]) {
        let directory = Directory(people: [
            person(3, "Bianca"), person(1, "Zoe"), person(4, "Bea", archived: true), person(2, "ab"),
        ], rows: [])
        #expect(directory.search("", includeArchived: true, sort: sort).map(\.id.rawValue) == all)
        #expect(directory.search("b", sort: sort).map(\.id.rawValue) == hits)
        #expect(directory.search("", sort: sort).map(\.id.rawValue) == all.filter { $0 != 4 })
    }

    @Test func searchListsArchivedMatchesLast() {
        let directory = Directory(people: [
            person(1, "Anna", archived: true), person(2, "Anne"), person(3, "Bea"),
        ], rows: [])
        #expect(directory.search("ann").map(\.id) == [id(2), id(1)])
    }

    @Test func linkToArchivedContactStillResolves() throws {
        let directory = Directory(
            people: [person(1, "Alice"), person(2, "Gran", archived: true)],
            rows: [row(10, owner: 1, "Grandmother", linked: 2, name: "Gran")]
        )
        let tie = try #require(directory.page(for: id(1))?.outgoing.first)
        #expect(tie.other == .contact(person(2, "Gran", archived: true)))
    }

    @Test func activityShowsOnEachParticipantsPageWithTheOthers() throws {
        let directory = Directory(
            people: [person(1, "Carol"), person(2, "Alice"), person(3, "Bob"), person(4, "Dave")],
            rows: [],
            activities: [activity(10, "2026-11-15T00:00:00Z", with: [1, 2, 3])]
        )
        for (page, others) in [(1, ["Alice", "Bob"]), (2, ["Bob", "Carol"]), (3, ["Alice", "Carol"])] {
            let shown = try #require(directory.page(for: id(UInt(page)))).activities
            #expect(shown.map(\.id) == [10])
            #expect(shown.first?.people.map(\.firstName) == others, "page \(page)")
        }
        #expect(directory.page(for: id(4))?.activities.isEmpty == true)
    }

    @Test func activityWithOnlyThisContactShowsNoOthers() throws {
        let directory = Directory(people: [person(1, "Alice")], rows: [],
                                  activities: [activity(10, "2026-11-15T00:00:00Z", with: [1])])
        let shown = try #require(directory.page(for: id(1))).activities
        #expect(shown.map(\.id) == [10])
        #expect(shown.first?.people == [])
    }

    @Test func archivedParticipantIsAmongTheOthers() throws {
        let directory = Directory(people: [person(1, "Alice"), person(2, "Gran", archived: true)], rows: [],
                                  activities: [activity(10, "2026-11-15T00:00:00Z", with: [1, 2])])
        #expect(directory.page(for: id(1))?.activities.first?.people == [person(2, "Gran", archived: true)])
    }

    @Test func everyActivityIsListedNewestFirstWithItsPeople() {
        let directory = Directory(
            people: [person(1, "Carol"), person(2, "Alice")], rows: [],
            activities: [
                activity(10, "2026-11-15T00:00:00Z", with: [1, 2]),
                activity(11, "2026-12-01T00:00:00Z", with: [], title: "Museum"),
                activity(12, "2026-11-15T00:00:00Z", with: [2, 99]),
            ]
        )
        let entries = directory.activityEntries(matching: "")
        #expect(entries.map(\.id) == [11, 12, 10])
        #expect(entries.map { $0.people.map(\.firstName) } == [[], ["Alice"], ["Alice", "Carol"]])
        #expect(directory.activityEntries(matching: " \n") == entries)
        #expect(directory.activityEntry(11) == entries[0])
        #expect(directory.activityEntry(9) == nil)
    }

    @Test(arguments: [
        ("CAFE", [1]), (" zoë ", [1]), ("boston", [2]), ("bring", [3]), ("a card", [3]),
        ("Alice Smith", [3, 1]), ("ally", [3, 1]), ("Alice \"Ally\" Smith", [3, 1]), ("tea", []),
    ])
    func activitySearchCoversTheTextAndTheNames(_ query: String, _ expected: [UInt]) {
        func activity(_ raw: UInt, _ title: String, location: String = "", description: String = "",
                      with participants: [UInt]) -> Activity {
            Activity(id: raw, title: title, date: Date(timeIntervalSince1970: Double(raw)), location: location,
                     description: description, participants: Set(participants.map(id)))
        }
        let directory = Directory(
            people: [person(1, "Alice", nickname: "Ally"), person(2, "Zoe", last: "Jones")], rows: [],
            activities: [
                activity(1, "Café", with: [1, 2]),
                activity(2, "Museum", location: "Boston", with: []),
                activity(3, "Dinner", description: "Bring\na card", with: [1]),
            ]
        )
        #expect(directory.activityEntries(matching: query).map(\.id) == expected)
    }

    @Test func activitiesShowNewestFirstThenHigherIdFirst() {
        let directory = Directory(people: [person(1, "Alice")], rows: [], activities: [
            activity(1, "2024-03-01T00:00:00Z", with: [1]),
            activity(2, "2027-01-20T00:00:00Z", with: [1]),
            activity(3, "2025-06-15T00:00:00Z", with: [1]),
            activity(5, "2025-06-15T00:00:00Z", with: [1]),
            activity(4, "2025-06-15T00:00:00Z", with: [1]),
        ])
        #expect(directory.page(for: id(1))?.activities.map(\.id) == [2, 5, 4, 3, 1])
    }

    @Test func duplicateActivityIdKeepsTheLastCopy() {
        let directory = Directory(people: [person(1, "Alice"), person(2, "Bob")], rows: [], activities: [
            activity(10, "2026-11-15T00:00:00Z", with: [1], title: "Old"),
            activity(10, "2026-11-15T00:00:00Z", with: [1, 2], title: "New"),
        ])
        #expect(directory.page(for: id(1))?.activities.map(\.activity.title) == ["New"])
        #expect(directory.page(for: id(2))?.activities.map(\.activity.title) == ["New"])
    }

    @Test func aGiftShowsOnEachContactsPageWithTheOthers() throws {
        let directory = Directory(
            people: [person(1, "Carol"), person(2, "Alice"), person(3, "Bob", archived: true), person(4, "Dave")], rows: [],
            gifts: [gift(10, for: [1, 2, 3, 99]), gift(11, for: [1])]
        )
        #expect(directory.page(for: id(1))?.gifts.map { $0.people.map(\.firstName) } == [[], ["Alice", "Bob"]])
        #expect(directory.page(for: id(2))?.gifts.map { $0.people.map(\.firstName) } == [["Bob", "Carol"]])
        #expect(directory.page(for: id(4))?.gifts.isEmpty == true)
    }

    @Test func giftsShowIdeasThenGivenThenReceivedEachInMeerkatsOrder() {
        let directory = Directory(people: [person(1, "Alice")], rows: [], gifts: [
            gift(1, .other("wished"), "2027", for: [1]), gift(2, .received, "2026-12-05", for: [1]), gift(3, for: [1]),
            gift(4, .given, "2026", for: [1]), gift(5, .given, "2026-12", for: [1]), gift(6, .given, "2026-12-05", for: [1]),
            gift(7, .given, for: [1]), gift(8, .given, "2026-12-05", for: [1]), gift(9, .idea, "2020", for: [1]),
        ])
        #expect(directory.page(for: id(1))?.gifts.map(\.id) == [9, 3, 8, 6, 5, 4, 7, 2, 1])
        #expect(directory.gifts.map(\.id) == [1, 8, 6, 2, 5, 4, 9, 7, 3])
    }

    @Test func duplicateGiftIdKeepsTheLastCopy() {
        let directory = Directory(people: [person(1, "Alice"), person(2, "Bob")], rows: [],
                                  gifts: [gift(10, for: [1]), gift(10, .given, for: [2])])
        #expect(directory.gifts.map(\.status) == [.given])
        #expect(directory.page(for: id(1))?.gifts.isEmpty == true)
    }

    /// A directory is rebuilt whole for each change.
    @Test func aChangeOfAnotherKindKeepsTheGiftsAndAGiftChangeKeepsTheRest() throws {
        let ref = try #require(ThumbnailRef(contact: id(1), version: "a"))
        var alice = person(1, "Alice")
        alice.thumbnail = .pending(ref, stale: nil)
        let directory = Directory(people: [alice, person(2, "Bob")], rows: [row(10, owner: 1, "Child", name: "Kim")],
                                  activities: [activity(20, "2026-11-15T00:00:00Z", with: [1])], gifts: [gift(30, for: [1, 2])])
        let photo = try #require(PhotoRef(meerkat: "a_photo.jpg"))
        let changes: [(String, Directory?)] = [
            ("a contact edit", directory.upserting(person(1, "Alicia"))),
            ("a details edit", directory.updatingDetails(of: id(1)) { $0.note = "New" }),
            ("a photo", directory.updatingPhoto(of: id(1), to: photo, thumbnail: Fixture.jpeg())),
            ("a removed photo", directory.removingPhoto(of: id(1))),
            ("archive", directory.settingArchived(id(1), true)),
            ("thumbnails carried over", directory.carryingThumbnails(from: directory)),
            ("thumbnails filled", directory.filling([ref: Fixture.jpeg()])),
            ("an activity", directory.upserting(activity(21, "2026-11-16T00:00:00Z", with: [2]))),
            ("an activity's delete", directory.removingActivity(20)),
            ("a row", directory.upserting(row(11, owner: 2, "Child", name: "Kim"))),
            ("a row's delete", directory.removingRow(10)),
        ]
        for (name, changed) in changes {
            #expect(changed?.gifts == directory.gifts, "\(name)")
            #expect(changed?.page(for: id(2))?.gifts.map(\.id) == [30], "\(name)")
        }
        for changed in [directory.upserting(gift(31, for: [1])), directory.removingGift(30)] {
            #expect(changed.people == directory.people)
            #expect(changed.rows == directory.rows)
            #expect(changed.activities == directory.activities)
        }
    }

    @Test func removingAPersonTakesThemOffTheirGiftsAndDropsTheOnesOnlyTheyHad() {
        let directory = Directory(people: [person(1, "Alice"), person(2, "Bob")], rows: [],
                                  gifts: [gift(10, for: [1, 2]), gift(11, for: [2]), gift(12, for: [1])])
        let once = directory.removingPerson(id(2))
        #expect(once.gifts == [gift(12, for: [1]), gift(10, for: [1])])
        #expect(once.page(for: id(1))?.gifts.map(\.people) == [[], []])
        #expect(once.removingPerson(id(2)).gifts == once.gifts)
    }

    /// Meerkat 1.8.0's `DeleteContactCascade`, as Bob's delete leaves the others' pages.
    @Test func removingAPersonUnlinksTheirTiesAndKeepsSharedActivities() throws {
        let trip = Activity(id: 20, title: "Trip", date: Date(timeIntervalSince1970: 1_794_700_800),
                            endDate: Date(timeIntervalSince1970: 1_794_873_600), location: "Moor", description: "Rain",
                            participants: [id(1), id(2)])
        let marriage = Period(start: .year(2010), end: .ended(.month(year: 2018, month: 6)))
        let directory = Directory(
            people: [person(1, "Alice"), person(2, "Bob"), person(3, "Carol")],
            rows: [
                RelationshipRow(id: 10, owner: id(1), label: "Spouse", linked: id(2), name: "Robert",
                                birthday: PartialDate(meerkat: "1980-02-03"), gender: "male", period: marriage),
                row(11, owner: 2, "Child", linked: 3, name: "Carol"),
                row(12, owner: 2, "Friend", name: "Dan"),
                row(13, owner: 3, "Parent", linked: 1, name: "Alice"),
            ],
            activities: [
                trip,
                activity(21, "2026-11-16T00:00:00Z", with: [2]),
                activity(22, "2026-11-17T00:00:00Z", with: [1, 3]),
            ]
        )

        let once = directory.removingPerson(id(2))
        let twice = once.removingPerson(id(2))

        for removed in [once, twice] {
            #expect(removed.person(id(2)) == nil)
            #expect(removed.page(for: id(2)) == nil)
            #expect(removed.people.map(\.firstName) == ["Alice", "Carol"])
            let alice = try #require(removed.page(for: id(1)))
            #expect(alice.outgoing.map(\.other) == [.unlinked(name: "Robert", birthday: PartialDate(meerkat: "1980-02-03"),
                                                              gender: "male")])
            #expect(alice.outgoing.map(\.caption) == ["Spouse"])
            #expect(alice.outgoing.map(\.period) == [marriage])
            #expect(removed.page(for: id(3))?.incoming.isEmpty == true, "Bob's own row to Carol is gone")
            #expect(removed.rows.map(\.id) == [10, 13], "Bob's own rows are gone")
            #expect(alice.activities.map(\.id) == [22, 20])
            #expect(alice.activities.first { $0.id == 20 }?.people == [])
            #expect(alice.activities.first { $0.id == 20 }?.activity.endDate == trip.endDate)
            #expect(removed.activities.map(\.id) == [22, 21, 20], "an activity left with no one stays")
            #expect(removed.activities.first { $0.id == 21 }?.participants == [])
        }
        #expect(twice.rows == once.rows)
        #expect(twice.activities == once.activities)
        #expect(twice.people == once.people)
    }

    @Test func removingAnUnknownPersonChangesNothing() {
        let directory = Directory(people: [person(1, "Alice")], rows: [row(10, owner: 1, "Child", linked: 9, name: "Kim")],
                                  activities: [activity(20, "2026-11-15T00:00:00Z", with: [1, 8])])
        let removed = directory.removingPerson(id(7))
        #expect(removed.people == directory.people)
        #expect(removed.rows == directory.rows)
        #expect(removed.activities == directory.activities)
    }

    /// Meerkat 1.8.0's `contactDisplayName(contact, { nickname: true })`.
    @Test func displayNameIsFirstQuotedNicknameLastAndNeverEmpty() {
        #expect(person(1, "Robert", nickname: "Bob").displayName == "Robert \"Bob\" Smith")
        #expect(person(1, "Robert", nickname: "  ").displayName == "Robert Smith")
        #expect(person(1, " Robert ", nickname: " Bob ").displayName == "Robert \"Bob\" Smith")
        #expect(person(1, "", nickname: "Bob").displayName == "\"Bob\" Smith")
        #expect(person(1, "Robert", last: "", nickname: "Bob").displayName == "Robert \"Bob\"")
        #expect(person(1, "", last: "", nickname: "Bob").displayName == "\"Bob\"")
        #expect(person(1, "", last: "").displayName == "Unnamed")
    }
}

private func id(_ raw: UInt) -> ContactID { ContactID(rawValue: raw) }

private func person(
    _ raw: UInt, _ first: String, last: String = "Smith", nickname: String = "",
    birthday: String = "", archived: Bool = false, emails: [String] = [], phones: [String] = [],
    gender: String = "", circles: [String] = []
) -> Person {
    Person(id: id(raw), firstName: first, lastName: last, nickname: nickname,
           birthday: PartialDate(meerkat: birthday), isArchived: archived, thumbnail: .none, photo: nil,
           details: ContactDetails(emails: emails.map { LabeledValue(label: "", value: $0) },
                                   phones: phones.map { LabeledValue(label: "", value: $0) }, gender: gender),
           circles: circles)
}

private func row(
    _ rowID: UInt, owner: UInt, _ label: String, linked: UInt? = nil, name: String,
    birthday: String = "", gender: String = ""
) -> RelationshipRow {
    RelationshipRow(id: rowID, owner: id(owner), label: label, linked: linked.map(id),
                    name: name, birthday: PartialDate(meerkat: birthday), gender: gender)
}

private func activity(_ raw: UInt, _ date: String, with participants: [UInt], title: String = "Dinner") -> Activity {
    Activity(id: raw, title: title, date: try! Date.ISO8601FormatStyle().parse(date), location: "",
             description: "", participants: Set(participants.map(id)))
}

private func gift(_ raw: UInt, _ status: GiftStatus = .idea, _ date: String = "", for contacts: [UInt]) -> Gift {
    Gift(id: raw, title: "Tea", description: "", url: "", status: status, date: PeriodDate(meerkat: date),
         contacts: Set(contacts.map(id)))
}
