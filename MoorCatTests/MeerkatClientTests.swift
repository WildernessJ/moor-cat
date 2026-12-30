import Foundation
import Testing
@testable import MoorCat

/// Issue #1: Meerkat reads an `auth_token` cookie before the Bearer header, so a stored cookie
/// would override a valid API token.
@Suite struct CookiePolicyTests {
    @Test func clientSessionStoresNoCookies() {
        let client = StubServer { _ in .init(status: 200, body: Fixture.me) }.client()
        #expect(client.sessionConfiguration.httpCookieStorage == nil)
    }

    @Test func clientSessionSendsNoCookies() {
        let client = StubServer { _ in .init(status: 200, body: Fixture.me) }.client()
        #expect(client.sessionConfiguration.httpShouldSetCookies == false)
    }
}

@Suite struct ClientTests {
    @Test func verifySendsBearerTokenToUsersMe() async throws {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        try await server.client().verify()
        let request = try #require(server.requests.first)
        #expect(request.url?.path() == "/api/v1/users/me")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.token)")
    }

    @Test func serverPathPrefixIsKept() async throws {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        let credentials = Credentials(server: ServerURL(userInput: "https://\(server.host)/crm/api/v1/")!,
                                      token: server.credentials.token)
        try await MeerkatClient(credentials: credentials, stubProtocols: [StubProtocol.self]).verify()
        #expect(server.requests.first?.url?.path() == "/crm/api/v1/users/me")
    }

