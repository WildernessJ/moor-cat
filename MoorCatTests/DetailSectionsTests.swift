import Foundation
import Testing
@testable import MoorCat

@Suite struct DetailSectionsTests {
    @Test func emptyAndWhitespaceFieldsDoNotShow() {
        let details = ContactDetails(phones: [LabeledValue(label: "cell", value: "  ")],
                                     organization: " \n", department: "Research")
        let sections = detailSections(for: person(details), settings: .hidingEmpty, maps: .apple)
        #expect(rows(sections) == [Pair("Department", "Research")])
        #expect(sections.map(\.group) == [.work])
    }

    @Test func disabledFieldsDoNotShow() {
        let details = ContactDetails(emails: [LabeledValue(label: "", value: "ada@example.org")],
                                     phones: [LabeledValue(label: "", value: "555 0100")],
                                     organization: "Analytical Society")
        let settings = FieldSettings(enabled: [.phones], customFieldNames: [], hidesEmpty: true)
        #expect(rows(detailSections(for: person(details), settings: settings, maps: .apple)) == [Pair("Phone", "555 0100")])
    }

    @Test func neverChosenSettingsHideRoleAndWorkInformation() {
        let details = ContactDetails(jobTitle: "Engineer", role: "Lead", workInformation: "Night shifts")
        let settings = FieldSettings(StoredFieldSettings(enabled: nil, customFieldNames: nil, hidesEmpty: true), birthdayFilter: .all)
        #expect(rows(detailSections(for: person(details), settings: settings, maps: .apple)) == [Pair("Job Title", "Engineer")])

        let chosen = FieldSettings(StoredFieldSettings(enabled: ["role", "work_information"], customFieldNames: nil, hidesEmpty: true), birthdayFilter: .all)
        #expect(rows(detailSections(for: person(details), settings: chosen, maps: .apple))
            == [Pair("Role", "Lead"), Pair("Work Information", "Night shifts")])
    }

    @Test func unknownFieldKeysAreDropped() {
        let settings = FieldSettings(StoredFieldSettings(enabled: ["phones", "shoe_size", ""], customFieldNames: nil, hidesEmpty: true), birthdayFilter: .all)
        #expect(settings.enabled == [.phones])
    }

    @Test func customFieldsComeLastInTheAccountsOrder() {
        let details = ContactDetails(organization: "Acme",
                                     customFields: ["Allergies": "Nuts", "Shirt size": "M", "Pet": " ", "Old": "x"])
        let settings = FieldSettings(enabled: [.organization], customFieldNames: ["Shirt size", "Pet", "Allergies"], hidesEmpty: true)
        let sections = detailSections(for: person(details), settings: settings, maps: .apple)
        #expect(sections.map(\.group) == [.work, .custom])
        #expect(rows(Array(sections.suffix(1))) == [Pair("Shirt size", "M"), Pair("Allergies", "Nuts")])
    }

    @Test func sectionsFollowMeerkatsGroupOrder() {
        let details = ContactDetails(phones: [LabeledValue(label: "", value: "555 0100")], prefix: "Dr.",
                                     organization: "Acme", gender: "female", howWeMet: "School",
                                     customFields: ["Pet": "Cat"],
                                     employment: EmploymentHistory([job(1, organization: "Acme", start: "2021")]))
        let settings = FieldSettings(enabled: FieldSettings.default.enabled, customFieldNames: ["Pet"], hidesEmpty: true)
        let sections = detailSections(for: person(details), settings: settings, maps: .apple)
        #expect(sections.map(\.group) == [.communication, .name, .work, .employment, .personal, .about, .custom])
        #expect(sections.first { $0.group == .employment }?.title == "Employment History")
    }

    @Test func jobsShowInMeerkatsOrderWithTheCurrentJobAsCurrent() {
        let history = EmploymentHistory([
            job(1, organization: "Globex", start: "2012", end: "2015"),
            job(2, organization: "Acme", start: "2021"),
            job(3, organization: "Initech", start: "2016", end: "2019"),
        ])
        #expect(rows(detailSections(for: person(ContactDetails(employment: history)), settings: .hidingEmpty, maps: .apple)) == [
            Pair("2021 – Current", "Acme"), Pair("2016 – 2019", "Initech"), Pair("2012 – 2015", "Globex"),
        ])
    }

    @Test func jobsShowWhateverTheFieldSettings() {
        let details = ContactDetails(organization: "Acme",
                                     employment: EmploymentHistory([job(1, organization: "Acme", start: "2021")]))
        let none = FieldSettings(enabled: [], customFieldNames: [], hidesEmpty: true)
        #expect(rows(detailSections(for: person(details), settings: none, maps: .apple)) == [Pair("2021 – Current", "Acme")])
    }

    @Test func hiddenJobsLeaveNoSectionEvenWhenTheAppCanEdit() {
        let details = ContactDetails(organization: "Acme",
                                     employment: EmploymentHistory([job(1, organization: "Acme", start: "2021")]))
        let hiding = FieldSettings(enabled: [.organization], customFieldNames: [], on: .v2, hiding: [.employmentHistory])
        let sections = detailSections(for: person(details), settings: hiding, maps: .apple, editable: [.employment])
        #expect(sections.map(\.group) == [.work])
    }

    @Test func jobLinesFollowMeerkatsWebUI() {
        let history = EmploymentHistory([
            job(1, organization: "Acme", department: "Research", jobTitle: "Engineer", role: "Lead", start: "2021",
                notes: "Badge 7\nRemote"),
            job(2, organization: " ", department: "Sales", jobTitle: "", role: "Closer", start: "2019", end: "2020"),
            job(3, department: " ", jobTitle: "Tutor", start: "2017", end: "2018"),
            job(4, start: "2015", end: "2016"),
        ])
        #expect(rows(detailSections(for: person(ContactDetails(employment: history)), settings: .hidingEmpty, maps: .apple)) == [
            Pair("2021 – Current", "Acme\nEngineer · Research · Lead\nBadge 7\nRemote"),
            Pair("2019 – 2020", "Sales\nCloser"),
            Pair("2017 – 2018", "Tutor"),
            Pair("2015 – 2016", "Job"),
        ])
    }

    @Test func unknownOrUnreadableDatesShowUnknown() {
        let history = EmploymentHistory([
            job(1, organization: "Acme"),
            job(2, organization: "Globex", start: "2015", end: "someday"),
            job(3, organization: "Initech", start: "2015-02-30", end: "2014"),
        ])
        #expect(rows(detailSections(for: person(ContactDetails(employment: history)), settings: .hidingEmpty, maps: .apple)).map(\.label)
            == ["Unknown – Current", "Unknown – 2014", "2015 – Unknown"])
    }

    @Test func monthAndDayDatesNameTheMonth() throws {
        let history = EmploymentHistory([job(1, organization: "Acme", start: "2015-03", end: "2019-11-15")])
        let label = try #require(detailSections(for: person(ContactDetails(employment: history)), settings: .hidingEmpty, maps: .apple)
            .first?.rows.first?.label)
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        let months = calendar.monthSymbols
        let parts = label.components(separatedBy: " – ")
        try #require(parts.count == 2)
        #expect(parts[0].contains(months[2]) && parts[0].contains("2015"))
        #expect(parts[1].contains(months[10]) && parts[1].contains("15") && parts[1].contains("2019"))
    }

    @Test func notesNewestFirstUnderTheirDayWithTheirIds() {
        let rows = noteRows(ContactNotes([
            note(1, "2025-06-15T12:00:00Z", "Older"),
            note(2, "2026-11-15T12:00:00Z", "  Newer\n\nSecond paragraph \n"),
            note(3, "2026-11-16T12:00:00Z", " \n "),
        ]))
        #expect(rows.map(\.id) == [2, 1], "a blank note gets no row")
        #expect(rows.map { Pair($0.row.label, $0.row.value) } == [
            Pair(day("2026-11-15"), "Newer\n\nSecond paragraph"), Pair(day("2025-06-15"), "Older"),
        ])
    }

    @Test func notesAreNotADetailSection() {
        let details = ContactDetails(customFields: ["Pet": "Cat"], notes: ContactNotes([note(1, "2026-11-15T12:00:00Z", "Hi")]))
        let settings = FieldSettings(enabled: FieldSettings.default.enabled, customFieldNames: ["Pet"], hidesEmpty: true)
        #expect(rows(detailSections(for: person(details), settings: settings, maps: .apple)) == [Pair("Pet", "Cat")])
    }

    /// The web UI saves a picked day as midnight UTC and shows the UTC day, so a note shows the
    /// same day at both ends of it in any time zone this runs in.
    @Test(arguments: ["2026-11-15T00:00:00Z", "2026-11-15T00:30:00Z", "2026-11-15T23:30:00Z"])
    func noteShowsTheUTCDayLikeMeerkatsWebUI(_ date: String) {
        #expect(noteRows(ContactNotes([note(1, date, "Hi")])).map(\.row.label) == [day("2026-11-15")])
    }

    @Test func aLongNoteShowsInFull() {
        let long = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 178) + "End of the note."
        #expect(long.count == 5_000)
        #expect(noteRows(ContactNotes([note(1, "2026-11-15T12:00:00Z", long)])).map(\.row.value) == [long])
    }

    @Test func circlesShowInMeerkatsOrder() {
        var contact = person(ContactDetails())
        contact.circles = ["Work", " Family ", "  ", "Book Club"]
        #expect(headerCircles(for: contact) == "Work, Family, Book Club")
    }

    @Test func noCirclesNoLine() {
        var contact = person(ContactDetails())
        #expect(headerCircles(for: contact) == nil)
        contact.circles = [" "]
        #expect(headerCircles(for: contact) == nil)
    }

    @Test func remindersShowSoonestFirstWithTheirDayRecurrenceAndOverdueMark() {
        let details = ContactDetails(reminders: ContactReminders([
            Reminder(id: 3, message: "Plan a visit", remindAt: utc("2027-01-10T00:00:00Z"), recurrence: .quarterly),
            Reminder(id: 1, message: "  Call Ada\nabout the Engine  ", remindAt: utc("2026-11-30T00:00:00Z"),
                     recurrence: .once),
            Reminder(id: 2, message: "Send a card", remindAt: utc("2026-12-05T00:00:00Z"), recurrence: .yearly),
            Reminder(id: 4, message: "Later", remindAt: utc("2027-02-01T00:00:00Z"), recurrence: .other("fortnightly")),
        ]))
        let rows = reminderRows(for: person(details), today: CalendarDay(2026, 12, 5))
        #expect(rows == [
            ReminderRow(id: 1, message: "Call Ada\nabout the Engine", day: day("2026-11-30"), recurrence: nil,
                        isOverdue: true, byMail: false, isFlexible: false),
            ReminderRow(id: 2, message: "Send a card", day: day("2026-12-05"), recurrence: "Yearly",
                        isOverdue: false, byMail: false, isFlexible: false),
            ReminderRow(id: 3, message: "Plan a visit", day: day("2027-01-10"), recurrence: "Quarterly",
                        isOverdue: false, byMail: false, isFlexible: false),
            ReminderRow(id: 4, message: "Later", day: day("2027-02-01"), recurrence: "fortnightly",
                        isOverdue: false, byMail: false, isFlexible: false),
        ])
    }

    /// Meerkat's web UI shows "Flexible" only on a reminder that repeats, and "Email" on any.
    @Test func reminderShowsEmailAndFlexibleAsTheWebDoes() {
        let details = ContactDetails(reminders: ContactReminders([
            Reminder(id: 1, message: "Call", remindAt: utc("2026-12-01T00:00:00Z"), recurrence: .once,
                     byMail: true, reoccursFromCompletion: true),
            Reminder(id: 2, message: "Visit", remindAt: utc("2026-12-02T00:00:00Z"), recurrence: .monthly,
                     reoccursFromCompletion: true),
            Reminder(id: 3, message: "Card", remindAt: utc("2026-12-03T00:00:00Z"), recurrence: .yearly),
        ]))
        let rows = reminderRows(for: person(details), today: CalendarDay(2026, 11, 1))
        #expect(rows.map(\.byMail) == [true, false, false])
        #expect(rows.map(\.isFlexible) == [false, true, false])
    }

    @Test func noRemindersNoSection() {
        let details = ContactDetails(organization: "Acme", notes: ContactNotes([note(1, "2026-11-15T12:00:00Z", "Hi")]))
        #expect(reminderRows(for: person(details), today: CalendarDay(2026, 12, 6)).isEmpty)
    }

    /// The day shown is the UTC day Meerkat stores, in any time zone, while overdue goes by the
    /// local date: on the evening of December 5 in Los Angeles it is already December 6 in UTC.
    @Test func reminderShowsTheUTCDayAndIsOverdueByTheLocalDate() {
        let details = ContactDetails(reminders: ContactReminders([
            Reminder(id: 1, message: "Call", remindAt: utc("2026-12-05T00:00:00Z"), recurrence: .once),
        ]))
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        let evening = reminderRows(for: person(details),
                                   today: CalendarDay(utc("2026-12-06T07:59:00Z"), in: losAngeles))
        #expect(evening.map(\.day) == [day("2026-12-05")])
        #expect(evening.map(\.isOverdue) == [false])
        let midnight = reminderRows(for: person(details),
                                    today: CalendarDay(utc("2026-12-06T08:00:00Z"), in: losAngeles))
        #expect(midnight.map(\.isOverdue) == [true])
    }

    @Test func fullNameShowsOnlyWhenItSaysMoreThanTheDisplayName() {
        let parts = ContactDetails(prefix: "Dr.", middleName: "Jane", suffix: "Jr.")
        #expect(rows(detailSections(for: person(parts), settings: .hidingEmpty, maps: .apple))
            == [Pair("Full Name", "Dr. Ada Jane Lovelace Jr.")])

        let noPrefix = FieldSettings(enabled: [.middleName, .suffix], customFieldNames: [], hidesEmpty: true)
        #expect(rows(detailSections(for: person(parts), settings: noPrefix, maps: .apple))
            == [Pair("Full Name", "Ada Jane Lovelace Jr.")])

        let hidden = FieldSettings(enabled: [], customFieldNames: [], hidesEmpty: true)
        #expect(detailSections(for: person(parts), settings: hidden, maps: .apple).isEmpty)

        let nicknamed = person(ContactDetails(), nickname: "Addie")
        #expect(rows(detailSections(for: nicknamed, settings: .hidingEmpty, maps: .apple))
            == [Pair("Nickname", "Addie")], "the title already shows first and last name")
    }

    @Test func anEditableGroupShowsEmptyInItsPlace() {
        let details = ContactDetails(jobTitle: "Engineer", gender: "female")
        #expect(detailSections(for: person(details), settings: .hidingEmpty, maps: .apple).map(\.group) == [.work, .personal])
        let editable = detailSections(for: person(details), settings: .hidingEmpty, maps: .apple, editable: [.employment])
        #expect(editable.map(\.group) == [.work, .employment, .personal])
        #expect(editable[1].rows.isEmpty)
        #expect(editable[1].title == "Employment History")
    }

    @Test func birthdayHasNoRow() {
        let ada = Person(id: ContactID(rawValue: 1), firstName: "Ada", lastName: "Lovelace", nickname: "",
                         birthday: PartialDate(meerkat: "1815-12-10"), isArchived: false, thumbnail: .none,
                         photo: nil, details: ContactDetails())
        #expect(detailSections(for: ada, settings: .hidingEmpty, maps: .apple).isEmpty)
    }

    @Test func aLifeEventRowShowsItsDateWithNoAgeThenTheTypeAndTheNote() {
        func row(_ type: String, _ date: String, _ note: String) -> Pair {
            let row = lifeEventRow(LifeEvent(id: 1, type: type, date: PartialDate(meerkat: date), note: note))
            return Pair(row.label, row.value)
        }
        #expect(row("Wedding", "1990-06-12", " In the rain,\nat home \n")
            == Pair(day("1990-06-12"), "Wedding\nIn the rain,\nat home"))
        #expect(row("Anniversary", "--06-12", " ") == Pair(day("--06-12"), "Anniversary"))
        #expect(!row("Anniversary", "--06-12", "").label.contains("2000"), "no year is made up")
        #expect(row("Anniversary", "1990-02-30", "") == Pair("Unknown Date", "Anniversary"))
    }

    @Test func aGiftRowShowsItsStatusDateNotesOthersAndASafeLink() throws {
        func gift(_ id: UInt, _ status: GiftStatus, _ date: String = "", description: String = "", url: String = "",
                  for contacts: Set<UInt> = [1]) -> Gift {
            Gift(id: id, title: " Tea ", description: description, url: url, status: status, date: PeriodDate(meerkat: date),
                 contacts: Set(contacts.map(ContactID.init(rawValue:))))
        }
        let people = [Sample.person(1, "Alice"), Sample.person(2, "Zoe"), Sample.person(3, "Bob")]
        let directory = Directory(people: people, rows: [], gifts: [
            gift(1, .idea, "2026-06", description: " Green \n", url: " shop.example.org/tea?size=2 ", for: [1, 2, 3]),
            gift(2, .given, url: "javascript:alert(1)"),
            gift(3, .received, url: "the shop in town", for: [1, 2]),
        ])
        let page = try #require(directory.page(for: ContactID(rawValue: 1)))

        #expect(giftRows(for: page, settings: .hidingEmpty) == [
            GiftRow(id: 1, title: "Tea", caption: "Idea · \(PeriodDate.month(year: 2026, month: 6).formatted())",
                    description: "Green", others: "Also for Bob Smith, Zoe Smith",
                    link: URL(string: "https://shop.example.org/tea?size=2")),
            GiftRow(id: 2, title: "Tea", caption: "Given", description: "javascript:alert(1)", others: nil, link: nil),
            GiftRow(id: 3, title: "Tea", caption: "Received", description: "the shop in town",
                    others: "Also from Zoe Smith", link: nil),
        ])
        let hiding = FieldSettings(enabled: [], customFieldNames: [], on: .v2, hiding: [.gifts])
        #expect(giftRows(for: page, settings: hiding).isEmpty)
    }

    @Test func deceasedRowShowsTheDateOrYes() throws {
        let withDate = ContactDetails(isDeceased: true, deceasedDate: PartialDate(meerkat: "1852-11-27"))
        let row = try #require(detailSections(for: person(withDate), settings: .hidingEmpty, maps: .apple).first?.rows.first)
        #expect(row.label == "Deceased")
        #expect(row.value.contains("1852") && !row.value.contains("age"))

        let noDate = ContactDetails(isDeceased: true)
        #expect(rows(detailSections(for: person(noDate), settings: .hidingEmpty, maps: .apple)) == [Pair("Deceased", "Yes")])

        let alive = ContactDetails(isDeceased: false, deceasedDate: PartialDate(meerkat: "1852-11-27"))
        #expect(detailSections(for: person(alive), settings: .hidingEmpty, maps: .apple).isEmpty)
    }

    @Test(arguments: [("male", "Male"), ("prefer_not_to_say", "Prefer not to say"), ("nonbinary", "nonbinary")])
    func genderShowsItsLabel(_ raw: String, _ shown: String) {
        #expect(rows(detailSections(for: person(ContactDetails(gender: raw)), settings: .hidingEmpty, maps: .apple))
            == [Pair("Gender", shown)])
    }

    @Test func typedValuesAreLabelledByTypeOrFieldName() {
        let details = ContactDetails(
            emails: [LabeledValue(label: "work", value: "a@example.org"),
                     LabeledValue(label: "", value: "b@example.org")],
            phones: [LabeledValue(label: "cell", value: "555 0100")],
            addresses: [PostalAddress(label: "", street: "1 Main St", city: "", region: "", postal: "", country: "")],
            urls: [LabeledValue(label: "", value: "example.org")],
            impps: [LabeledValue(label: "telegram", value: "@ada")]
        )
        let rows = detailSections(for: person(details), settings: .hidingEmpty, maps: .apple).flatMap(\.rows)
        #expect(rows.map(\.label) == ["Work", "Email", "Cell", "Address", "Website", "Telegram"])
        #expect(rows.last?.action == nil)
    }

    @Test func phoneCallsWithOnlyDialableCharacters() {
        #expect(link(phone: "+1 (555) 010-0100") == "tel:+15550100100")
        #expect(link(phone: "*31#555") == "tel:*31%23555")
        #expect(link(phone: "ask her") == nil)
    }

    @Test func phoneMenuOffersMessageAndFaceTimeWithDigitsOnly() {
        #expect(menu(phone: "+1 (555) 010-0100") == ["message sms:+15550100100", "faceTime facetime:+15550100100"])
        #expect(menu(phone: "*31#555") == ["message sms:31555", "faceTime facetime:31555"])
        #expect(menu(phone: "ask her") == [])
    }

    /// iOS shows its Call prompt for a FaceTime link to an email address, then starts no call.
    /// Five link forms failed on Jason's iPhone, so email rows offer no FaceTime (#44).
    @Test func emailMenuOffersNoFaceTime() {
        #expect(menu(email: "ada@example.org") == [])
        #expect(menu(website: "example.org") == [])
    }

    @Test func emailOpensMail() {
        #expect(link(email: " ada@example.org ") == "mailto:ada@example.org")
    }

    @Test(arguments: [
        (MapsApp.apple, "https://maps.apple.com/?q=1%20Main%20St%2C%20Springfield%2C%20IL%2C%2062701%2C%20USA"),
        (MapsApp.google, "comgooglemaps://?q=1%20Main%20St%2C%20Springfield%2C%20IL%2C%2062701%2C%20USA"),
        (MapsApp.waze, "waze://?q=1%20Main%20St%2C%20Springfield%2C%20IL%2C%2062701%2C%20USA"),
    ])
    func addressOpensTheChosenMapsAppWithTheWholeAddress(_ app: MapsApp, _ link: String) throws {
        let address = PostalAddress(label: "home", street: "1 Main St", city: "Springfield", region: "IL",
                                    postal: "62701", country: "USA")
        let row = try #require(detailSections(for: person(ContactDetails(addresses: [address])), settings: .hidingEmpty, maps: app)
            .first?.rows.first)
        #expect(row.value == "1 Main St\nSpringfield IL 62701\nUSA")
        #expect(row.action?.url?.absoluteString == link)
        #expect(row.action?.menuLinks == [])
    }

    @Test(arguments: [
        ("https://example.org/a?b=1", "https://example.org/a?b=1"),
        ("HTTP://example.org", "HTTP://example.org"),
        ("example.org/ada", "https://example.org/ada"),
        ("localhost:8080", "https://localhost:8080"),
    ])
    func websiteOpensHttpLinks(_ value: String, _ url: String) {
        #expect(link(website: value) == url)
    }

    @Test(arguments: ["javascript:alert(1)", "JavaScript://%0Aalert(1)", "file:///etc/passwd", "mailto:a@example.org",
                      "ftp://example.org", "https://", "two words"])
    func websiteWithAnotherSchemeShowsWithoutALink(_ value: String) throws {
        let details = ContactDetails(urls: [LabeledValue(label: "", value: value)])
        let row = try #require(detailSections(for: person(details), settings: .hidingEmpty, maps: .apple).first?.rows.first)
        #expect(row.value == value)
        #expect(row.action == nil)
    }
}

