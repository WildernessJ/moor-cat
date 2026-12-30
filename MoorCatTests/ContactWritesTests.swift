import Foundation
import Synchronization
import Testing
@testable import MoorCat

private typealias Failure = WriteFailure<ContactResource>

private let adaID = ContactID(rawValue: 3)
private let thumbnail = "data:image/jpeg;base64,\(Fixture.jpeg(1).base64EncodedString())"

/// Contact 3 with every list, a job, a custom field the account no longer lists (it lists only
/// "Pet"), a key this app doesn't know, a photo, and a note, a reminder and a job as preloads.
private func ada(_ extra: [String: Any] = [:]) -> [String: Any] {
    Fixture.contact(3, "Ada", last: "Lovelace", birthday: "1815-12-10", thumbnail: thumbnail, photo: "abc_photo.jpg",
                    details: [
                        "UpdatedAt": "2026-12-01T10:00:00Z", "nickname": "Countess",
                        "email": "ada@example.org", "phone": "+44 20 7946 0000", "address": "1 Main St, London",
                        "emails": [["type": "home", "value": "ada@example.org"]],
                        "phones": [["type": "cell", "value": "+44 20 7946 0000"]],
                        "addresses": [["type": "home", "street": "1 Main St", "city": "London", "region": "",
                                       "postal": "", "country": ""]],
                        "urls": [["type": "work", "value": "example.org"]],
                        "impps": [["type": "signal", "value": "@ada"]],
                        "organization": "Analytical Engines", "job_title": "Programmer",
                        "custom_fields": ["Pet": "Cat", "Retired Field": "kept"],
                        "circles": ["Friends"], "future": ["x": 1],
                        "notes": [Fixture.note(11, owner: 3, date: "2026-11-02T00:00:00Z", content: "Met at the salon")],
                        "reminders": [Fixture.reminder(12, owner: 3, message: "Call", remindAt: "2026-12-20T00:00:00Z")],
                        "employment_histories": [Fixture.job(13, owner: 3, organization: "Analytical Engines",
                                                             jobTitle: "Programmer", start: "1842")],
                    ].merging(extra) { $1 })
}

/// Ada as `GET /contacts/:id` sends her, minus the keys that never go into a body.
private func adaBody() -> JSONObject {
    jsonObject(ada()).filter { !ContactResource.expansionKeys.contains($0.key) }
}

private func methods(_ server: ContactServer, after start: Int = 0) -> [String] {
    server.requests.dropFirst(start).map { "\($0.httpMethod ?? "GET") \(StubServer.path($0))" }
}

private func opened(_ server: ContactServer) async throws -> (MeerkatClient, ServerCopy<ContactResource>, ContactDraft) {
    let client = server.client()
    let base = try await client.fetch(ContactResource.self, adaID)
    return (client, base, ContactResource.draft(of: base.value))
}

