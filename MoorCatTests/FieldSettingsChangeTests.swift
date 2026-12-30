import Foundation
import Synchronization
import Testing
@testable import MoorCat

private typealias Stored = FieldSettingsServer.Stored

@Suite struct FieldSettingsClientTests {
    @Test func turningAFieldOffKeepsEveryOtherKeyInItsPlace() async throws {
        let server = FieldSettingsServer(Stored(enabled: ["note", "phones", "shoe_size", "emails"]))

        let value = try await server.client().changeFieldSettings(.field(.phones, on: false))

        #expect(server.writes == [#"enabled-contact-fields {"fields":["note","shoe_size","emails"]}"#])
        #expect(value == .enabled(["note", "shoe_size", "emails"]))
    }

    @Test func turningAFieldOnAddsItsKeyAtTheEnd() async throws {
        let server = FieldSettingsServer(Stored(enabled: ["note", "phones"]))

        let value = try await server.client().changeFieldSettings(.field(.jobTitle, on: true))

        #expect(server.writes == [#"enabled-contact-fields {"fields":["note","phones","job_title"]}"#])
        #expect(value == .enabled(["note", "phones", "job_title"]))
    }

    @Test func anAccountThatNeverChoseStartsFromMeerkatsDefault() async throws {
        let server = FieldSettingsServer()

        _ = try await server.client().changeFieldSettings(.field(.role, on: true))

        // DEFAULT_ENABLED_CONTACT_FIELDS in Meerkat 1.8.0's frontend, then the new key.
        #expect(server.stored.enabled == [
            "emails", "phones", "addresses", "urls", "impps", "prefix", "middle_name", "suffix", "nickname",
            "organization", "department", "job_title", "gender", "birthday", "anniversary", "is_deceased",
            "how_we_met", "food_preference", "contact_information", "role",
        ])
    }

    @Test func onMeerkat2AnAccountThatNeverChoseStartsFromItsOwnDefault() async throws {
        let server = FieldSettingsServer(Stored(release: .v2))

        _ = try await server.client().changeFieldSettings(.field(.role, on: true))

        // DEFAULT_ENABLED_CONTACT_FIELDS in Meerkat 2.0.1's frontend, then the new key.
        #expect(server.stored.enabled == [
            "emails", "phones", "addresses", "urls", "impps", "prefix", "middle_name", "suffix", "nickname",
            "organization", "department", "job_title", "gender", "birthday", "is_deceased",
            "how_we_met", "food_preference", "contact_information", "note", "role",
        ])
    }

    @Test func hideEmptyFieldsIsItsOwnRequest() async throws {
        let server = FieldSettingsServer()

        let value = try await server.client().changeFieldSettings(.hidesEmpty(true))

        #expect(server.writes == [#"contact-field-display {"hide_empty_contact_fields":true}"#])
        #expect(value == .hidesEmpty(true))
    }

    @Test(arguments: [
        (CustomFieldsChange.add("Allergies"), ["Pet", "Shirt size", "Allergies"]),
        (.rename("Pet", to: "Pets"), ["Pets", "Shirt size"]),
        (.rename("Pet", to: "PET"), ["PET", "Shirt size"]),
        (.remove("Pet"), ["Shirt size"]),
    ])
    func aCustomFieldChangeSendsTheWholeListInOrder(_ change: CustomFieldsChange, _ names: [String]) async throws {
        let server = FieldSettingsServer(Stored(names: ["Pet", "Shirt size"]))

        let value = try await server.client().changeFieldSettings(.customFields(change))

        #expect(server.writes.count == 1)
        #expect(server.stored.names == names)
        #expect(value == .customFieldNames(names))
    }

    @Test func theFirstCustomFieldOfAnAccount() async throws {
        let server = FieldSettingsServer()
        _ = try await server.client().changeFieldSettings(.customFields(.add("Pet")))
        #expect(server.writes == [#"custom-fields {"names":["Pet"]}"#])
    }

    @Test func hidingASectionKeepsTheKeysTheAppDoesNotKnow() async throws {
        let server = FieldSettingsServer(Stored(release: .v2, hiddenTabs: ["pets"]))
        let client = server.client()

        let hidden = try await client.changeFieldSettings(.tab(.employmentHistory, on: false))
        #expect(hidden == .hiddenTabs(["pets", "employment_history"]))
        let shown = try await client.changeFieldSettings(.tab(.employmentHistory, on: true))
        #expect(shown == .hiddenTabs(["pets"]))
        #expect(try await client.changeFieldSettings(.tab(.gifts, on: false)) == .hiddenTabs(["pets", "gifts"]))

        #expect(server.writes == [#"hidden-contact-tabs {"tabs":["pets","employment_history"]}"#,
                                  #"hidden-contact-tabs {"tabs":["pets"]}"#,
                                  #"hidden-contact-tabs {"tabs":["pets","gifts"]}"#])
    }

    @Test func markingAContactAsTheUserAndTakingTheMarkOff() async throws {
        let server = FieldSettingsServer(Stored(release: .v2))
        let client = server.client()

        #expect(try await client.changeFieldSettings(.selfContact(ContactID(rawValue: 1))) == .selfContact(ContactID(rawValue: 1)))
        #expect(server.stored.selfContact == 1)
        #expect(server.writes == [#"self-contact {"contact_id":1}"#])

        #expect(try await client.changeFieldSettings(.selfContact(nil)) == .selfContact(nil))
        #expect(server.stored.selfContact == nil)
        #expect(server.stub.requests.last?.httpMethod == "DELETE")
        #expect(server.stub.requests.last?.httpBody == nil)
    }

    @Test func aContactThatIsGoneCannotBeTheUser() async throws {
        let server = FieldSettingsServer(Stored(release: .v2))
        await #expect(throws: SendFailure.gone) {
            try await server.client().changeFieldSettings(.selfContact(ContactID(rawValue: 99)))
        }
    }

    @Test(arguments: [
        FieldSettingsChange.tab(.employmentHistory, on: false), .selfContact(ContactID(rawValue: 1)),
    ])
    func aMeerkat2ChangeTheServerAlreadyHoldsSendsNothing(_ change: FieldSettingsChange) async throws {
        let server = FieldSettingsServer(Stored(release: .v2, hiddenTabs: ["employment_history"], selfContact: 1))
        _ = try await server.client().changeFieldSettings(change)
        #expect(server.writes.isEmpty)
    }

    /// What the server holds already: the change landed before, or another client made it.
    @Test(arguments: [
        FieldSettingsChange.field(.phones, on: true), .field(.role, on: false), .hidesEmpty(true),
        .customFields(.add("pet")), .customFields(.remove("Allergies")),
        .customFields(.rename("Dog", to: "Pet")), .customFields(.rename("Pet", to: "shirt SIZE")),
    ])
    func aChangeTheServerAlreadyHoldsSendsNothing(_ change: FieldSettingsChange) async throws {
        let server = FieldSettingsServer(Stored(enabled: ["phones"], names: ["Pet", "Shirt size"], hidesEmpty: true))

        let value = try await server.client().changeFieldSettings(change)

        #expect(server.writes.isEmpty)
        #expect([.enabled(["phones"]), .hidesEmpty(true), .customFieldNames(["Pet", "Shirt size"])].contains(value))
    }

    @Test func aDefaultFieldThatIsOnLeavesTheAccountNeverChosen() async throws {
        let server = FieldSettingsServer()
        _ = try await server.client().changeFieldSettings(.field(.phones, on: true))
        #expect(server.writes.isEmpty)
        #expect(server.stored.enabled == nil)
    }

    /// Even a failure that would leave a PATCH's outcome open: nothing was sent yet.
    @Test func aFailedReadWroteNothing() async throws {
        let server = FieldSettingsServer { _, _ in throw URLError(.networkConnectionLost) }
        await #expect(throws: SendFailure.notSaved(.unreachable(.networkConnectionLost))) {
            try await server.client().changeFieldSettings(.hidesEmpty(true))
        }
        #expect(server.writes.isEmpty)
    }

    @Test func aRefusedNameSaysWhy() async throws {
        let server = FieldSettingsServer()
        await #expect(throws: SendFailure.rejected(message: "Request validation failed")) {
            try await server.client().changeFieldSettings(.customFields(.add(String(repeating: "n", count: 101))))
        }
    }

    @Test(arguments: [
        Fixture.json(["message": "ok"]),
        Fixture.json(["message": "ok", "hide_empty_contact_fields": false]),
        Data("<html>".utf8),
    ])
    func aReplyWithoutTheSentValueMayHaveLanded(body: Data) async throws {
        let server = FieldSettingsServer { request, meerkat in
            request.httpMethod == "PATCH" ? .init(status: 200, body: body) : try meerkat(request)
        }
        let unread = MeerkatError.unexpectedResponse(context: "users/contact-field-display.hide_empty_contact_fields")
        await #expect(throws: SendFailure.outcomeUnknown(unread)) {
            try await server.client().changeFieldSettings(.hidesEmpty(true))
        }
    }
}