    @Test func pagesThroughEveryContactInIdOrder() async throws {
        let all = (1...250).map { Fixture.contact($0, "P\($0)") }
        let pages = (1...3).map { page in
            Fixture.page(Array(all.dropFirst((page - 1) * 100).prefix(100)), total: all.count, page: page)
        }
        let server = StubServer(contacts: { request in
            let page = Int(query(request)["page"] ?? "") ?? 0
            return .init(status: 200, body: pages.indices.contains(page - 1) ? pages[page - 1] : Data())
        })
        let directory = try await server.client().snapshot().directory

        #expect(directory.contactIDs.count == 250)
        #expect(contactRequests(server).map { query($0)["page"] } == ["1", "2", "3"])
        let first = query(try #require(contactRequests(server).first))
        #expect(first["limit"] == "100")
        #expect(first["sort"] == "id")
        #expect(first["order"] == "asc")
        #expect(first["include_archived"] == "true")
        #expect(first["includes"] == "relationships,employment_history,notes,reminders")
        #expect(server.requests.allSatisfy {
            $0.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.token)"
        })
    }

    @Test func emptyPageEndsPagingWhenTotalShrinks() async throws {
        let server = StubServer(contacts: { request in
            let page = Int(query(request)["page"] ?? "") ?? 0
            let contacts = page == 1 ? (1...100).map { Fixture.contact($0, "P\($0)") } : []
            return .init(status: 200, body: Fixture.page(contacts, total: 250, page: page))
        })
        let directory = try await server.client().snapshot().directory
        #expect(contactRequests(server).count == 2)
        #expect(directory.contactIDs.count == 100)
    }

    @Test func journalPagesEveryNoteWithNoContact() async throws {
        let all = (1...250).map { id in
            Fixture.note(id, owner: nil, date: String(format: "2026-%02d-01T09:00:00Z", 1 + id % 12), content: "n\(id)")
        }
        let pages = (1...3).map { page in
            Fixture.journal(Array(all.dropFirst((page - 1) * 100).prefix(100)), total: all.count, page: page)
        }
        let server = StubServer { request in
            let page = Int(query(request)["page"] ?? "") ?? 0
            return .init(status: 200, body: pages.indices.contains(page - 1) ? pages[page - 1] : Data())
        }
        let journal = try await server.client().journal()

        #expect(journal.notes.count == 250)
        #expect(journal.notes.first?.date == (try Date.ISO8601FormatStyle().parse("2026-12-01T09:00:00Z")))
        #expect(journal.notes.first?.id == 239)
        #expect(server.requests.map { $0.url?.path() } == Array(repeating: "/api/v1/notes", count: 3))
        #expect(server.requests.map { query($0)["page"] } == ["1", "2", "3"])
        #expect(server.requests.allSatisfy { query($0)["limit"] == "100" })
    }

    @Test func nullNotesIsAnEmptyJournal() async throws {
        let server = StubServer { _ in .init(status: 200, body: Fixture.journal(nil, total: 0)) }
        let journal = try await server.client().journal()
        #expect(journal == .empty)
        #expect(server.requests.count == 1)
    }

    @Test func decodesContactsAndRelationshipRows() async throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let contacts = [
            Fixture.contact(1, "Alice", birthday: "1980-05-06",
                            thumbnail: "data:image/jpeg;base64,\(jpeg.base64EncodedString())",
                            relationships: [
                                Fixture.relationship(10, owner: 1, type: "Child", name: "Kid",
                                                     birthday: "--07-08"),
                                Fixture.relationship(11, owner: 1, type: "Spouse", name: "B", linked: 2),
                            ]),
            Fixture.contact(2, "Bob", birthday: "1979-02-30", relationships: nil),
        ]
        let body = Fixture.page(contacts, total: 2)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let directory = try await server.client().snapshot().directory

        let alice = try #require(directory.page(for: ContactID(rawValue: 1)))
        #expect(alice.person.birthday == PartialDate(meerkat: "1980-05-06"))
        #expect(alice.person.thumbnail == .inline(jpeg))
        #expect(alice.outgoing.map(\.caption) == ["Child", "Spouse"])
        #expect(alice.outgoing[0].other == .unlinked(name: "Kid", birthday: PartialDate(meerkat: "--07-08")))
        #expect(alice.outgoing[1].other.displayName == "Bob Smith")

        let bob = try #require(directory.page(for: ContactID(rawValue: 2)))
        #expect(bob.person.birthday == nil)
        #expect(bob.person.thumbnail == .none)
        #expect(bob.outgoing.isEmpty)
    }

    @Test func decodesCirclesAndRelationshipGender() async throws {
        let contacts = [
            Fixture.contact(1, "Alice", relationships: [
                Fixture.relationship(10, owner: 1, type: "Child", name: "Kid", gender: "female"),
            ], details: ["circles": ["Family", "Book Club"]]),
            Fixture.contact(2, "Bob"),
        ]
        let body = Fixture.page(contacts, total: 2)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let directory = try await server.client().snapshot().directory

        let alice = try #require(directory.page(for: ContactID(rawValue: 1)))
        #expect(alice.person.circles == ["Family", "Book Club"])
        #expect(alice.outgoing.first?.other == .unlinked(name: "Kid", birthday: nil, gender: "female"))
        #expect(directory.rows.map(\.gender) == ["female"])
        #expect(directory.page(for: ContactID(rawValue: 2))?.person.circles == [])
        let asked = (query(try #require(contactRequests(server).first))["fields"] ?? "").split(separator: ",")
        #expect(asked.contains("circles"))
    }

    @Test func directoryParsesPhotoFilename() async throws {
        let contacts = [
            Fixture.contact(1, "Alice", photo: "4f1c9a2e-0d1b-4c55-9e2a-7d3b1c0e5f6a_photo.jpg"),
            Fixture.contact(2, "Bob", photo: ""),
        ]
        let body = Fixture.page(contacts, total: 2)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let directory = try await server.client().snapshot().directory

        #expect(directory.page(for: ContactID(rawValue: 1))?.person.photo?.serverName
            == "4f1c9a2e-0d1b-4c55-9e2a-7d3b1c0e5f6a_photo.jpg")
        let bob = try #require(directory.page(for: ContactID(rawValue: 2)))
        #expect(bob.person.photo == nil)
    }

    @Test func directoryRequestsPhotoField() async throws {
        let server = StubServer(contacts: { _ in .init(status: 200, body: Fixture.page([], total: 0)) })
        _ = try await server.client().snapshot().directory
        let asked = (query(try #require(contactRequests(server).first))["fields"] ?? "").split(separator: ",")
        #expect(asked.contains("photo"))
    }

    @Test func decodesEveryContactField() async throws {
        let contact = Fixture.contact(7, "Ada", last: "Lovelace", details: [
            "emails": [["type": "home", "value": "ada@example.org"]],
            "phones": [["type": "cell", "value": "+44 20 7946 0000"]],
            "addresses": [["type": "work", "street": "1 Main St", "city": "London", "region": "",
                           "postal": "N1 9GU", "country": "UK"]],
            "urls": [["type": "", "value": "https://example.org/ada"]],
            "impps": [["type": "matrix", "value": "@ada:example.org"]],
            "prefix": "Countess", "middle_name": "King", "suffix": "FRS", "organization": "Analytical Society",
            "department": "Notes", "job_title": "Mathematician", "role": "Author", "work_information": "Note G",
            "gender": "female", "pronouns": "she/her", "anniversary": "--07-08", "is_deceased": true, "deceased_date": "1852-11-27",
            "how_we_met": "Babbage's salon", "food_preference": "Tea", "contact_information": "By post",
            "note": "Signs as A.A.L.", "custom_fields": ["Shirt size": "S"],
            "employment_histories": [
                Fixture.job(40, owner: 7, organization: "Babbage & Co", end: "after the Engine"),
                Fixture.job(41, owner: 7, organization: "Analytical Society", department: "Notes",
                            jobTitle: "Mathematician", role: "Author", start: "1842-10", notes: "Note G"),
                Fixture.job(42, owner: 7, jobTitle: "Tutor", start: "1833-06-05", end: "1835"),
            ],
            "notes": [
                Fixture.note(52, owner: 7, date: "2024-11-09T14:00:00Z", content: "Tea"),
                Fixture.note(51, owner: 7, date: "2026-12-01T20:40:57.746Z",
                             content: "Met at the salon.\n\nAsk about Note G."),
            ],
            "reminders": [
                Fixture.reminder(61, owner: 7, message: "Send a card", remindAt: "2026-12-05T00:00:00Z",
                                 recurrence: "yearly", byMail: true, reoccurFromCompletion: true),
                Fixture.reminder(62, owner: 7, message: "Tea", remindAt: "2025-12-01T00:00:00Z", byMail: NSNull()),
                Fixture.reminder(60, owner: 7, message: "Ask about the Engine", remindAt: "2026-12-05T00:00:00Z",
                                 recurrence: "fortnightly", reoccurFromCompletion: false),
            ],
        ])
        let body = Fixture.page([contact], total: 1)
        let export = Fixture.export([
            Fixture.lifeEvent(72, owner: 7, type: "First met", date: "someday"),
            Fixture.lifeEvent(70, owner: 7, type: "Wedding", date: "1835-07-08", note: "To William,\nat home"),
            Fixture.lifeEvent(71, owner: 7, date: "--07-08"),
        ])
        let server = StubServer(me: Fixture.user(.v2), export: { _ in .csv(export) },
                                contacts: { _ in .init(status: 200, body: body) })
        let directory = try await server.client().snapshot().directory

        #expect(directory.page(for: ContactID(rawValue: 7))?.person.details == Sample.fullDetails)
        let asked = Set((query(try #require(contactRequests(server).first))["fields"] ?? "").split(separator: ","))
        #expect(asked.isSuperset(of: [
            "emails", "phones", "addresses", "urls", "impps", "prefix", "middle_name", "suffix", "organization",
            "department", "job_title", "role", "work_information", "gender", "pronouns", "anniversary", "is_deceased",
            "deceased_date", "how_we_met", "food_preference", "contact_information", "note", "custom_fields",
        ]))
    }

    @Test func decodesJobsInMeerkatsOrder() async throws {
        let contact = Fixture.contact(10, "Ada", details: [
            "employment_histories": [
                Fixture.job(31, owner: 10, organization: "Globex", jobTitle: "Analyst", start: "2012-03",
                            end: "2015", notes: "Left for grad school"),
                Fixture.job(32, owner: 10, organization: "Acme", department: "Research", jobTitle: "Engineer",
                            role: "Lead", start: "2021"),
                Fixture.job(33, owner: 10, organization: "Initech", start: "2016-01-04", end: "2019"),
            ],
        ])
        let body = Fixture.page([contact], total: 1)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let directory = try await server.client().snapshot().directory

        let jobs = try #require(directory.page(for: ContactID(rawValue: 10))).person.details.employment.jobs
        #expect(jobs.map(\.id) == [32, 33, 31])
        #expect(jobs[0] == Job(id: 32, organization: "Acme", department: "Research", jobTitle: "Engineer",
                               role: "Lead", start: .year(2021), end: .current, notes: ""))
        #expect(jobs[1].start == .day(year: 2016, month: 1, day: 4))
        #expect(jobs[2] == Job(id: 31, organization: "Globex", department: "", jobTitle: "Analyst", role: "",
                               start: .month(year: 2012, month: 3), end: .ended(.year(2015)),
                               notes: "Left for grad school"))
    }

    @Test func decodesNotesNewestFirstWithEveryTimeForm() async throws {
        let long = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 178) + "End of the note."
        let contacts = [
            Fixture.contact(10, "Ada", details: ["notes": [
                Fixture.note(1, owner: 10, date: "2024-11-09T14:00:00Z", content: "Whole seconds"),
                Fixture.note(2, owner: 10, date: "2026-12-01T20:40:57.746Z", content: "Milliseconds"),
                Fixture.note(3, owner: 10, date: "2026-12-04T16:08:01.442161126Z", content: long),
                Fixture.note(4, owner: 10, date: "2026-12-01T20:40:57-05:00", content: "Offset"),
            ]]),
            Fixture.contact(11, "Bob"),
        ]
        let body = Fixture.page(contacts, total: 2)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let directory = try await server.client().snapshot().directory

        let notes = try #require(directory.page(for: ContactID(rawValue: 10))).person.details.notes.notes
        #expect(notes.map(\.id) == [3, 4, 2, 1])
        #expect(notes.map { ($0.date.timeIntervalSince1970 * 1000).rounded() }
            == [1_796_400_481_442, 1_796_175_657_000, 1_796_157_657_746, 1_731_160_800_000])
        #expect(notes[0].content == long)
        #expect(long.count == 5_000)
        #expect(directory.page(for: ContactID(rawValue: 11))?.person.details.notes == .empty)
    }

    @Test(arguments: ["2026-12-01", "2026-12-01 20:40:57Z", "2026-12-01T20:40:57", ""])
    func unreadableNoteDateFailsTheRefresh(_ date: String) async {
        let contact = Fixture.contact(1, "Alice", details: ["notes": [
            Fixture.note(5, owner: 1, date: date, content: "Hi"),
        ]])
        let body = Fixture.page([contact], total: 1)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        await #expect(throws: MeerkatError.unexpectedResponse(context: "contacts.0.notes.0.date")) {
            try await server.client().snapshot().directory
        }
    }

    @Test func decodesRemindersSoonestFirstWithEveryRecurrence() async throws {
        let values = ["once", "weekly", "monthly", "quarterly", "six-months", "yearly", "fortnightly"]
        let reminders = values.enumerated().map { index, recurrence in
            Fixture.reminder(70 - index, owner: 10, message: "Call \(recurrence)",
                             remindAt: "2026-12-\(String(format: "%02d", 10 - index))T00:00:00Z", recurrence: recurrence)
        }
        let contacts = [
            Fixture.contact(10, "Ada", details: ["reminders": reminders + [
                Fixture.reminder(71, owner: 10, message: "Same day, higher id", remindAt: "2026-12-04T00:00:00Z"),
                Fixture.reminder(62, owner: 10, message: "Fractional", remindAt: "2026-12-20T00:00:00.5Z"),
            ]]),
            Fixture.contact(11, "Bob"),
        ]
        let body = Fixture.page(contacts, total: 2)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let directory = try await server.client().snapshot().directory

        let ada = try #require(directory.page(for: ContactID(rawValue: 10))).person.details.reminders.reminders
        #expect(ada.map(\.id) == [64, 71, 65, 66, 67, 68, 69, 70, 62])
        #expect(ada.map(\.recurrence) == [
            .other("fortnightly"), .once, .yearly, .sixMonths, .quarterly, .monthly, .weekly, .once, .once,
        ])
        #expect(ada[0].message == "Call fortnightly")
        #expect(ada[0].remindAt == Date(timeIntervalSince1970: 1_796_342_400))
        #expect(ada[8].remindAt == Date(timeIntervalSince1970: 1_797_724_800.5))
        #expect(directory.page(for: ContactID(rawValue: 11))?.person.details.reminders == .empty)
    }

    @Test(arguments: ["2026-12-05", "2026-12-05 00:00:00Z", ""])
    func unreadableReminderDateFailsTheRefresh(_ date: String) async {
        let contact = Fixture.contact(1, "Alice", details: ["reminders": [
            Fixture.reminder(5, owner: 1, message: "Call", remindAt: date),
        ]])
        let body = Fixture.page([contact], total: 1)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        await #expect(throws: MeerkatError.unexpectedResponse(context: "contacts.0.reminders.0.remind_at")) {
            try await server.client().snapshot().directory
        }
    }

    @Test func activitiesComeWithTheParticipantsTheirEndpointSends() async throws {
        let activities = Fixture.activities([
            Fixture.activity(31, title: "Walk", date: "2027-01-20T00:00:00.5Z", with: [1]),
            Fixture.activity(30, title: "Dinner", date: "2026-11-15T00:00:00Z", location: "Luigi's",
                             description: "Birthday dinner.\nBring a card.", with: [3, 1, 2]),
            Fixture.activity(29, title: "Alone", date: "2026-10-01T00:00:00Z"),
        ])
        let contacts = Fixture.page([
            Fixture.contact(1, "Alice"), Fixture.contact(2, "Bob"), Fixture.contact(3, "Gran", archived: true),
            Fixture.contact(4, "Dave"),
        ], total: 4)
        let server = StubServer(activities: { _ in .init(status: 200, body: activities) },
                                contacts: { _ in .init(status: 200, body: contacts) })
        let directory = try await server.client().snapshot().directory

        func others(_ contact: UInt) -> [[String]] {
            (directory.page(for: ContactID(rawValue: contact))?.activities ?? []).map { $0.people.map(\.firstName) }
        }
        #expect(others(1) == [[], ["Bob", "Gran"]])
        #expect(others(2) == [["Alice", "Gran"]])
        #expect(others(3) == [["Alice", "Bob"]])
        #expect(others(4) == [])

        #expect(directory.activities == [
            Activity(id: 31, title: "Walk", date: Date(timeIntervalSince1970: 1_800_403_200.5), location: "",
                     description: "", participants: [ContactID(rawValue: 1)]),
            Activity(id: 30, title: "Dinner", date: Date(timeIntervalSince1970: 1_794_700_800), location: "Luigi's",
                     description: "Birthday dinner.\nBring a card.",
                     participants: Set([1, 2, 3].map(ContactID.init(rawValue:)))),
            Activity(id: 29, title: "Alone", date: Date(timeIntervalSince1970: 1_790_812_800), location: "",
                     description: "", participants: []),
        ])
    }

    /// Meerkat 1.8.0 sends no `image`, and 2.0 sends "" for none.
    @Test func imageNamesComeWithNotesAndActivities() async throws {
        func with(_ image: String?, _ record: [String: Any]) -> [String: Any] {
            image.map { record.merging(["image": $0]) { $1 } } ?? record
        }
        let day = "2026-11-15T00:00:00Z"
        let names = ["x_image.jpg", "", nil]
        func notes(from id: Int, owner: Int?) -> [[String: Any]] {
            names.enumerated().map { with($1, Fixture.note(id - $0, owner: owner, date: day, content: "Hi")) }
        }
        let contacts = Fixture.page([Fixture.contact(1, "Alice", details: ["notes": notes(from: 9, owner: 1)])], total: 1)
        let journal = Fixture.journal(notes(from: 19, owner: nil))
        let activities = Fixture.activities(names.enumerated().map {
            with($1, Fixture.activity(29 - $0, title: "Walk", date: day))
        })
        let server = StubServer(activities: { _ in .init(status: 200, body: activities) },
                                journal: { _ in .init(status: 200, body: journal) },
                                contacts: { _ in .init(status: 200, body: contacts) })

        let snapshot = try await server.client().snapshot()

        let expected = [PhotoRef(meerkat: "x_image.jpg"), nil, nil]
        #expect(snapshot.directory.people.first?.details.notes.notes.map(\.image) == expected)
        #expect(snapshot.journal.notes.map(\.image) == expected)
        #expect(snapshot.directory.activities.map(\.image) == expected)
        // The write layer reads the same records alone.
        #expect(notes(from: 9, owner: 1).map { NoteResource.parse(jsonObject($0))?.note.image } == expected)
        #expect(names.map { ActivityResource.parse(jsonObject(with($0, Fixture.activity(1, title: "", date: day))))?.image }
            == expected)
    }

    @Test func pagesThroughEveryActivity() async throws {
        let all = (1...250).map { Fixture.activity($0, title: "a\($0)", date: "2026-11-15T00:00:00Z", with: [1]) }
        let pages = (1...3).map { page in
            Fixture.activities(Array(all.dropFirst((page - 1) * 100).prefix(100)), total: all.count, page: page)
        }
        let server = StubServer(activities: { request in
            let page = Int(query(request)["page"] ?? "") ?? 0
            return .init(status: 200, body: pages.indices.contains(page - 1) ? pages[page - 1] : Data())
        }, contacts: { _ in .init(status: 200, body: Fixture.page([Fixture.contact(1, "Alice")], total: 1)) })
        let directory = try await server.client().snapshot().directory

        #expect(directory.activities.count == 250)
        #expect(directory.page(for: ContactID(rawValue: 1))?.activities.count == 250)
        let asked = server.requests.filter { StubServer.path($0) == "/api/v1/activities" }.map(query)
        #expect(asked.map { $0["page"] } == ["1", "2", "3"])
        #expect(asked.allSatisfy { $0["limit"] == "100" && $0["include"] == "contacts" })
    }

    @Test func nullActivitiesIsNone() async throws {
        let server = StubServer(activities: { _ in .init(status: 200, body: Fixture.activities(nil)) },
                                contacts: { _ in .init(status: 200, body: Fixture.page([Fixture.contact(1, "Alice")], total: 1)) })
        let directory = try await server.client().snapshot().directory
        #expect(directory.activities.isEmpty)
        #expect(directory.contactIDs.count == 1)
    }

    @Test func unreadableActivityDateFailsTheRefresh() async {
        let server = StubServer(activities: { _ in
            .init(status: 200, body: Fixture.activities([Fixture.activity(30, title: "Dinner", date: "2026-11-15")]))
        }, contacts: { _ in .init(status: 200, body: Fixture.page([Fixture.contact(1, "Alice")], total: 1)) })
        await #expect(throws: MeerkatError.unexpectedResponse(context: "activities.0.date")) {
            try await server.client().snapshot().directory
        }
    }

    private let alicesPhoto = PhotoKey.contact(ContactID(rawValue: 7), PhotoRef(meerkat: "a_photo.jpg")!)

    @Test func profilePictureReturnsJPEGBytes() async throws {
        let server = StubServer { _ in .jpeg(Fixture.jpeg(7)) }
        let photo = try await server.client().photo(alicesPhoto)

        #expect(photo.data == Fixture.jpeg(7))
        let request = try #require(server.requests.first)
        #expect(request.url?.path() == "/api/v1/contacts/7/profile_picture")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.token)")
    }

    @Test func profilePictureMissingIsNotFound() async {
        let server = StubServer { _ in .init(status: 404, body: Fixture.error("NOT_FOUND", "Photo not found")) }
        await #expect(throws: MeerkatError.notFound) {
            try await server.client().photo(alicesPhoto)
        }
    }

    @Test(arguments: [
        Data("<html>Sign in</html>".utf8),
        Data(),
        Fixture.jpeg() + Data(count: PhotoJPEG.maxBytes),
    ])
    func profilePictureRejectsNonJPEGBody(_ body: Data) async {
        let server = StubServer { _ in .jpeg(body) }
        await #expect(throws: MeerkatError.unexpectedResponse(context: "contacts/7/profile_picture")) {
            try await server.client().photo(alicesPhoto)
        }
    }

    @Test func thumbnailDecodesFromADataURLOrThisContactsPath() async throws {
        let jpeg = Fixture.jpeg(3)
        let thumbnails = [
            Fixture.thumbnailDataURL(jpeg),
            Fixture.thumbnailPath(2, version: "9b2c"),
            "/api/v1/contacts/3/profile_picture?v=9b2c&thumbnail=true",
            "",
            Fixture.thumbnailPath(4, version: "9b2c"),
            "/api/v1/contacts/6/photo?thumbnail=true&v=9b2c",
            "https://elsewhere.example\(Fixture.thumbnailPath(7, version: "9b2c"))",
            "/api/v1/contacts/8/profile_picture?thumbnail=true",
            "/api/v1/contacts/9/profile_picture?thumbnail=true&v=",
            "/api/v1/contacts/10/profile_picture?thumbnail=false&v=9b2c",
        ]
        let contacts = thumbnails.enumerated().map { Fixture.contact($0 + 1, "C\($0 + 1)", thumbnail: $1) }
        let body = Fixture.page(contacts, total: contacts.count)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })

        let directory = try await server.client().snapshot().directory

        func thumbnail(_ id: UInt) -> Thumbnail? { directory.person(ContactID(rawValue: id))?.thumbnail }
        #expect(thumbnail(1) == .inline(jpeg))
        for id: UInt in [2, 3] {
            let ref = try #require(ThumbnailRef(contact: ContactID(rawValue: id), version: "9b2c"))
            #expect(thumbnail(id) == .pending(ref, stale: nil))
        }
        for id: UInt in 4...10 {
            #expect(thumbnail(id) == Thumbnail.none, "contact \(id)")
        }
        #expect(!server.requests.contains { StubServer.path($0).hasSuffix("/profile_picture") }, "decoding fetches nothing")
    }

    @Test func thumbnailFetchesThisContactsVersionWithTheToken() async throws {
        let server = StubServer { _ in .jpeg(Fixture.jpeg(7)) }
        let ref = try #require(ThumbnailRef(contact: ContactID(rawValue: 7), version: "9b2c"))

        let thumbnail = try await server.client().thumbnail(ref)

        #expect(thumbnail.data == Fixture.jpeg(7))
        let request = try #require(server.requests.first)
        #expect(request.url?.path() == "/api/v1/contacts/7/profile_picture")
        let query = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems
        #expect(Set(query ?? []) == [URLQueryItem(name: "thumbnail", value: "true"), URLQueryItem(name: "v", value: "9b2c")])
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.token)")
    }

    @Test func thumbnailRejectsANonJPEGBody() async throws {
        let server = StubServer { _ in .jpeg(Data("<html>Sign in</html>".utf8)) }
        let ref = try #require(ThumbnailRef(contact: ContactID(rawValue: 7), version: "9b2c"))
        await #expect(throws: MeerkatError.unexpectedResponse(context: "thumbnail")) {
            try await server.client().thumbnail(ref)
        }
    }

    @Test func nullListsAndCustomFieldsDecodeAsEmpty() async throws {
        let body = Fixture.page([Fixture.contact(1, "Alice")], total: 1)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        let directory = try await server.client().snapshot().directory
        #expect(directory.page(for: ContactID(rawValue: 1))?.person.details == ContactDetails())
    }

    @Test func nullFieldSettingsAreMeerkatsDefault() async throws {
        let server = StubServer { _ in .init(status: 200, body: Fixture.me) }
        let settings = FieldSettings(try await server.client().storedFieldSettings(), birthdayFilter: .all)

        #expect(server.requests.first?.url?.path() == "/api/v1/users/me")
        #expect(settings.enabled == Set(ContactField.allCases).subtracting([.role, .workInformation, .note]))
        #expect(settings.customFieldNames.isEmpty)
        #expect(!settings.hidesEmpty)
    }

    @Test func fieldSettingsKeepTheChosenFieldsAndCustomFieldOrder() async throws {
        let body = Fixture.user(enabledFields: ["phones", "role", "shoe_size"],
                                customFieldNames: ["Shirt size", "Allergies"], hideEmptyFields: true)
        let server = StubServer { _ in .init(status: 200, body: body) }
        let settings = FieldSettings(try await server.client().storedFieldSettings(), birthdayFilter: .all)

        #expect(settings.enabled == [.phones, .role])
        #expect(settings.customFieldNames == ["Shirt size", "Allergies"])
        #expect(settings.hidesEmpty)
    }

    @Test func nullContactsSliceIsAnEmptyDirectory() async throws {
        let server = StubServer(contacts: { _ in .init(status: 200, body: Fixture.page(nil, total: 0)) })
        let directory = try await server.client().snapshot().directory
        #expect(directory.contactIDs.isEmpty)
    }

    @Test(arguments: ["UNAUTHORIZED", "TOKEN_INVALID", "TOKEN_EXPIRED"])
    func meerkatAuthErrorsRejectTheToken(_ code: String) async {
        let server = StubServer { _ in .init(status: 401, body: Fixture.error(code)) }
        await #expect(throws: MeerkatError.tokenRejected) { try await server.client().verify() }
    }

    @Test func proxy401WithoutMeerkatEnvelopeIsNotMeerkat() async {
        let server = StubServer { _ in
            .init(status: 401, body: Data("Unauthorized".utf8), headers: ["Content-Type": "text/plain"])
        }
        await #expect(throws: MeerkatError.notMeerkat(httpStatus: 401)) { try await server.client().verify() }
    }

    @Test func plainText404IsNotMeerkat() async {
        let server = StubServer { _ in
            .init(status: 404, body: Data("404 page not found".utf8), headers: ["Content-Type": "text/plain"])
        }
        await #expect(throws: MeerkatError.notMeerkat(httpStatus: 404)) { try await server.client().verify() }
    }

    @Test func htmlLoginPageOn200IsNotMeerkat() async {
        let server = StubServer { _ in
            .init(status: 200, body: Data("<html>Sign in</html>".utf8), headers: ["Content-Type": "text/html"])
        }
        await #expect(throws: MeerkatError.notMeerkat(httpStatus: 200)) { try await server.client().verify() }
    }

    @Test func rateLimitMapsToRateLimited() async {
        let server = StubServer { _ in .init(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED")) }
        await #expect(throws: MeerkatError.rateLimited) { try await server.client().snapshot().directory }
    }

    @Test func notFoundMapsToNotFound() async {
        let server = StubServer { _ in .init(status: 404, body: Fixture.error("NOT_FOUND")) }
        await #expect(throws: MeerkatError.notFound) { try await server.client().verify() }
    }

    @Test func otherMeerkatErrorKeepsCodeAndMessage() async {
        let server = StubServer { _ in .init(status: 500, body: Fixture.error("DATABASE_ERROR", "db down")) }
        await #expect(throws: MeerkatError.server(code: "DATABASE_ERROR", message: "db down")) {
            try await server.client().verify()
        }
    }

    @Test func transportFailureIsUnreachable() async {
        let server = StubServer { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: MeerkatError.unreachable(.notConnectedToInternet)) {
            try await server.client().verify()
        }
    }

    @Test func malformedContactNamesTheFailingPath() async {
        var broken = Fixture.contact(1, "Alice")
        broken.removeValue(forKey: "firstname")
        let body = Fixture.page([broken], total: 1)
        let server = StubServer(contacts: { _ in .init(status: 200, body: body) })
        await #expect(throws: MeerkatError.unexpectedResponse(context: "contacts.0.firstname")) {
            try await server.client().snapshot().directory
        }
    }

    /// `/users/me` alone tells the release, so an account with no contacts gets the right fields (ADR-0023).
    @Test func anEmptyMeerkat2AccountHasNoAnniversaryField() async throws {
        let snapshot = try await ContactServer(contacts: [], release: .v2).client().snapshot()
        #expect(snapshot.fieldSettings.release == .v2)
        #expect(snapshot.fieldSettings.enabled == FieldSettings.default.enabled.subtracting([.anniversary]).union([.note]))
    }

    @Test func aMeerkat2ContactHasNoAnniversaryKey() async throws {
        let snapshot = try await ContactServer(contacts: [Fixture.contact(1, "Alice")], release: .v2).client().snapshot()
        #expect(snapshot.directory.person(ContactID(rawValue: 1))?.firstName == "Alice")
    }

    @Test func aNoteKeyDoesNothingOnMeerkat1() async throws {
        let server = StubServer { _ in .init(status: 200, body: Fixture.user(enabledFields: ["note", "phones"])) }
        #expect(FieldSettings(try await server.client().storedFieldSettings(), birthdayFilter: .all).enabled == [.phones])
    }

    @Test func anEmptyMeerkat1AccountKeepsTheAnniversaryField() async throws {
        let snapshot = try await ContactServer(contacts: []).client().snapshot()
        #expect(snapshot.fieldSettings.release == .v1)
        #expect(snapshot.fieldSettings.enabled.contains(.anniversary))
    }

    @Test func failedLaterPageFailsTheWholeSnapshot() async {
        let first = Fixture.page((1...100).map { Fixture.contact($0, "P\($0)") }, total: 150)
        let server = StubServer(contacts: { request in
            query(request)["page"] == "1"
                ? .init(status: 200, body: first)
                : .init(status: 500, body: Fixture.error("INTERNAL_ERROR"))
        })
        await #expect(throws: MeerkatError.server(code: "INTERNAL_ERROR", message: "message")) {
            try await server.client().snapshot().directory
        }
    }
}

