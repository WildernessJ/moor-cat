import Foundation
import Synchronization
import Testing
@testable import MoorCat

private typealias Failure = WriteFailure<NoteResource>

/// Note 7 on contact 3, with keys this app doesn't know and a date with a time of day.
private func storedNote(_ extra: [String: Any] = [:]) -> [String: Any] {
    Fixture.note(7, owner: 3, date: "2026-11-02T14:30:15.123456Z", content: "Old")
        .merging(["pinned": true, "future": ["x": 1, "y": [NSNull(), 2.5]]]) { $1 }
        .merging(extra) { $1 }
}

private func methods(_ server: NoteServer) -> [String] {
    server.requests.map { "\($0.httpMethod ?? "GET") \(StubServer.path($0))" }
}

@Suite struct NoteUpdateTests {
    @Test func bodyIsTheServersJSONWithOnlyTheEditedKeyReplaced() async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        var draft = NoteResource.draft(of: base.value)
        draft.content = "New"

        let saved = try await client.update(base, to: draft)

        let put = try #require(server.requests.last)
        #expect(put.httpMethod == "PUT")
        #expect(StubServer.path(put) == "/api/v1/notes/7")
        let body = NoteServer.body(put)
        var expected = jsonObject(storedNote())
        expected["contact"] = nil
        expected["content"] = .string("New")
        #expect(body == expected)
        #expect(body["date"] == .string("2026-11-02T14:30:15.123456Z"), "an untouched date goes back as sent")
        #expect(saved.value.note.content == "New")
        #expect(saved.value.home == .contact(ContactID(rawValue: 3)))
        #expect(server.note(7)?["contact_id"] == .integer(3), "the note stays on its contact")
    }

    @Test func aChangedDaySendsThatDayAtMidnightUTC() async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        var draft = NoteResource.draft(of: base.value)
        #expect(draft.day == CalendarDay(2026, 11, 2))
        draft.day = CalendarDay(2026, 12, 9)

        let saved = try await client.update(base, to: draft)

        let body = NoteServer.body(try #require(server.requests.last))
        #expect(body["date"] == .string("2026-12-09T00:00:00Z"))
        #expect(body["content"] == .string("Old"))
        #expect(NoteResource.draft(of: saved.value).day == CalendarDay(2026, 12, 9))
    }

    @Test func noEditsSendNoRequest() async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)

        let saved = try await client.update(base, to: NoteResource.draft(of: base.value))

        #expect(saved == base)
        #expect(methods(server) == ["GET /api/v1/notes/7"])
    }

    @Test(arguments: ["content", "UpdatedAt", "pinned"])
    func aChangeOnTheServerSinceOpeningWritesNothing(key: String) async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        server.edit(7) { note in
            if key != "UpdatedAt" { note[key] = .string("changed elsewhere") }
        }
        var draft = NoteResource.draft(of: base.value)
        draft.content = "Mine"

        let latest = try await client.fetch(NoteResource.self, 7)
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.update(base, to: draft) }
        #expect(!server.requests.contains { $0.httpMethod == "PUT" })
    }

    @Test func aChangeOnlyInTheExpandedContactStillWrites() async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        server.edit(7, touch: false) { $0["contact"] = .object(["ID": .integer(3), "firstname": .string("Renamed")]) }
        var draft = NoteResource.draft(of: base.value)
        draft.content = "Mine"

        _ = try await client.update(base, to: draft)

        #expect(server.note(7)?["content"] == .string("Mine"))
    }

    @Test func aTimedOutPutThatLandedSucceedsOnRetryWithoutWritingAgain() async throws {
        let timeOut = Mutex(true)
        let server = NoteServer(notes: [storedNote()]) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "PUT", timeOut.withLock({ $0 }) { throw URLError(.timedOut) }
            return reply
        }
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        var draft = NoteResource.draft(of: base.value)
        draft.content = "New"

        await #expect(throws: Failure.outcomeUnknown(.unreachable(.timedOut))) { try await client.update(base, to: draft) }
        let saved = try await client.update(base, to: draft)

        #expect(saved.value.note.content == "New")
        #expect(server.requests.filter { $0.httpMethod == "PUT" }.count == 1)
    }

    @Test func aBareReplyIsReadAsTheRecordWithNoExtraRequest() async throws {
        let server = NoteServer(notes: [storedNote()]) { request, meerkat in
            let reply = try meerkat(request)
            guard request.httpMethod == "PUT",
                  case .object(let note)? = try JSONDecoder().decode(JSONObject.self, from: reply.body)["note"]
            else { return reply }
            return .init(status: 200, body: encode(note))
        }
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        var draft = NoteResource.draft(of: base.value)
        draft.content = "New"

        let saved = try await client.update(base, to: draft)

        #expect(saved.value.note.content == "New")
        #expect(methods(server) == ["GET /api/v1/notes/7", "GET /api/v1/notes/7", "PUT /api/v1/notes/7"])
    }

    @Test func aDeletedNoteIsGone() async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        _ = try server.respond(URLRequest.make("DELETE", "notes/7", host: server.stub.host))
        var draft = NoteResource.draft(of: base.value)
        draft.content = "New"

        await #expect(throws: Failure.gone) { try await client.update(base, to: draft) }
    }

    @Test func aRefusedBodyIsRejectedWithMeerkatsMessage() async throws {
        let server = NoteServer(notes: [storedNote()]) { request, meerkat in
            guard request.httpMethod == "PUT" else { return try meerkat(request) }
            return .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "content is too long"))
        }
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        var draft = NoteResource.draft(of: base.value)
        draft.content = "New"

        await #expect(throws: Failure.rejected(message: "content is too long")) { try await client.update(base, to: draft) }
    }

    /// #107: Meerkat's validator names each failing field in `details`; those reasons replace
    /// its generic "Request validation failed", in a stable order.
    @Test func aValidationErrorShowsEachReasonMeerkatGave() async throws {
        let server = NoteServer(notes: [storedNote()]) { request, meerkat in
            guard request.httpMethod == "PUT" else { return try meerkat(request) }
            return .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "Request validation failed", details: [
                "Date": "Date is required", "Content": "Content must be at most 5000 characters",
            ]))
        }
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        var draft = NoteResource.draft(of: base.value)
        draft.content = "New"

        await #expect(throws: Failure.rejected(message: "Content must be at most 5000 characters. Date is required.")) {
            try await client.update(base, to: draft)
        }
    }
}