private func adaDraft() throws -> ContactDraft {
    ContactResource.draft(of: try #require(ContactResource.parse(jsonObject(ada()))))
}

@Suite struct ContactResourceTests {
    @Test func parsesAContactTheWayTheRefreshDoes() throws {
        let record = jsonObject(ada())
        let person = try #require(ContactResource.parse(record))
        let draft = ContactResource.draft(of: person)

        #expect(draft.firstName == "Ada")
        #expect(draft.nickname == "Countess")
        #expect(draft.birthday == PartialDate(meerkat: "1815-12-10"))
        #expect(draft.emails == [LabeledValue(label: "home", value: "ada@example.org")])
        #expect(draft.addresses == [PostalAddress(label: "home", street: "1 Main St", city: "London", region: "",
                                                  postal: "", country: "")])
        #expect(draft.impps == [LabeledValue(label: "signal", value: "@ada")])
        #expect(draft.customFields == ["Pet": "Cat", "Retired Field": "kept"])
        #expect(draft.circles == ["Friends"])
        #expect(person.details.notes.notes.map(\.content) == ["Met at the salon"])
        #expect(person.details.organization == "Analytical Engines")

        var broken = record
        broken["firstname"] = nil
        #expect(ContactResource.parse(broken) == nil)
    }

    @Test func aContactWithoutTheAnniversaryKeyOpensAndNeverSendsIt() throws {
        var record = jsonObject(ada())
        record["anniversary"] = nil
        let base = ContactResource.draft(of: try #require(ContactResource.parse(record)))
        var draft = base
        draft.nickname = "Enchantress"
        #expect(ContactResource.edits(draft, from: base) == ["nickname": .string("Enchantress")])
    }

    @Test func anEmptyCustomFieldIsNoCustomField() throws {
        let person = try #require(ContactResource.parse(jsonObject(ada(["custom_fields": ["Pet": "", "Retired Field": "kept"]]))))
        #expect(ContactResource.draft(of: person).customFields == ["Retired Field": "kept"])
    }

    @Test func editsHoldOnlyTheChangedKeysInWireForm() throws {
        let base = try adaDraft()
        #expect(ContactResource.edits(base, from: base).isEmpty)

        var draft = base
        draft.nickname = "Enchantress"
        #expect(ContactResource.edits(draft, from: base) == ["nickname": .string("Enchantress")])

        draft = base
        draft.birthday = PartialDate(CalendarDay(2000, 12, 10), yearKnown: false)
        draft.anniversary = PartialDate(CalendarDay(1835, 7, 8), yearKnown: true)
        draft.circles.append("Royal Society")
        draft.customFields["Pet"] = nil
        #expect(ContactResource.edits(draft, from: base) == [
            "birthday": .string("--12-10"), "anniversary": .string("1835-07-08"),
            "circles": .array([.string("Friends"), .string("Royal Society")]),
            "custom_fields": .object(["Retired Field": .string("kept")]),
        ])

        draft = base
        draft.birthday = nil
        draft.isDeceased = true
        draft.deceasedDate = PartialDate(CalendarDay(1852, 11, 27), yearKnown: true)
        #expect(ContactResource.edits(draft, from: base) == [
            "birthday": .string(""), "is_deceased": .bool(true), "deceased_date": .string("1852-11-27"),
        ])
    }

    @Test func aChangedListAlsoSendsItsLegacyKeyEmpty() throws {
        let base = try adaDraft()
        var draft = base
        draft.phones.append(LabeledValue(label: "work", value: "+1 555 0100"))
        #expect(ContactResource.edits(draft, from: base) == [
            "phones": .array([
                .object(["type": .string("cell"), "value": .string("+44 20 7946 0000")]),
                .object(["type": .string("work"), "value": .string("+1 555 0100")]),
            ]),
            "phone": .string(""),
        ])

        draft = base
        draft.addresses[0].city = "Paris"
        #expect(Set(ContactResource.edits(draft, from: base).keys) == ["addresses", "address"])

        draft = base
        draft.emails = []
        #expect(ContactResource.edits(draft, from: base) == ["emails": .array([]), "email": .string("")])

        draft = base
        draft.urls = []
        #expect(ContactResource.edits(draft, from: base) == ["urls": .array([])], "websites have no legacy copy")
    }

    @Test func blankRowsAreLeftOut() throws {
        let country = PostalAddress(label: "work", street: "", city: "", region: "", postal: "", country: "UK")
        var expected = try adaDraft()
        expected.addresses.append(country)
        var draft = try adaDraft()
        draft.emails.append(LabeledValue(label: "home", value: " \n"))
        draft.phones.insert(LabeledValue(label: "cell", value: ""), at: 0)
        draft.urls.append(LabeledValue(label: "home", value: ""))
        draft.impps.append(LabeledValue(label: "telegram", value: ""))
        draft.addresses.append(PostalAddress(label: "work", street: " ", city: "", region: "", postal: "", country: ""))
        draft.addresses.append(country)

        #expect(ContactResource.normalized(draft) == expected)
    }

    @Test func aNewContactStartsEmptyAndSendsEveryDraftKey() {
        let draft = ContactResource.newDraft(in: NoParent(), today: .now)
        #expect(draft == ContactDraft())
        #expect(ContactResource.problems(draft) == ["Give the contact a first name."])

        let record = ContactResource.newRecord(draft, in: NoParent())
        #expect(Set(record.keys) == [
            "firstname", "lastname", "nickname", "prefix", "middle_name", "suffix", "gender", "birthday", "anniversary",
            "is_deceased", "deceased_date", "emails", "phones", "addresses", "urls", "impps", "work_information",
            "how_we_met", "food_preference", "contact_information", "custom_fields", "circles", "pronouns", "note",
        ], "no job keys and no legacy copies: the server fills those")
        #expect(record["emails"] == .array([]))
        #expect(record["custom_fields"] == .object([:]))
    }

    @Test func onlyABlankFirstNameIsAProblem() {
        var draft = ContactDraft()
        draft.firstName = " \n"
        draft.lastName = "Lovelace"
        #expect(ContactResource.problems(draft) == ["Give the contact a first name."])
        draft.firstName = "Ada"
        draft.emails = [LabeledValue(label: "home", value: "not an address")]
        #expect(ContactResource.problems(draft).isEmpty, "the server judges the rest")
    }

    @Test(arguments: [
        ("Male", "male"), ("male", "male"), ("PREFER NOT TO SAY", "prefer_not_to_say"), ("", ""),
        ("Male ", "Male "), ("Male presenting", "Male presenting"), ("Mal", "Mal"),
    ])
    func aTypedGenderIsStoredAsMeerkatsValueOnlyWhenItIsTheWholeLabel(_ typed: String, _ stored: String) {
        #expect(genderValue(typed: typed) == stored)
    }

    @Test func aSavedGenderAndPronounsLoseTheirOuterSpaces() throws {
        var draft = try adaDraft()
        draft.gender = "Male "
        draft.pronouns = " they/them\n"
        #expect(ContactResource.normalized(draft).gender == "male")
        #expect(ContactResource.normalized(draft).pronouns == "they/them")
        draft.gender = " Male presenting "
        #expect(ContactResource.normalized(draft).gender == "Male presenting")
    }

    @Test func labelChoicesKeepTheRowsOwnLabel() {
        #expect(ContactResource.labelChoices(keeping: "cell") == ["home", "work", "cell", "fax", "other"])
        #expect(ContactResource.labelChoices(keeping: "Boat") == ["home", "work", "cell", "fax", "other", "Boat"])
        #expect(ContactResource.labelChoices(keeping: "") == ["home", "work", "cell", "fax", "other", ""])
    }

    @Test func aTypedCircleJoinsTheOneMeerkatWouldCallADuplicate() {
        let circles = ["Friends", "Book Club "]
        #expect(ContactResource.circle(named: "  friends ", among: circles) == "Friends")
        #expect(ContactResource.circle(named: "book club", among: circles) == "Book Club ")
        #expect(ContactResource.circle(named: " Family\n", among: circles) == "Family")
        #expect(ContactResource.circle(named: " ", among: circles) == nil)
    }

    @Test func thePatchKeepsWhatTheReplyLacksAndIsIdempotent() throws {
        var held = try #require(ContactResource.parse(jsonObject(ada(["archived": true]))))
        let lifeEvents = ContactLifeEvents([
            LifeEvent(id: 70, type: "Anniversary", date: PartialDate(meerkat: "1835-07-08"), note: ""),
        ])
        held.details.lifeEvents = lifeEvents
        let other = try #require(ContactResource.parse(jsonObject(Fixture.contact(4, "Grace", last: "Hopper"))))
        let row = RelationshipRow(id: 30, owner: adaID, label: "Child", linked: nil, name: "Byron", birthday: nil)
        let snapshot = Snapshot(directory: Directory(people: [held, other], rows: [row]), journal: Journal([]),
                                fieldSettings: .default, fetchedAt: .now)
        // As a PUT replies: no preloads, no thumbnail.
        var replyRecord = jsonObject(ada(["lastname": "King", "circles": ["Friends", "Royal Society"]]))
        for key in ["notes", "reminders", "employment_histories", "photo_thumbnail"] { replyRecord[key] = nil }
        replyRecord["relationships"] = .null
        let reply = try #require(ContactResource.parse(replyRecord))

        let once = try #require(ContactResource.patch(snapshot, .saved(reply)))
        let twice = try #require(ContactResource.patch(once, .saved(reply)))

        for patched in [once, twice] {
            let person = try #require(patched.directory.person(adaID))
            #expect(person.lastName == "King")
            #expect(person.circles == ["Friends", "Royal Society"])
            #expect(person.details.notes == held.details.notes)
            #expect(person.details.reminders == held.details.reminders)
            #expect(person.details.employment == held.details.employment)
            #expect(person.details.lifeEvents == lifeEvents, "no contact reply has them")
            #expect(person.thumbnail == held.thumbnail)
            #expect(person.thumbnail != .none)
            #expect(person.photo == held.photo)
            #expect(person.isArchived)
            #expect(patched.directory.page(for: adaID)?.outgoing.map(\.rowID) == [30])
            #expect(patched.directory.people.count == 2)
        }
        #expect(once.directory.person(adaID) == twice.directory.person(adaID))
    }

    @Test func theDeletePatchTakesTheContactOffTheRemindersAndBirthdays() throws {
        let held = try #require(ContactResource.parse(jsonObject(ada())))
        let grace = try #require(ContactResource.parse(jsonObject(Fixture.contact(4, "Grace", last: "Hopper",
                                                                                  birthday: "1906-12-09"))))
        let snapshot = Snapshot(directory: Directory(people: [held, grace], rows: []), journal: Journal([]),
                                fieldSettings: .default, fetchedAt: .now)
        let today = CalendarDay(2026, 12, 1)
        #expect(snapshot.reminderAgenda(today: today).flatMap(\.reminders).map(\.person.id) == [adaID])
        #expect(snapshot.upcomingBirthdays(from: today).map(\.id) == [.contact(grace.id), .contact(adaID)])

        let patched = try #require(ContactResource.patch(snapshot, .deleted(held)))

        #expect(patched.directory.person(adaID) == nil)
        #expect(patched.reminderAgenda(today: today).isEmpty)
        #expect(patched.dueReminderCount(today: CalendarDay(2026, 12, 31)) == 0)
        #expect(patched.upcomingBirthdays(from: today).map(\.id) == [.contact(grace.id)])
    }

    @Test func onMeerkat2TheDeleteConfirmationSaysThatTheContactGoesToTheTrash() {
        let confirmation = ContactResource.deleteConfirmation(name: "Ada Lovelace", on: .v2)
        #expect(confirmation.title == "Delete Ada Lovelace?")
        #expect(confirmation.message == "Meerkat moves the contact to its trash, with its notes, reminders, jobs, "
            + "relationships, life events and gifts. Activities stay, without the contact, and so do gifts shared "
            + "with others. The relationships of other "
            + "contacts are unlinked, and a restore does not link them again. You can restore the contact from "
            + "Trash in Settings until Meerkat deletes it for good.")
    }

    @Test func onMeerkat1TheDeleteConfirmationSaysThatItIsFinal() {
        let confirmation = ContactResource.deleteConfirmation(name: "Ada Lovelace", on: .v1)
        #expect(confirmation.title == "Delete Ada Lovelace?")
        #expect(confirmation.message == "Meerkat also deletes the notes, reminders, jobs and relationships of Ada Lovelace. "
            + "Activities stay, without Ada Lovelace. Other contacts keep their relationships to Ada Lovelace, "
            + "unlinked. This can't be undone.")
    }

    @Test func thePatchAddsANewContact() throws {
        let snapshot = Snapshot(directory: Directory(people: [], rows: []), journal: Journal([]), fieldSettings: .default,
                                fetchedAt: .now)
        let grace = try #require(ContactResource.parse(jsonObject(Fixture.contact(4, "Grace", last: "Hopper",
                                                                                  details: ["circles": ["Navy"]]))))

        let patched = try #require(ContactResource.patch(snapshot, .saved(grace)))

        #expect(patched.directory.people.map(\.firstName) == ["Grace"])
        #expect(patched.directory.circles == ["Navy"])
    }
}