@Suite struct FieldSettingsScreenTests {
    @Test func aFieldChangeShowsOnlyThatField() {
        let settings = FieldSettings(enabled: [.phones], customFieldNames: ["Pet"], hidesEmpty: true)
        #expect(FieldSettingsChange.field(.role, on: true).applied(to: settings)
            == FieldSettings(enabled: [.phones, .role], customFieldNames: ["Pet"], hidesEmpty: true))
        #expect(FieldSettingsChange.field(.phones, on: false).applied(to: settings)
            == FieldSettings(enabled: [], customFieldNames: ["Pet"], hidesEmpty: true))
    }

    @Test func aServerWithoutAnniversariesOffersNoAnniversarySwitch() {
        let settings = FieldSettings(enabled: [.birthday, .anniversary], customFieldNames: [], on: .v2)
        #expect(settings.fields(in: .personal) == [.gender, .birthday, .isDeceased])
        #expect(settings.enabled == [.birthday])
        #expect(settings.replacing(.enabled(["anniversary", "gender"])).enabled == [.gender])
        #expect(FieldSettings.default.fields(in: .personal) == [.gender, .birthday, .anniversary, .isDeceased])
        #expect(settings.fields(in: .about) == [.howWeMet, .foodPreference, .contactInformation, .note])
        #expect(FieldSettings.default.fields(in: .about) == [.howWeMet, .foodPreference, .contactInformation])
    }
}