/// ADR-0012: Moor Cat supports Meerkat 1.8.0 and later, and finds an older server from its
/// `/users/me` reply, the first request of a sign-in and of a refresh.
@Suite struct MinimumServerTests {
    private func server(me: Data, contacts: [[String: Any]] = []) -> StubServer {
        let page = Fixture.page(contacts, total: contacts.count)
        return StubServer(me: me) { _ in .init(status: 200, body: page) }
    }

    @Test func meerkat18Verifies() async throws {
        try await server(me: Fixture.me).client().verify()
        try await server(me: Fixture.user(hideEmptyFields: true)).client().verify()
    }

    @Test(arguments: [Fixture.meBefore18, Fixture.meBefore15])
    func olderServerIsTooOldToVerify(me: Data) async {
        await #expect(throws: MeerkatError.serverTooOld) { try await server(me: me).client().verify() }
    }

    @Test(arguments: [Fixture.meBefore18, Fixture.meBefore15])
    func olderServerFailsTheRefreshBeforeTheContacts(me: Data) async {
        let server = server(me: me, contacts: [Fixture.contact(1, "Alice")])
        await #expect(throws: MeerkatError.serverTooOld) { try await server.client().snapshot() }
        #expect(server.requests.map(StubServer.path) == ["/api/v1/users/me"])
    }
}