@Suite struct ContactUpdateTests {
    @Test func anEditSendsTheServersOwnKeysWithOnlyTheEditedOneReplaced() async throws {
        let server = ContactServer(contacts: [ada()], customFieldNames: ["Pet"])
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.nickname = "Enchantress"

        let saved = try await client.update(base, to: draft)

        #expect(methods(server) == ["GET /api/v1/contacts/3", "GET /api/v1/contacts/3", "PUT /api/v1/contacts/3"],
                "the bare PUT reply is read with no extra GET")
        var expected = adaBody()
        expected["nickname"] = .string("Enchantress")
        let body = ContactServer.body(try #require(server.requests.last))
        #expect(body == expected,
                "unknown keys, custom fields the account no longer lists and the job stay; no preload or photo goes")
        #expect(saved.value.nickname == "Enchantress")
        #expect(server.contact(3)?["organization"] == .string("Analytical Engines"))
        #expect(server.contact(3)?["custom_fields"] == .object(["Pet": .string("Cat"), "Retired Field": .string("kept")]))
    }

    @Test func aChangedListSendsItsLegacyKeyEmptyAndTheServerRefillsIt() async throws {
        let server = ContactServer(contacts: [ada()])
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.emails = []
        draft.phones = [LabeledValue(label: "work", value: "+1 555 0100")] + draft.phones

        _ = try await client.update(base, to: draft)

        let body = ContactServer.body(try #require(server.requests.last))
        #expect(body["emails"] == .array([]))
        #expect(body["email"] == .string(""))
        #expect(body["phone"] == .string(""))
        #expect(body["address"] == .string("1 Main St, London"), "an untouched list keeps its legacy key as sent")
        #expect(server.contact(3)?["email"] == .string(""), "no stale address once the list is empty")
        #expect(server.contact(3)?["phone"] == .string("+1 555 0100"))
    }

    @Test func aCustomFieldEditKeepsNamesTheAccountNoLongerLists() async throws {
        let server = ContactServer(contacts: [ada()], customFieldNames: ["Pet"])
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.customFields["Pet"] = "Dog"

        _ = try await client.update(base, to: draft)

        #expect(server.contact(3)?["custom_fields"] == .object(["Pet": .string("Dog"), "Retired Field": .string("kept")]))
    }

    @Test func blankRowsAreNotSentAndAloneChangeNothing() async throws {
        let server = ContactServer(contacts: [ada()])
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.emails.append(LabeledValue(label: "home", value: " "))

        let unchanged = try await client.update(base, to: draft)
        #expect(unchanged == base)
        #expect(server.writes.isEmpty)

        draft.nickname = "Enchantress"
        let saved = try await client.update(base, to: draft)

        let body = ContactServer.body(try #require(server.requests.last))
        #expect(body["emails"] == adaBody()["emails"])
        #expect(body["email"] == .string("ada@example.org"))
        #expect(saved.value.details.emails == fresh.emails)
    }

    @Test func aChangeOnTheServerIsAConflict() async throws {
        let server = ContactServer(contacts: [ada()])
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        server.edit(3) { $0["lastname"] = .string("King") }
        draft.nickname = "Enchantress"

        let latest = try await client.fetch(ContactResource.self, adaID)
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.update(base, to: draft) }
        #expect(server.writes.isEmpty)
    }

    @Test func aNewNoteIsNotAConflict() async throws {
        let server = ContactServer(contacts: [ada()])
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        server.edit(3, touch: false) { contact in
            contact["notes"] = .array([.object(jsonObject(Fixture.note(14, owner: 3, date: "2026-12-12T00:00:00Z",
                                                                       content: "Second note")))])
        }
        draft.nickname = "Enchantress"

        _ = try await client.update(base, to: draft)

        #expect(server.contact(3)?["nickname"] == .string("Enchantress"))
    }

    @Test func aTimedOutListEditThatLandedSucceedsOnRetryWithoutWritingAgain() async throws {
        let server = ContactServer(contacts: [ada()]) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "PUT" { throw URLError(.timedOut) }
            return reply
        }
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.emails = [LabeledValue(label: "work", value: "ada@engines.example")]

        await #expect(throws: Failure.outcomeUnknown(.unreachable(.timedOut))) { try await client.update(base, to: draft) }
        let saved = try await client.update(base, to: draft)

        #expect(saved.value.details.emails == draft.emails, "the refilled legacy email doesn't count as someone else's change")
        #expect(server.writes == ["PUT /api/v1/contacts/3"])
    }

    @Test func aBlankFirstNameIsRefusedByTheServer() async throws {
        let server = ContactServer(contacts: [ada()])
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        draft.firstName = ""

        await #expect(throws: Failure.rejected(message: "Firstname is required.")) {
            try await client.update(base, to: draft)
        }
        #expect(server.contact(3)?["firstname"] == .string("Ada"))
    }

    @Test func aDeletedContactIsGone() async throws {
        let server = ContactServer(contacts: [ada()])
        let (client, base, fresh) = try await opened(server)
        var draft = fresh
        server.remove(3)
        draft.nickname = "Enchantress"

        await #expect(throws: Failure.gone) { try await client.update(base, to: draft) }
    }
}