@Suite struct NoteCreateTests {
    private let draft = NoteDraft(content: "Lunch with Ann", day: CalendarDay(2026, 12, 9))

    @Test func aContactNotePostsToTheContactAndAJournalNoteToNotes() async throws {
        let server = NoteServer(notes: [])
        let client = server.client()

        let onContact = try await client.create(NoteResource.self, draft, in: .contact(ContactID(rawValue: 3)), knownKeys: [])
        let inJournal = try await client.create(NoteResource.self, draft, in: .journal, knownKeys: [])

        #expect(methods(server) == ["POST /api/v1/contacts/3/notes", "POST /api/v1/notes"])
        let bodies = server.requests.map(NoteServer.body)
        #expect(bodies[0] == ["content": .string("Lunch with Ann"), "date": .string("2026-12-09T00:00:00Z"),
                              "contact_id": .integer(3)])
        #expect(bodies[1] == ["content": .string("Lunch with Ann"), "date": .string("2026-12-09T00:00:00Z")])
        #expect(onContact.value.home == .contact(ContactID(rawValue: 3)))
        #expect(inJournal.value.home == .journal)
        #expect(NoteResource.draft(of: inJournal.value) == draft)
    }

    @Test func aProxyErrorAfterThePostLandedFindsTheNewNoteWithoutPostingAgain() async throws {
        let server = NoteServer(notes: [Fixture.note(500, owner: nil, date: "2026-12-09T00:00:00Z", content: "Lunch with Ann")]) {
            request, meerkat in
            let reply = try meerkat(request)
            return request.httpMethod == "POST" ? .init(status: 502, body: Data("Bad Gateway".utf8)) : reply
        }

        let found = try await server.client().create(NoteResource.self, draft, in: .journal, knownKeys: [500])

        #expect(found.key == 101, "the known note 500, listed first with the same text, is not taken for the new one")
        #expect(methods(server) == ["POST /api/v1/notes", "GET /api/v1/notes"])
    }

    @Test func aProxyErrorBeforeThePostLandedIsNotSaved() async throws {
        let server = NoteServer(notes: []) { request, meerkat in
            request.httpMethod == "POST" ? .init(status: 502, body: Data()) : try meerkat(request)
        }

        await #expect(throws: Failure.notSaved(.notMeerkat(httpStatus: 502))) {
            try await server.client().create(NoteResource.self, draft, in: .contact(ContactID(rawValue: 3)), knownKeys: [])
        }
        #expect(methods(server) == ["POST /api/v1/contacts/3/notes", "GET /api/v1/contacts/3/notes"])
    }

    @Test func aFailedListCheckLeavesTheOutcomeUnknownAndTheRetryLooksFirst() async throws {
        let listFails = Mutex(true)
        let server = NoteServer(notes: []) { request, meerkat in
            if request.httpMethod == "POST" {
                _ = try meerkat(request)
                throw URLError(.networkConnectionLost)
            }
            if listFails.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let client = server.client()

        await #expect(throws: Failure.outcomeUnknown(.unreachable(.networkConnectionLost))) {
            try await client.create(NoteResource.self, draft, in: .journal, knownKeys: [])
        }
        listFails.withLock { $0 = false }
        let found = try await client.findCreated(NoteResource.self, draft, in: .journal, knownKeys: [])

        #expect(found?.key == 101)
        #expect(methods(server) == ["POST /api/v1/notes", "GET /api/v1/notes", "GET /api/v1/notes"])
    }

    @Test(arguments: [
        StubServer.Reply(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED")),
        StubServer.Reply(status: 401, body: Fixture.error("TOKEN_INVALID")),
    ])
    func aPostMeerkatRefusedSendsNoListRequest(_ refusal: StubServer.Reply) async throws {
        let server = NoteServer(notes: []) { _, _ in refusal }
        await #expect(throws: Failure.self) {
            try await server.client().create(NoteResource.self, draft, in: .journal, knownKeys: [])
        }
        #expect(methods(server) == ["POST /api/v1/notes"])
    }

    @Test func anOfflinePostSendsNoListRequest() async throws {
        let server = NoteServer(notes: []) { _, _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: Failure.notSaved(.unreachable(.notConnectedToInternet))) {
            try await server.client().create(NoteResource.self, draft, in: .journal, knownKeys: [])
        }
        #expect(server.requests.count == 1)
    }

    @Test func theListCheckReadsEveryJournalPage() async throws {
        let known = (1000...1150).map { Fixture.note($0, owner: nil, date: "2026-01-01T00:00:00Z", content: "n\($0)") }
        let server = NoteServer(notes: known + [Fixture.note(50, owner: nil, date: "2026-12-09T00:00:00Z",
                                                             content: "Lunch with Ann")]) { request, meerkat in
            request.httpMethod == "POST" ? .init(status: 504, body: Data()) : try meerkat(request)
        }

        let found = try await server.client().create(NoteResource.self, draft, in: .journal, knownKeys: Set(1000...1150))

        #expect(found.key == 50, "the match is on the second page")
        #expect(server.requests.filter { $0.httpMethod == "GET" }.count == 2)
    }
}