@Suite struct CredentialInputTests {
    @Test(arguments: [
        ("meerkat.example.org", "https://meerkat.example.org"),
        ("https://meerkat.example.org/", "https://meerkat.example.org"),
        ("  https://meerkat.example.org/api/v1  ", "https://meerkat.example.org"),
        ("HTTPS://meerkat.example.org/api/v1/", "https://meerkat.example.org"),
        ("https://meerkat.example.org:8443/crm//", "https://meerkat.example.org:8443/crm"),
        ("  HTTP://192.168.1.20:8080/api/v1/ ", "http://192.168.1.20:8080"),
        ("http://meerkat.local:8080/crm/", "http://meerkat.local:8080/crm"),
        ("http://100.101.102.103:8080", "http://100.101.102.103:8080"),
        ("http://[fd12:3456::20]:8080", "http://[fd12:3456::20]:8080"),
        ("192.168.1.20:8080", "https://192.168.1.20:8080"),
        ("https://192.168.1.20", "https://192.168.1.20"),
    ])
    func serverURLNormalizes(_ input: String, _ expected: String) {
        #expect(ServerURL(userInput: input)?.url.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "http://meerkat.example.org", "http://8.8.8.8", "http://100.128.0.1",
                      "http://[2606:4700::1111]", "http://meerkat.lan", "ftp://meerkat.example.org", "https://",
                      "https://user:pw@meerkat.example.org", "https://meerkat.example.org/?a=1",
                      "https://meerkat.example.org/#top"])
    func serverURLRejects(_ input: String) {
        #expect(ServerURL(userInput: input) == nil)
    }

    @Test(arguments: ["https://meerkat.example.org", "meerkat.example.org", "https://192.168.1.20"])
    func httpsIsEncrypted(_ input: String) {
        #expect(ServerURL(userInput: input)?.isEncrypted == true)
    }

    @Test func localHttpIsNotEncrypted() {
        #expect(ServerURL(userInput: "http://192.168.1.20:8080")?.isEncrypted == false)
    }

    @Test(arguments: ["10.0.0.1", "10.255.255.255", "172.16.0.1", "172.31.255.254", "192.168.0.1",
                      "169.254.10.10", "100.64.0.0", "100.127.255.255", "[fc00::1]", "[FD12:3456::20]",
                      "[fe80::1]", "[fe80::1%en0]", "[febf::1]", "meerkat.local", "Meerkat.LOCAL", "nas.home.local",
                      "nas", "NAS-2"])
    func localHosts(_ host: String) {
        #expect(ServerURL.isLocal(host: host))
    }

    @Test(arguments: ["8.8.8.8", "172.15.0.1", "172.32.0.1", "192.169.0.1", "100.63.255.255", "100.128.0.0",
                      "127.0.0.1", "0.0.0.0", "256.1.1.1", "192.168.1", "192.168.1.1.1", "010.0.0.1", "192.168.01.1",
                      "3232235777", "0xc0a80101", "[2606:4700::1111]", "[::1]", "[::ffff:192.168.1.1]",
                      "[fec0::1]", "[fd00::1", "[nas]", "meerkat.example.org", "meerkat.lan", "nas.home.arpa",
                      "nas.internal", "meerkat.local.", "local.example.org", ".local", "-nas", "nas-",
                      "nas_1", "nàs", "localhost.example", ""])
    func publicOrMalformedHosts(_ host: String) {
        #expect(!ServerURL.isLocal(host: host))
    }

    /// ADR-0017: the only App Transport Security exceptions are the local network and Tailscale.
    @Test func appTransportSecurityAllowsOnlyLocalNetworkingAndTailscale() throws {
        let ats = try #require(Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? NSDictionary)
        #expect(ats == [
            "NSAllowsLocalNetworking": true,
            "NSExceptionDomains": ["100.64.0.0/10": ["NSExceptionAllowsInsecureHTTPLoads": true]],
        ] as NSDictionary)
    }

    @Test func storedCredentialsWithALocalHttpServerRoundTrip() throws {
        let credentials = Credentials(server: try #require(ServerURL(userInput: "http://192.168.1.20:8080")),
                                      token: try #require(APIToken(userInput: "meerkat_abc")))
        let decoded = try JSONDecoder().decode(Credentials.self, from: JSONEncoder().encode(credentials))
        #expect(decoded == credentials)
        #expect(decoded.server.url.absoluteString == "http://192.168.1.20:8080")
    }

    @Test func tokenIsTrimmed() {
        #expect(APIToken(userInput: " meerkat_abc\n") == APIToken(userInput: "meerkat_abc"))
    }

    @Test(arguments: ["", "abc", "meerkat_", "meerkat_ab cd", "Bearer meerkat_abc"])
    func tokenRejects(_ input: String) {
        #expect(APIToken(userInput: input) == nil)
    }

    @Test func credentialsNeverPrintTheSecret() {
        let credentials = StubServer { _ in .init(status: 200, body: Data()) }.credentials
        var dumped = ""
        dump(credentials, to: &dumped)
        for text in [String(describing: credentials), String(reflecting: credentials),
                     "\(credentials.token)", dumped] {
            #expect(!text.contains("STUBSECRET"))
        }
    }

    @Test func credentialsRoundTripThroughStorageEncoding() throws {
        let credentials = StubServer { _ in .init(status: 200, body: Data()) }.credentials
        let decoded = try JSONDecoder().decode(Credentials.self, from: JSONEncoder().encode(credentials))
        #expect(decoded == credentials)
    }

    @Test func storedCredentialsAreRevalidated() {
        let stored = Fixture.json(["server": "http://insecure.example.org", "token": "meerkat_abc"])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Credentials.self, from: stored) }
    }

    @Test func credentialsSavedBeforePasswordSignInLoadAsPasted() throws {
        let stored = Fixture.json(["server": "https://meerkat.example.org", "token": "meerkat_abc"])
        let credentials = try JSONDecoder().decode(Credentials.self, from: stored)
        #expect(credentials.origin == .pasted)
        #expect(credentials.token == APIToken(userInput: "meerkat_abc"))
    }

    @Test func mintedCredentialsRoundTripWithTheirTokenId() throws {
        let pasted = StubServer { _ in .init(status: 200, body: Data()) }.credentials
        let minted = Credentials(server: pasted.server, token: pasted.token,
                                 origin: .minted(MintedToken(id: 42, name: "Moor Cat 2026-12-08 14:05")))
        let decoded = try JSONDecoder().decode(Credentials.self, from: JSONEncoder().encode(minted))
        #expect(decoded.origin == .minted(MintedToken(id: 42, name: "Moor Cat 2026-12-08 14:05")))
        #expect(decoded == minted)
    }

    @Test func storedMintedTokenWithoutAnIdIsRejected() {
        let stored = Fixture.json(["server": "https://meerkat.example.org", "token": "meerkat_abc",
                                   "minted": ["name": "Moor Cat"]])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Credentials.self, from: stored) }
    }
}

