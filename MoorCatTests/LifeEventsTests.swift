import Foundation
import Testing
@testable import MoorCat

private let events = "LIFE EVENTS"

private func export(_ text: String) throws -> ExportFile { try #require(ExportFile(Data(text.utf8))) }

@Suite struct ExportFileTests {
    @Test func readsQuotedFieldsAsTheyWereWritten() throws {
        let note = "Said \"yes\",\nthen \"\"\r\n\ncake, tea"
        let file = try export("=== LIFE EVENTS ===\nID,Note,Type\n1,\(Fixture.csv([[note]]).dropLast()),Zoë\n2,,\" x\"\n")
        #expect(try file.rows(of: events, columns: ["ID", "Note", "Type"]) == [["1", note, "Zoë"], ["2", "", " x"]])
    }

    @Test func aSectionLineInsideANoteIsText() throws {
        let note = "Before\n=== LIFE EVENTS ===\nID,Type\n9,Wedding\n\n=== GIFTS ===\nAfter"
        let file = try #require(ExportFile(Fixture.export([Fixture.lifeEvent(1, owner: 1, note: note)], note: note)))
        #expect(try file.rows(of: events, columns: ["ID", "Note"]) == [["1", note]])
        #expect(try file.rows(of: "NOTES", columns: ["Content"]) == [[note]])
        #expect(try file.rows(of: "REMINDERS", columns: ["Message"]) == [["Tea"]], "the last section, with no line after it")
    }

    @Test func columnsAreFoundByName() throws {
        let file = try export("=== LIFE EVENTS ===\nNew,Type,ID\nx,Wedding,4\n")
        #expect(try file.rows(of: events, columns: ["ID", "Type"]) == [["4", "Wedding"]])
    }

    @Test(arguments: ["ID,Type\n", "ID,Type\n\n=== GIFTS ===\nID,Title\n3,Tea\n"])
    func aSectionWithOnlyItsHeaderHasNoRows(_ text: String) throws {
        #expect(try export("=== LIFE EVENTS ===\n" + text).rows(of: events, columns: ["ID"]).isEmpty)
    }

    @Test(arguments: [
        ("=== NOTES ===\nID,Type\n1,x\n", "export.LIFE EVENTS"),
        ("=== LIFE EVENTS ===\n\n=== GIFTS ===\nID,Type\n", "export.LIFE EVENTS"),
        ("=== LIFE EVENTS ===\nID,Kind\n1,x\n", "export.LIFE EVENTS.Type"),
        ("=== LIFE EVENTS ===\nID,Type\n1\n", "export.LIFE EVENTS"),
        ("=== LIFE EVENTS ===\nID,Type\n1,\"cut off", "export.LIFE EVENTS"),
    ])
    func aSectionThatCantBeReadIsAnError(_ text: String, _ context: String) throws {
        let file = try export(text)
        #expect(throws: MeerkatError.unexpectedResponse(context: context)) {
            try file.rows(of: events, columns: ["ID", "Type"])
        }
    }

    @Test(arguments: ["", "\n", "<html>Sign in</html>", "<html>\n=== LIFE EVENTS ===\nID,Type\n</html>", "{}"])
    func aBodyThatDoesNotStartWithASectionIsNoExport(_ body: String) {
        #expect(ExportFile(Data(body.utf8)) == nil)
    }
}

@Suite struct ContactLifeEventsTests {
    @Test func latestFirstThenTheOnesWithNoYearThenTheOnesWithNoDate() {
        let dates: [(UInt, String)] = [(1, "2010-06-12"), (2, "--12-31"), (3, "2010-06-13"), (4, "2010-06-12"), (5, "someday"),
                     (6, "--01-02"), (7, "1998-12-31"), (8, "2010-02-30"), (9, "--12-31")]
        let events = dates.map { LifeEvent(id: $0, type: "Moved", date: PartialDate(meerkat: $1), note: "") }
        #expect(ContactLifeEvents(events).events.map(\.id) == [3, 4, 1, 7, 9, 2, 6, 8, 5])
        #expect(ContactLifeEvents(events.reversed()) == ContactLifeEvents(events))
    }
}