@Suite struct NoteDeleteTests {
    @Test func deleteRemovesTheNote() async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        try await client.delete(try await client.fetch(NoteResource.self, 7))
        #expect(server.note(7) == nil)
        #expect(methods(server).last == "DELETE /api/v1/notes/7")
    }

    @Test func aNoteAlreadyGoneIsDeleted() async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        _ = try server.respond(URLRequest.make("DELETE", "notes/7", host: server.stub.host))

        try await client.delete(base)

        #expect(!server.requests.contains { $0.httpMethod == "DELETE" })
    }

    @Test func aNoteGoneBetweenTheCheckAndTheDeleteIsDeleted() async throws {
        let server = NoteServer(notes: [storedNote()]) { request, meerkat in
            request.httpMethod == "DELETE" ? .init(status: 404, body: Fixture.error("NOT_FOUND")) : try meerkat(request)
        }
        let client = server.client()
        try await client.delete(try await client.fetch(NoteResource.self, 7))
    }

    @Test func aChangedNoteIsNotDeleted() async throws {
        let server = NoteServer(notes: [storedNote()])
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        server.edit(7) { $0["content"] = .string("changed elsewhere") }
        let latest = try await client.fetch(NoteResource.self, 7)

        await #expect(throws: Failure.changedOnServer(latest)) { try await client.delete(base) }
        #expect(!server.requests.contains { $0.httpMethod == "DELETE" })
        #expect(server.note(7) != nil)
    }

    @Test func aTimedOutDeleteLeavesTheOutcomeUnknown() async throws {
        let server = NoteServer(notes: [storedNote()]) { request, meerkat in
            if request.httpMethod == "DELETE" { throw URLError(.timedOut) }
            return try meerkat(request)
        }
        let client = server.client()
        let base = try await client.fetch(NoteResource.self, 7)
        await #expect(throws: Failure.outcomeUnknown(.unreachable(.timedOut))) { try await client.delete(base) }
    }
}