private extension FieldSettings {
    /// Meerkat's default fields, on an account that hides the empty ones.
    static let hidingEmpty = FieldSettings(enabled: FieldSettings.default.enabled, customFieldNames: [], hidesEmpty: true)
}

@Suite struct EmptyFieldRowTests {
    private static let everyField = FieldSettings(enabled: Set(ContactField.allCases), customFieldNames: ["Pet", "Shirt size"])

    @Test func anAccountThatShowsEmptyFieldsGetsARowForEachEnabledField() {
        let sections = detailSections(for: person(ContactDetails()), settings: Self.everyField, maps: .apple)
        #expect(sections.map(\.title) == ["Communication", "Name", "Work", "Personal", "About", "Custom Fields"])
        #expect(sections.map { $0.rows.map(\.label) } == [
            ["Email", "Phone", "Address", "Websites", "Messaging"],
            ["Prefix", "Middle Name", "Suffix", "Nickname"],
            ["Organization", "Department", "Job Title", "Role", "Work Information"],
            ["Gender", "Birthday", "Anniversary", "Deceased"],
            ["How We Met", "Food Preferences", "Additional Contact Information"],
            ["Pet", "Shirt size"],
        ])
        #expect(sections.flatMap(\.rows).allSatisfy { $0.value == "—" && $0.isEmpty && $0.action == nil })
    }

    @Test func aFieldThatIsOffGetsNoRowEvenWhenItIsEmpty() {
        let settings = FieldSettings(enabled: [.phones, .birthday], customFieldNames: [])
        #expect(rows(detailSections(for: person(ContactDetails()), settings: settings, maps: .apple))
            == [Pair("Phone", "—"), Pair("Birthday", "—")])
    }

    @Test func valuesKeepTheirPlaceBetweenEmptyRows() {
        let details = ContactDetails(phones: [LabeledValue(label: "cell", value: "555 0100"), LabeledValue(label: "", value: " ")],
                                     prefix: "Dr.", isDeceased: true, customFields: ["Pet": " ", "Shirt size": "M"])
        let ada = person(details, birthday: PartialDate(meerkat: "1815-12-10"))
        let settings = FieldSettings(enabled: [.emails, .phones, .prefix, .suffix, .birthday, .gender, .isDeceased],
                                     customFieldNames: ["Pet", "Shirt size"])
        #expect(rows(detailSections(for: ada, settings: settings, maps: .apple)) == [
            Pair("Email", "—"), Pair("Cell", "555 0100"),
            Pair("Full Name", "Dr. Ada Lovelace"), Pair("Suffix", "—"),
            Pair("Gender", "—"), Pair("Deceased", "Yes"),
            Pair("Pet", "—"), Pair("Shirt size", "M"),
        ], "the header shows the birthday, and Full Name the prefix")
    }

    @Test func onMeerkat2ThePronounsFollowTheGenderAndTheNoteEndsTheAboutSection() {
        let everyField = FieldSettings(enabled: Set(ContactField.allCases), customFieldNames: [], on: .v2)
        let empty = detailSections(for: person(ContactDetails()), settings: everyField, maps: .apple)
        #expect(empty.map { $0.rows.map(\.label) }.suffix(2) == [
            ["Gender", "Pronouns", "Birthday", "Deceased"],
            ["How We Met", "Food Preferences", "Additional Contact Information", "Note"],
        ])

        var details = ContactDetails(gender: "Male presenting")
        details.pronouns = "they/them"
        details.note = "Likes tea\nand cake "
        let hiding = FieldSettings(enabled: [.gender, .note], customFieldNames: [], hidesEmpty: true, on: .v2)
        #expect(rows(detailSections(for: person(details), settings: hiding, maps: .apple)) == [
            Pair("Gender", "Male presenting"), Pair("Pronouns", "they/them"), Pair("Note", "Likes tea\nand cake"),
        ])
        #expect(rows(detailSections(for: person(ContactDetails(gender: "male")), settings: hiding, maps: .apple))
            == [Pair("Gender", "Male")], "no empty rows")

        let noGender = FieldSettings(enabled: [.birthday], customFieldNames: [], hidesEmpty: true, on: .v2)
        #expect(detailSections(for: person(details), settings: noGender, maps: .apple).isEmpty)
    }

    @Test func aDashThatTheUserTypedIsAValue() throws {
        let settings = FieldSettings(enabled: [.role], customFieldNames: [])
        let row = try #require(detailSections(for: person(ContactDetails(role: "—")), settings: settings, maps: .apple)
            .first?.rows.first)
        #expect(!row.isEmpty)
    }

    @Test func hidingEmptyFieldsLeavesOnlyTheValues() {
        let settings = FieldSettings(enabled: Self.everyField.enabled, customFieldNames: ["Pet"], hidesEmpty: true)
        #expect(detailSections(for: person(ContactDetails()), settings: settings, maps: .apple).isEmpty)
        #expect(rows(detailSections(for: person(ContactDetails(role: "Lead")), settings: settings, maps: .apple))
            == [Pair("Role", "Lead")])
    }
}