@Suite struct ContactCreateTests {
    private let draft: ContactDraft = {
        var draft = ContactDraft()
        draft.firstName = "Grace"
        draft.lastName = "Hopper"
        draft.birthday = PartialDate(meerkat: "1906-12-09")
        draft.emails = [LabeledValue(label: "work", value: "grace@example.org"), LabeledValue(label: "home", value: "")]
        draft.customFields = ["Pet": "Moth"]
        draft.circles = ["Navy"]
        return draft
    }()

    @Test func postsTheDraftWithoutBlankRowsAndReadsTheWrappedReply() async throws {
        let server = ContactServer(contacts: [ada()])

        let created = try await server.client().create(ContactResource.self, draft, in: NoParent(), knownKeys: [adaID])

        #expect(methods(server) == ["POST /api/v1/contacts"])
        let sent = ContactResource.normalized(draft)
        #expect(ContactServer.body(server.requests[0]) == ContactResource.newRecord(sent, in: NoParent()))
        #expect(sent.emails == [LabeledValue(label: "work", value: "grace@example.org")])
        #expect(created.key == ContactID(rawValue: 4))
        #expect(ContactResource.draft(of: created.value) == sent)
        #expect(server.contact(4)?["email"] == .string("grace@example.org"))
    }

    @Test func aTimedOutPostThatLandedIsFoundAmongTheNewestWithoutPostingAgain() async throws {
        let server = ContactServer(contacts: [ada()]) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }

        let found = try await server.client().create(ContactResource.self, draft, in: NoParent(), knownKeys: [adaID])

        #expect(found.key == ContactID(rawValue: 4))
        #expect(methods(server) == ["POST /api/v1/contacts", "GET /api/v1/contacts"])
        let url = try #require(server.requests[1].url)
        let check = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(check.queryItems == [URLQueryItem(name: "sort", value: "id"), URLQueryItem(name: "order", value: "desc")])
    }

    @Test func aPostThatDidNotLandIsNotSavedEvenBesideAnIdenticalKnownContact() async throws {
        let twin = Fixture.contact(5, "Grace", last: "Hopper", birthday: "1906-12-09", details: [
            "emails": [["type": "work", "value": "grace@example.org"]], "email": "grace@example.org",
            "custom_fields": ["Pet": "Moth"], "circles": ["Navy"],
        ])
        let server = ContactServer(contacts: [ada(), twin]) { request, meerkat in
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return try meerkat(request)
        }

        await #expect(throws: Failure.notSaved(.unreachable(.timedOut))) {
            try await server.client().create(ContactResource.self, draft, in: NoParent(),
                                             knownKeys: [adaID, ContactID(rawValue: 5)])
        }
        #expect(methods(server) == ["POST /api/v1/contacts", "GET /api/v1/contacts"])
    }
}