@Suite struct PasswordSignInTests {
    private let login = PasswordLogin(identifier: " jason ", password: " pass word ")!

    private func mint(on server: StubServer, name: String = "Moor Cat 2026-12-08 14:05")
        async throws(SignInError) -> Credentials {
        try await MeerkatClient.mintCredentials(server: ServerURL(userInput: server.host)!, login: login,
                                                tokenName: name, stubProtocols: [StubProtocol.self])
    }

    @Test func logsInThenCreatesATokenWithTheSessionCookie() async throws {
        let server = StubServer { request in
            StubServer.path(request).hasSuffix("/login") ? .loggedIn : .minted(for: request)
        }
        let credentials = try await mint(on: server)

        #expect(credentials.server == ServerURL(userInput: server.host))
        #expect(credentials.token == APIToken(userInput: StubServer.mintedToken))
        #expect(credentials.origin == .minted(MintedToken(id: 42, name: "Moor Cat 2026-12-08 14:05")))
        #expect(server.requests.count == 2)
        let login = server.requests[0], create = server.requests[1]
        #expect(login.httpMethod == "POST")
        #expect(login.url?.path() == "/api/v1/login")
        #expect(login.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(StubServer.json(login)["identifier"] as? String == "jason")
        #expect(StubServer.json(login)["password"] as? String == " pass word ")
        #expect(create.httpMethod == "POST")
        #expect(create.url?.path() == "/api/v1/api-tokens")
        #expect(create.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.jwt)")
        #expect(create.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(StubServer.json(create)["name"] as? String == "Moor Cat 2026-12-08 14:05")
    }