private struct Pair: Equatable, CustomStringConvertible {
    let label: String
    let value: String
    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var description: String { "\(label): \(value)" }
}

private func rows(_ sections: [DetailSection]) -> [Pair] {
    sections.flatMap(\.rows).map { Pair($0.label, $0.value) }
}

private func person(_ details: ContactDetails, nickname: String = "", birthday: PartialDate? = nil) -> Person {
    Person(id: ContactID(rawValue: 1), firstName: "Ada", lastName: "Lovelace", nickname: nickname, birthday: birthday,
           isArchived: false, thumbnail: .none, photo: nil, details: details)
}

private func job(
    _ id: UInt, organization: String = "", department: String = "", jobTitle: String = "", role: String = "",
    start: String = "", end: String = "", notes: String = ""
) -> Job {
    Job(id: id, organization: organization, department: department, jobTitle: jobTitle, role: role,
        start: PeriodDate(meerkat: start), end: PeriodEnd(meerkat: end), notes: notes)
}

private func note(_ id: UInt, _ date: String, _ content: String) -> Note {
    Note(id: id, date: try! Date.ISO8601FormatStyle().parse(date), content: content)
}

private func utc(_ instant: String) -> Date {
    try! Date.ISO8601FormatStyle().parse(instant)
}

/// How the app shows a calendar day elsewhere on the contact page.
private func day(_ meerkat: String) -> String {
    PartialDate(meerkat: meerkat)!.formattedDate()
}

private func link(phone: String? = nil, email: String? = nil, website: String? = nil) -> String? {
    let details = ContactDetails(emails: email.map { [LabeledValue(label: "", value: $0)] } ?? [],
                                 phones: phone.map { [LabeledValue(label: "", value: $0)] } ?? [],
                                 urls: website.map { [LabeledValue(label: "", value: $0)] } ?? [])
    return detailSections(for: person(details), settings: .hidingEmpty, maps: .apple).first?.rows.first?.action?.url?.absoluteString
}

private func menu(phone: String? = nil, email: String? = nil, website: String? = nil) -> [String] {
    let details = ContactDetails(emails: email.map { [LabeledValue(label: "", value: $0)] } ?? [],
                                 phones: phone.map { [LabeledValue(label: "", value: $0)] } ?? [],
                                 urls: website.map { [LabeledValue(label: "", value: $0)] } ?? [])
    let action = detailSections(for: person(details), settings: .hidingEmpty, maps: .apple).first?.rows.first?.action
    return (action?.menuLinks ?? []).map { "\($0.kind) \($0.url.absoluteString)" }
}