@Suite struct NoteResourceTests {
    @Test func parsesHomeFromContactID() {
        #expect(NoteResource.parse(jsonObject(storedNote()))?.home == .contact(ContactID(rawValue: 3)))
        #expect(NoteResource.parse(jsonObject(storedNote(["contact_id": NSNull()])))?.home == .journal)
        #expect(NoteResource.parse(jsonObject(storedNote(["contact_id": 0])))?.home == .journal)
        #expect(NoteResource.parse(jsonObject(storedNote(["date": "yesterday"]))) == nil)
    }

    @Test func blankOrTooLongContentCannotBeSaved() {
        let day = CalendarDay(2026, 12, 9)
        #expect(!NoteResource.problems(NoteDraft(content: " \n\t", day: day)).isEmpty)
        #expect(NoteResource.problems(NoteDraft(content: String(repeating: "é", count: 5000), day: day)).isEmpty)
        #expect(!NoteResource.problems(NoteDraft(content: String(repeating: "é", count: 5001), day: day)).isEmpty)
        // One flag emoji is two runes for Meerkat's validator.
        #expect(!NoteResource.problems(NoteDraft(content: String(repeating: "🇬🇧", count: 2501), day: day)).isEmpty)
    }
}

@Suite struct MayHaveReachedServerTests {
    @Test(arguments: [
        (MeerkatError.unreachable(.notConnectedToInternet), false),
        (.unreachable(.dataNotAllowed), false),
        (.unreachable(.cannotFindHost), false),
        (.unreachable(.dnsLookupFailed), false),
        (.unreachable(.cannotConnectToHost), false),
        (.unreachable(.secureConnectionFailed), false),
        (.unreachable(.serverCertificateUntrusted), false),
        (.unreachable(.timedOut), true),
        (.unreachable(.networkConnectionLost), true),
        (.unreachable(.unknown), true),
        (.tokenRejected, false),
        (.notFound, false),
        (.rateLimited, false),
        (.server(code: "INTERNAL_ERROR", message: "boom"), false),
        (.serverTooOld, false),
        (.notMeerkat(httpStatus: 502), true),
        (.unexpectedResponse(context: "note"), true),
    ])
    func classifies(_ error: MeerkatError, mayHaveReached: Bool) {
        #expect(error.mayHaveReachedServer == mayHaveReached)
    }
}

@Suite struct JSONValueTests {
    @Test func roundTripKeepsIntegersNullsAndNesting() throws {
        let raw = Data(#"{"ID":18446744,"n":1.5,"t":true,"z":null,"s":"a/b","a":[1,{"x":[]}],"o":{}}"#.utf8)
        let value = try JSONDecoder().decode(JSONValue.self, from: raw)
        #expect(value == .object([
            "ID": .integer(18_446_744), "n": .number(1.5), "t": .bool(true), "z": .null, "s": .string("a/b"),
            "a": .array([.integer(1), .object(["x": .array([])])]), "o": .object([:]),
        ]))
        let again = try JSONDecoder().decode(JSONValue.self, from: try JSONEncoder().encode(value))
        #expect(again == value)
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data("1".utf8)) == .integer(1))
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data("0".utf8)) != .bool(false))
    }
}

private extension URLRequest {
    static func make(_ method: String, _ path: String, host: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://\(host)/api/v1/\(path)")!)
        request.httpMethod = method
        return request
    }
}