@Suite struct CustomFieldNameTests {
    private static let names = ["Pet", "Shirt size"]

    @Test func aNameIsTrimmed() throws {
        #expect(try CustomFieldName.checked(" Allergies \n", among: Self.names) == "Allergies")
    }

    @Test(arguments: [
        ("  \n", CustomFieldName.Problem.empty), ("pet", .taken), (" SHIRT SIZE ", .taken),
        (String(repeating: "é", count: 101), .tooLong),
    ])
    func aNameTheWebAppRefuses(_ typed: String, _ problem: CustomFieldName.Problem) {
        #expect(throws: problem) { try CustomFieldName.checked(typed, among: Self.names) }
    }

    @Test func aNameOfOneHundredCharactersFits() throws {
        let name = String(repeating: "é", count: 100)
        #expect(try CustomFieldName.checked(name, among: Self.names) == name)
    }

    @Test func aRenameCanChangeOnlyTheLetterCase() throws {
        #expect(try CustomFieldName.checked("PET", among: Self.names, replacing: "Pet") == "PET")
        #expect(throws: CustomFieldName.Problem.taken) {
            try CustomFieldName.checked("shirt size", among: Self.names, replacing: "Pet")
        }
    }

    @Test func theCountHoldsArchivedContactsAndSkipsBlankValues() {
        func person(_ id: UInt, _ value: String?, archived: Bool = false) -> Person {
            Person(id: ContactID(rawValue: id), firstName: "P\(id)", lastName: "", nickname: "", birthday: nil,
                   isArchived: archived, thumbnail: .none, photo: nil,
                   details: ContactDetails(customFields: value.map { ["Pet": $0] } ?? [:]))
        }
        let directory = Directory(people: [person(1, "Cat"), person(2, "Dog", archived: true), person(3, " "), person(4, nil)],
                                  rows: [])
        #expect(directory.contactCount(withCustomField: "Pet") == 2)
        #expect(directory.contactCount(withCustomField: "pet") == 0)
    }

    @Test func theNoteSaysHowManyContactsKeepValues() throws {
        #expect(CustomFieldName.keptValuesNote("Pet", contacts: 0) == nil)
        #expect(try #require(CustomFieldName.keptValuesNote("Pet", contacts: 1)).hasPrefix("1 contact has a value"))
        let note = try #require(CustomFieldName.keptValuesNote("Pet", contacts: 3))
        #expect(note.hasPrefix("3 contacts have a value"))
        #expect(note.contains("“Pet”"))
    }
}