@Suite @MainActor struct ContactEditorTests {
    private func signedIn(_ server: ContactServer) async -> AppModel {
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        return model
    }

    @Test func anEditShowsOnThePageAndKeepsItsNotesRemindersJobsAndPhoto() async throws {
        let server = ContactServer(contacts: [ada()], customFieldNames: ["Pet"])
        let model = await signedIn(server)
        let before = try #require(model.directory.person(adaID))
        #expect(before.thumbnail != .none)
        #expect(!before.details.notes.notes.isEmpty)
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await editor.open()

        editor.draft.lastName = "King"
        editor.draft.circles.append("Royal Society")
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(editor.savedKey == adaID)
        let after = try #require(model.directory.person(adaID))
        #expect(after.lastName == "King")
        #expect(model.directory.circles == ["Friends", "Royal Society"])
        #expect(after.details.notes == before.details.notes)
        #expect(after.details.reminders == before.details.reminders)
        #expect(after.details.employment == before.details.employment)
        #expect(after.thumbnail == before.thumbnail)
        #expect(after.photo == before.photo)
    }

    @Test func onMeerkat2TheNotePronounsAndFreeTextGenderReachTheServerAndThePage() async throws {
        let server = ContactServer(contacts: [ada(["note": "Old", "pronouns": "she/her"])], release: .v2)
        let model = await signedIn(server)
        #expect(model.directory.person(adaID)?.details.note == "Old")
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await editor.open()
        #expect(editor.draft.pronouns == "she/her")

        editor.draft.note = "Signs as A.A.L."
        editor.draft.pronouns = "they/them "
        editor.draft.gender = "Enchantress"
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(server.contact(3)?["note"] == .string("Signs as A.A.L."))
        #expect(server.contact(3)?["pronouns"] == .string("they/them"))
        #expect(server.contact(3)?["gender"] == .string("Enchantress"))
        #expect(server.contact(3)?["future"] == .object(["x": .integer(1)]))
        let details = try #require(model.directory.person(adaID)?.details)
        #expect(details.note == "Signs as A.A.L.")
        #expect(details.pronouns == "they/them")
        #expect(details.gender == "Enchantress")
    }