    @Test func wrongPasswordSendsNothingMore() async {
        let server = StubServer { _ in .init(status: 401, body: Fixture.error("INVALID_CREDENTIALS")) }
        await #expect(throws: SignInError.wrongPassword) { try await mint(on: server) }
        #expect(server.requests.count == 1)
    }

    @Test func lockoutGivesTheTimeMeerkatNames() async throws {
        let body = Fixture.json(["error": ["code": "RATE_LIMIT_EXCEEDED", "message": "locked",
                                           "details": ["retry_after": 60, "retry_after_at": "2026-12-08T14:06:00Z"]]])
        let server = StubServer { _ in .init(status: 429, body: body) }
        let until = try Date.ISO8601FormatStyle().parse("2026-12-08T14:06:00Z")
        await #expect(throws: SignInError.lockedOut(until: until)) { try await mint(on: server) }
    }

    @Test func lockoutWithOnlySecondsCountsFromNow() async throws {
        let body = Fixture.json(["error": ["code": "RATE_LIMIT_EXCEEDED", "message": "locked",
                                           "details": ["retry_after": 120]]])
        let server = StubServer { _ in .init(status: 429, body: body) }
        let before = Date.now
        let error = await #expect(throws: SignInError.self) { try await mint(on: server) }
        guard case .lockedOut(let until) = error else { Issue.record("not a lockout: \(String(describing: error))"); return }
        #expect(until >= before.addingTimeInterval(120) && until <= Date.now.addingTimeInterval(120))
    }

