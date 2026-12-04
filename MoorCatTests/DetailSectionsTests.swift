import Foundation
import Testing
@testable import MoorCat

@Suite struct DetailSectionsTests {
    @Test func emptyAndWhitespaceFieldsDoNotShow() {
        let details = ContactDetails(phones: [LabeledValue(label: "cell", value: "  ")],
                                     organization: " \n", department: "Research")
        let sections = detailSections(for: person(details), settings: .default)
        #expect(rows(sections) == [Pair("Department", "Research")])
        #expect(sections.map(\.group) == [.work])
    }

    @Test func disabledFieldsDoNotShow() {
        let details = ContactDetails(emails: [LabeledValue(label: "", value: "ada@example.org")],
                                     phones: [LabeledValue(label: "", value: "555 0100")],
                                     organization: "Analytical Society")
        let settings = FieldSettings(enabled: [.phones], customFieldNames: [])
        #expect(rows(detailSections(for: person(details), settings: settings)) == [Pair("Phone", "555 0100")])
    }

    @Test func neverChosenSettingsHideRoleAndWorkInformation() {
        let details = ContactDetails(jobTitle: "Engineer", role: "Lead", workInformation: "Night shifts")
        let settings = FieldSettings(meerkatEnabled: nil, customFieldNames: nil)
        #expect(rows(detailSections(for: person(details), settings: settings)) == [Pair("Job Title", "Engineer")])

        let chosen = FieldSettings(meerkatEnabled: ["role", "work_information"], customFieldNames: nil)
        #expect(rows(detailSections(for: person(details), settings: chosen))
            == [Pair("Role", "Lead"), Pair("Work Information", "Night shifts")])
    }

    @Test func unknownFieldKeysAreDropped() {
        let settings = FieldSettings(meerkatEnabled: ["phones", "shoe_size", ""], customFieldNames: nil)
        #expect(settings.enabled == [.phones])
    }

    @Test func customFieldsComeLastInTheAccountsOrder() {
        let details = ContactDetails(organization: "Acme",
                                     customFields: ["Allergies": "Nuts", "Shirt size": "M", "Pet": " ", "Old": "x"])
        let settings = FieldSettings(enabled: [.organization], customFieldNames: ["Shirt size", "Pet", "Allergies"])
        let sections = detailSections(for: person(details), settings: settings)
        #expect(sections.map(\.group) == [.work, .custom])
        #expect(rows(Array(sections.suffix(1))) == [Pair("Shirt size", "M"), Pair("Allergies", "Nuts")])
    }

    @Test func sectionsFollowMeerkatsGroupOrder() {
        let details = ContactDetails(phones: [LabeledValue(label: "", value: "555 0100")], prefix: "Dr.",
                                     organization: "Acme", gender: "female", howWeMet: "School",
                                     customFields: ["Pet": "Cat"])
        let settings = FieldSettings(enabled: FieldSettings.default.enabled, customFieldNames: ["Pet"])
        #expect(detailSections(for: person(details), settings: settings).map(\.group)
            == [.communication, .name, .work, .personal, .about, .custom])
    }

    @Test func fullNameShowsOnlyWhenItSaysMoreThanTheDisplayName() {
        let parts = ContactDetails(prefix: "Dr.", middleName: "Jane", suffix: "Jr.")
        #expect(rows(detailSections(for: person(parts), settings: .default))
            == [Pair("Full Name", "Dr. Ada Jane Lovelace Jr.")])

        let noPrefix = FieldSettings(enabled: [.middleName, .suffix], customFieldNames: [])
        #expect(rows(detailSections(for: person(parts), settings: noPrefix))
            == [Pair("Full Name", "Ada Jane Lovelace Jr.")])

        let hidden = FieldSettings(enabled: [], customFieldNames: [])
        #expect(detailSections(for: person(parts), settings: hidden).isEmpty)

        let nicknamed = person(ContactDetails(), nickname: "Addie")
        #expect(rows(detailSections(for: nicknamed, settings: .default))
            == [Pair("Full Name", "Ada Lovelace"), Pair("Nickname", "Addie")])
    }

    @Test func birthdayHasNoRow() {
        let ada = Person(id: ContactID(rawValue: 1), firstName: "Ada", lastName: "Lovelace", nickname: "",
                         birthday: PartialDate(meerkat: "1815-12-10"), isArchived: false, thumbnailJPEG: nil,
                         details: ContactDetails())
        #expect(detailSections(for: ada, settings: .default).isEmpty)
    }

    @Test func deceasedRowShowsTheDateOrYes() throws {
        let withDate = ContactDetails(isDeceased: true, deceasedDate: PartialDate(meerkat: "1852-11-27"))
        let row = try #require(detailSections(for: person(withDate), settings: .default).first?.rows.first)
        #expect(row.label == "Deceased")
        #expect(row.value.contains("1852") && !row.value.contains("age"))

        let noDate = ContactDetails(isDeceased: true)
        #expect(rows(detailSections(for: person(noDate), settings: .default)) == [Pair("Deceased", "Yes")])

        let alive = ContactDetails(isDeceased: false, deceasedDate: PartialDate(meerkat: "1852-11-27"))
        #expect(detailSections(for: person(alive), settings: .default).isEmpty)
    }

    @Test(arguments: [("male", "Male"), ("prefer_not_to_say", "Prefer not to say"), ("nonbinary", "nonbinary")])
    func genderShowsItsLabel(_ raw: String, _ shown: String) {
        #expect(rows(detailSections(for: person(ContactDetails(gender: raw)), settings: .default))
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
        let rows = detailSections(for: person(details), settings: .default).flatMap(\.rows)
        #expect(rows.map(\.label) == ["Work", "Email", "Cell", "Address", "Website", "Telegram"])
        #expect(rows.last?.action == nil)
    }

    @Test func phoneCallsWithOnlyDialableCharacters() {
        #expect(link(phone: "+1 (555) 010-0100") == "tel:+15550100100")
        #expect(link(phone: "*31#555") == "tel:*31%23555")
        #expect(link(phone: "ask her") == nil)
    }

    @Test func emailOpensMail() {
        #expect(link(email: " ada@example.org ") == "mailto:ada@example.org")
    }

    @Test func addressOpensMapsWithTheWholeAddress() throws {
        let address = PostalAddress(label: "home", street: "1 Main St", city: "Springfield", region: "IL",
                                    postal: "62701", country: "USA")
        let row = try #require(detailSections(for: person(ContactDetails(addresses: [address])), settings: .default)
            .first?.rows.first)
        #expect(row.value == "1 Main St\nSpringfield IL 62701\nUSA")
        #expect(row.action?.url?.absoluteString
            == "https://maps.apple.com/?q=1%20Main%20St%2C%20Springfield%2C%20IL%2C%2062701%2C%20USA")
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
        let row = try #require(detailSections(for: person(details), settings: .default).first?.rows.first)
        #expect(row.value == value)
        #expect(row.action == nil)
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

private func person(_ details: ContactDetails, nickname: String = "") -> Person {
    Person(id: ContactID(rawValue: 1), firstName: "Ada", lastName: "Lovelace", nickname: nickname, birthday: nil,
           isArchived: false, thumbnailJPEG: nil, details: details)
}

private func link(phone: String? = nil, email: String? = nil, website: String? = nil) -> String? {
    let details = ContactDetails(emails: email.map { [LabeledValue(label: "", value: $0)] } ?? [],
                                 phones: phone.map { [LabeledValue(label: "", value: $0)] } ?? [],
                                 urls: website.map { [LabeledValue(label: "", value: $0)] } ?? [])
    return detailSections(for: person(details), settings: .default).first?.rows.first?.action?.url?.absoluteString
}