    @Test func theOpenedCopyDecidesWhetherToOfferAnAnniversary() async throws {
        let server = ContactServer(contacts: [ada()])
        let model = await signedIn(server)
        let before = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await before.open()
        #expect(before.offersAnniversary)

        server.edit(3) { $0["anniversary"] = nil }
        let after = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await after.open()
        #expect(model.snapshot?.fieldSettings.enabled.contains(.anniversary) == true)
        #expect(!after.offersAnniversary)
    }

    @Test func anAnniversaryTypedBeforeTheServerDroppedTheFieldIsAConflict() async throws {
        let server = ContactServer(contacts: [ada()])
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await editor.open()
        editor.draft.anniversary = PartialDate(CalendarDay(1835, 7, 8), yearKnown: true)
        server.edit(3, touch: false) { $0["anniversary"] = nil }
        await model.refresh()

        await editor.save()
        #expect(editor.alert == .changed)
        #expect(server.writes.isEmpty)

        editor.reload()
        #expect(!editor.offersAnniversary)
        #expect(editor.draft.anniversary == nil)
    }

    @Test func aNewContactNeedsAFirstNameThenLandsInTheDirectory() async throws {
        let server = ContactServer(contacts: [ada()])
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ContactResource>.new(in: NoParent())))
        #expect(editor.phase == .editing)
        #expect(!editor.hasChanges)

        editor.draft.lastName = "Hopper"
        #expect(!editor.canSave, "no first name")
        editor.draft.firstName = "Grace"
        #expect(editor.canSave)
        await editor.save()

        let id = ContactID(rawValue: 4)
        #expect(editor.phase == .finished)
        #expect(editor.savedKey == id)
        #expect(model.directory.person(id)?.displayName == "Grace Hopper")
        #expect(model.directory.page(for: id) != nil)
    }

    @Test func deleteChecksTheServerCopyThenDeletesAndTakesTheContactOffThePage() async throws {
        let server = ContactServer(contacts: [ada()])
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await editor.open()
        #expect(editor.canDelete)
        #expect(editor.record?.displayName == "Ada \"Countess\" Lovelace")
        let start = server.requests.count

        await editor.delete()

        #expect(editor.phase == .finished)
        #expect(editor.alert == nil)
        #expect(methods(server, after: start) == ["GET /api/v1/contacts/3", "DELETE /api/v1/contacts/3"])
        #expect(server.contact(3) == nil)
        #expect(model.directory.page(for: adaID) == nil)
        #expect(model.snapshot?.reminderAgenda(today: CalendarDay(2026, 12, 1)).isEmpty == true)
    }

    @Test(arguments: [(3, nil), (4, 4)] as [(Int, UInt?)])
    func onlyDeletingTheUsersOwnContactTakesTheMarkOff(_ marked: Int, _ left: UInt?) async throws {
        let server = ContactServer(contacts: [ada(), Fixture.contact(4, "Grace")], release: .v2, selfContact: marked)
        let model = await signedIn(server)
        #expect(model.fieldSettings.selfContact == ContactID(rawValue: UInt(marked)))
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await editor.open()

        await editor.delete()

        #expect(editor.phase == .finished)
        #expect(model.fieldSettings.selfContact?.rawValue == left)
    }

    @Test func aContactChangedSinceItOpenedIsNotDeleted() async throws {
        let server = ContactServer(contacts: [ada()])
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await editor.open()
        server.edit(3) { $0["lastname"] = .string("King") }

        await editor.delete()

        #expect(editor.alert == .changed)
        #expect(editor.phase == .editing)
        #expect(server.writes.isEmpty)
        #expect(model.directory.person(adaID) != nil)
    }

    @Test func aContactAlreadyGoneLandsAsDeleted() async throws {
        let server = ContactServer(contacts: [ada()])
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<ContactResource>.existing(adaID)))
        await editor.open()
        server.remove(3)

        await editor.delete()

        #expect(editor.phase == .finished)
        #expect(editor.alert == nil)
        #expect(server.writes.isEmpty)
        #expect(model.directory.person(adaID) == nil)
    }
}