    @Test func requestLimitWithoutDetailsIsNotALockout() async {
        let server = StubServer { _ in .init(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED")) }
        await #expect(throws: SignInError.meerkat(.rateLimited)) { try await mint(on: server) }
    }

    @Test func loginWithoutSessionCookieMintsNothing() async {
        let server = StubServer { _ in .init(status: 200, body: Fixture.json(["language": "en", "date_format": "iso"])) }
        await #expect(throws: SignInError.noSessionCookie) { try await mint(on: server) }
        #expect(server.requests.count == 1)
    }

    @Test func htmlPageOn200IsNotMeerkat() async {
        let server = StubServer { _ in
            .init(status: 200, body: Data("<html>Sign in</html>".utf8), headers: ["Content-Type": "text/html"])
        }
        await #expect(throws: SignInError.meerkat(.notMeerkat(httpStatus: 200))) { try await mint(on: server) }
        #expect(server.requests.count == 1)
    }

    @Test func unreachableServerIsAMeerkatError() async {
        let server = StubServer { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: SignInError.meerkat(.unreachable(.notConnectedToInternet))) { try await mint(on: server) }
    }

    @Test func failedTokenCreationAfterAGoodPassword() async {
        let server = StubServer { request in
            StubServer.path(request).hasSuffix("/login")
                ? .loggedIn : .init(status: 500, body: Fixture.error("DATABASE_ERROR", "db down"))
        }
        await #expect(throws: SignInError.mintFailed(.server(code: "DATABASE_ERROR", message: "db down"))) {
            try await mint(on: server)
        }
    }

    @Test func createdTokenThatIsNotAMeerkatTokenFails() async {
        let server = StubServer { request in
            StubServer.path(request).hasSuffix("/login")
                ? .loggedIn : .init(status: 201, body: Fixture.json(["id": 42, "name": "Moor Cat", "token": "abc"]))
        }
        await #expect(throws: SignInError.mintFailed(.unexpectedResponse(context: "api-tokens"))) {
            try await mint(on: server)
        }
    }

