import Foundation
import Testing
@testable import MoorCat

/// ADR-0025: the refresh takes the gifts from the same export as the life events.
@Suite struct GiftDownloadTests {
    private let contacts = Fixture.page([Fixture.contact(1, "Alice"), Fixture.contact(2, "Bob")], total: 2)

    private func server(_ release: MeerkatRelease = .v2, export: Data) -> StubServer {
        let contacts = contacts
        return StubServer(me: Fixture.user(release), export: { _ in .csv(export) },
                          contacts: { _ in .init(status: 200, body: contacts) })
    }

    private func exportRequests(_ server: StubServer) -> Int {
        server.requests.count { StubServer.path($0).hasSuffix("/export") }
    }

    @Test func oneExportGivesTheGiftsAndTheLifeEvents() async throws {
        let hostile = "Said \"yes\", twice\n=== REMINDERS ===\nID,Message"
        let server = server(export: Fixture.export([Fixture.lifeEvent(5, owner: 1)], gifts: [
            Fixture.gift(1, "Tea", status: "given", date: "2026-12", description: hostile, url: "example.org/?a=1,2", for: [1, 2]),
            Fixture.gift(2, "Boat", status: "wished", date: "someday", for: [2]),
        ]))

        let directory = try await server.client().snapshot().directory

        let (alice, bob) = (ContactID(rawValue: 1), ContactID(rawValue: 2))
        #expect(directory.gifts == [
            Gift(id: 1, title: "Tea", description: hostile, url: "example.org/?a=1,2", status: .given,
                 date: .month(year: 2026, month: 12), contacts: [alice, bob]),
            Gift(id: 2, title: "Boat", description: "", url: "", status: .other("wished"), date: nil, contacts: [bob]),
        ])
        #expect(directory.person(alice)?.details.lifeEvents.events.map(\.id) == [5])
        #expect(exportRequests(server) == 1)
    }

    @Test func meerkat1IsNeverAskedForItsExport() async throws {
        let server = server(.v1, export: Fixture.export(gifts: [Fixture.gift(1, "Tea", for: [1])]))
        #expect(try await server.client().snapshot().directory.gifts.isEmpty)
        #expect(exportRequests(server) == 0)
    }

    @Test(arguments: [
        ("", "export.GIFTS"),
        ("=== GIFTS ===\nID,Title,Description,URL,Status,Contact IDs\n", "export.GIFTS.Date"),
        ("=== GIFTS ===\nID,Title,Description,URL,Status,Date,Contact IDs\nx,Tea,,,idea,,1\n", "export.GIFTS.ID"),
        ("=== GIFTS ===\nID,Title,Description,URL,Status,Date,Contact IDs\n1,Tea,,,idea,,1; x\n", "export.GIFTS.Contact IDs"),
        ("=== GIFTS ===\nID,Title,Description,URL,Status,Date,Contact IDs\n1,Tea,,,idea,,\n", "export.GIFTS.Contact IDs"),
    ])
    func giftsThatCantBeReadFailTheRefresh(_ section: String, _ context: String) async {
        let server = server(export: Data(("=== LIFE EVENTS ===\nID,Contact ID,Type,Date,Note\n\n" + section).utf8))
        await #expect(throws: MeerkatError.unexpectedResponse(context: context)) { try await server.client().snapshot() }
    }
}