/// ADR-0025: the refresh takes the life events from Meerkat 2.0's export.
@Suite struct LifeEventDownloadTests {
    private let contacts = Fixture.page([Fixture.contact(1, "Alice"), Fixture.contact(2, "Bob")], total: 2)

    private func server(_ release: MeerkatRelease = .v2, export: Data) -> StubServer {
        let contacts = contacts
        return StubServer(me: Fixture.user(release), export: { _ in .csv(export) },
                          contacts: { _ in .init(status: 200, body: contacts) })
    }

    private func exportRequests(_ server: StubServer) -> [URLRequest] {
        server.requests.filter { StubServer.path($0).hasSuffix("/export") }
    }

    @Test func eachContactGetsItsEventsAndAnEventOfAnUnknownContactIsDropped() async throws {
        let server = server(export: Fixture.export([
            Fixture.lifeEvent(1, owner: 1, date: "1990-04-01"), Fixture.lifeEvent(2, owner: 9),
            Fixture.lifeEvent(3, owner: 1, type: "Wedding", date: "1991-02-30", note: "Rain, then sun"),
            Fixture.lifeEvent(4, owner: 1, date: "--04-01"),
        ]))

        let directory = try await server.client().snapshot().directory

        #expect(directory.person(ContactID(rawValue: 1))?.details.lifeEvents.events == [
            LifeEvent(id: 1, type: "Anniversary", date: PartialDate(meerkat: "1990-04-01"), note: ""),
            LifeEvent(id: 4, type: "Anniversary", date: PartialDate(meerkat: "--04-01"), note: ""),
            LifeEvent(id: 3, type: "Wedding", date: nil, note: "Rain, then sun"),
        ])
        #expect(directory.person(ContactID(rawValue: 2))?.details.lifeEvents == .empty)
        #expect(directory.contactIDs.count == 2)
        #expect(exportRequests(server).map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer \(StubServer.token)"],
                "one request for all contacts")
    }

    @Test func meerkat1IsNeverAskedForItsExport() async throws {
        let server = server(.v1, export: Fixture.export([Fixture.lifeEvent(1, owner: 1)]))
        let snapshot = try await server.client().snapshot()
        #expect(snapshot.directory.person(ContactID(rawValue: 1))?.details.lifeEvents == .empty)
        #expect(exportRequests(server).isEmpty)
    }

    @Test(arguments: [
        ("<html>Sign in</html>", MeerkatError.notMeerkat(httpStatus: 200)),
        ("=== NOTES ===\nID\n", .unexpectedResponse(context: "export.LIFE EVENTS")),
        ("=== LIFE EVENTS ===\nID,Contact ID,Type,Note\n", .unexpectedResponse(context: "export.LIFE EVENTS.Date")),
        ("=== LIFE EVENTS ===\nID,Contact ID,Type,Date,Note\nx,1,Moved,2010-06-12,\n",
         .unexpectedResponse(context: "export.LIFE EVENTS.ID")),
        ("=== LIFE EVENTS ===\nID,Contact ID,Type,Date,Note\n1,,Moved,2010-06-12,\n",
         .unexpectedResponse(context: "export.LIFE EVENTS.Contact ID")),
    ])
    func anExportThatCantBeReadFailsTheRefresh(_ body: String, _ error: MeerkatError) async {
        let server = server(export: Data(body.utf8))
        await #expect(throws: error) { try await server.client().snapshot() }
    }

    @Test func aFailedExportFailsTheRefresh() async {
        let contacts = contacts
        let server = StubServer(me: Fixture.user(.v2), export: { _ in
            .init(status: 500, body: Fixture.error("INTERNAL_ERROR", "Failed to generate export"))
        }, contacts: { _ in .init(status: 200, body: contacts) })
        await #expect(throws: MeerkatError.server(code: "INTERNAL_ERROR", message: "Failed to generate export")) {
            try await server.client().snapshot()
        }
    }
}