    @Test func tokenNameIsTheLocalSignInTimeInGregorianDigits() throws {
        let date = try Date.ISO8601FormatStyle().parse("2026-12-08T19:05:00Z")
        #expect(MintedToken.name(signedInAt: date, timeZone: TimeZone(identifier: "America/Chicago")!)
            == "Moor Cat on iPhone 2026-12-08 13:05")
        #expect(MintedToken.name(signedInAt: date, timeZone: TimeZone(identifier: "Asia/Tokyo")!)
            == "Moor Cat on iPhone 2026-12-09 04:05")
    }

    @Test(arguments: [("", "secret"), ("  ", "secret"), ("jason", "")])
    func emptyIdentifierOrPasswordIsNoLogin(_ identifier: String, _ password: String) {
        #expect(PasswordLogin(identifier: identifier, password: password) == nil)
    }

    @Test func loginNeverPrintsThePassword() {
        let login = PasswordLogin(identifier: "jason", password: "hunter2-SECRET")!
        var dumped = ""
        dump(login, to: &dumped)
        for text in [String(describing: login), String(reflecting: login), "\(login)", dumped] {
            #expect(!text.contains("SECRET"))
        }
    }
}

@Suite struct RevokeTests {
    private func client(_ server: StubServer, origin: TokenOrigin) -> MeerkatClient {
        let stub = server.credentials
        return MeerkatClient(credentials: Credentials(server: stub.server, token: stub.token, origin: origin),
                             stubProtocols: [StubProtocol.self])
    }

    private let minted = TokenOrigin.minted(MintedToken(id: 42, name: "Moor Cat 2026-12-08 14:05"))

    @Test func pastedTokenIsNeverRevoked() async throws {
        let server = StubServer { _ in .init(status: 200, body: Fixture.json(["message": "revoked"])) }
        try await client(server, origin: .pasted).revokeOwnToken()
        #expect(server.requests.isEmpty)
    }

    @Test func mintedTokenRevokesItselfById() async throws {
        let server = StubServer { _ in .init(status: 200, body: Fixture.json(["message": "revoked"])) }
        try await client(server, origin: minted).revokeOwnToken()
        let request = try #require(server.requests.first)
        #expect(server.requests.count == 1)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path() == "/api/v1/api-tokens/42")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.token)")
    }

    @Test(arguments: [(401, "TOKEN_INVALID"), (404, "NOT_FOUND")])
    func tokenAlreadyGoneCountsAsRevoked(_ status: Int, _ code: String) async throws {
        let server = StubServer { _ in .init(status: status, body: Fixture.error(code)) }
        try await client(server, origin: minted).revokeOwnToken()
    }

    @Test func serverErrorIsReported() async {
        let server = StubServer { _ in .init(status: 500, body: Fixture.error("DATABASE_ERROR", "db down")) }
        await #expect(throws: MeerkatError.server(code: "DATABASE_ERROR", message: "db down")) {
            try await client(server, origin: minted).revokeOwnToken()
        }
    }
}

private func contactRequests(_ server: StubServer) -> [URLRequest] {
    server.requests.filter { StubServer.path($0) == "/api/v1/contacts" }
}

private func query(_ request: URLRequest) -> [String: String] {
    let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
}
