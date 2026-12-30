import Foundation
import Synchronization
import Testing
@testable import MoorCat

private typealias Stored = FieldSettingsServer.Stored

private func names(_ circles: String...) -> CircleNames { CircleNames(circles)! }

/// The Birthdays tab and the widget, for one account.
@Suite struct FilteredBirthdaysTests {
    /// Fay and Wes each have a child who is no contact. Nora has no circle.
    private static let people = [
        Sample.person(1, "Fay", birthday: "--01-01", circles: ["Family"]),
        Sample.person(2, "Wes", birthday: "--01-02", circles: ["work ", "Chess"]),
        Sample.person(3, "Nora", birthday: "--01-03"),
        Sample.person(4, "Ida", birthday: "--01-04", circles: ["Family", "Work"]),
    ]
    private static let rows = [
        Sample.row(10, owner: 1, "Child", name: "Fay's child", birthday: "--02-01"),
        Sample.row(11, owner: 2, "Child", name: "Wes's child", birthday: "--02-02"),
        Sample.row(12, owner: 3, "Friend", linked: 1, name: "Fay", birthday: "--01-01"),
    ]

    /// The names on the tab. Fails when the widget lists others.
    private func listed(_ filter: BirthdayFilter = .all, me: UInt? = nil) -> [String] {
        let settings = FieldSettings(enabled: [.birthday], customFieldNames: [], on: .v2,
                                     me: me.map(ContactID.init(rawValue:)), birthdays: filter)
        let snapshot = Sample.snapshot(Directory(people: Self.people, rows: Self.rows), settings: settings)
        let today = CalendarDay(2027, 1, 1)
        let tab = snapshot.upcomingBirthdays(from: today).map(\.celebrant.displayName)
        #expect(WidgetDigest(snapshot).nextBirthdays(from: today).map(\.name) == tab)
        return tab.map { $0.replacingOccurrences(of: " Smith", with: "") }
    }

    private static let children = ["Fay's child", "Wes's child"]

    @Test func withNoFilterEveryoneIsListed() {
        #expect(listed() == ["Fay", "Wes", "Nora", "Ida"] + Self.children)
    }

    @Test func onlySomeCirclesLeavesOutContactsInNoneOfThem() {
        #expect(listed(.only(names("Family"))) == ["Fay", "Ida"] + Self.children)
        #expect(listed(.only(names("Family", "Chess"))) == ["Fay", "Wes", "Ida"] + Self.children)
    }

    @Test func exceptSomeCirclesKeepsContactsWithNoCircle() {
        #expect(listed(.except(names("Family"))) == ["Wes", "Nora"] + Self.children)
        #expect(listed(.except(names("Family", "Chess"))) == ["Nora"] + Self.children)
    }

    @Test func letterCaseAndSpacesInNamesDoNotMatter() {
        #expect(listed(.only(names(" WORK"))) == ["Wes", "Ida"] + Self.children)
        #expect(listed(.except(names(" WORK"))) == ["Fay", "Nora"] + Self.children)
    }

    @Test func aCircleNobodyHasListsNoContact() {
        #expect(listed(.only(names("Gone"))) == Self.children)
        #expect(listed(.except(names("Gone"))) == listed())
    }

    @Test func theUserIsLeftOutAndTheirRelativesStay() {
        #expect(listed(me: 1) == ["Wes", "Nora", "Ida"] + Self.children)
        #expect(listed(.only(names("Family")), me: 1) == ["Ida"] + Self.children)
    }
}

@Suite struct BirthdayFilterParsingTests {
    @Test(arguments: [
        ("all", [], BirthdayFilter.all), ("all", ["Family"], .all),
        ("include", ["Family"], .only(names("Family"))), ("exclude", ["Family", "Work"], .except(names("Family", "Work"))),
        ("include", [], .all), ("exclude", [" "], .all), ("someday", ["Family"], .all), ("", ["Family"], .all),
    ])
    func meerkatsModes(_ mode: String, _ circles: [String], _ filter: BirthdayFilter) {
        #expect(BirthdayFilter(meerkatMode: mode, circles: circles) == filter)
    }

    @Test func circleNamesAreTrimmedAndHeldOnce() {
        #expect(names(" Family ", "", "Work", "FAMILY").names == ["Family", "Work"])
        #expect(CircleNames([]) == nil)
        #expect(CircleNames(["  "]) == nil)
    }

    @Test func theLabelNamesTwoCirclesAndCountsMore() {
        #expect(BirthdayFilter.only(names("Family")).label == "Only Family")
        #expect(BirthdayFilter.except(names("Family", "Work")).label.contains("Work"))
        #expect(BirthdayFilter.except(names("A", "B", "C")).label == "All except 3 circles")
    }
}

@Suite struct BirthdayFilterDraftTests {
    @Test func aModeThatNeedsACircleGivesNoFilterUntilOneIsChosen() {
        var draft = BirthdayFilterDraft(.all)
        #expect(draft.filter == .all)
        draft.mode = .only
        #expect(draft.filter == nil)
        draft.toggle("Family")
        #expect(draft.filter == .only(names("Family")))
        draft.mode = .except
        #expect(draft.filter == .except(names("Family")))
        draft.toggle("family")
        #expect(draft.filter == nil)
    }

    @Test func choosingACircleAndTakingItBackIsNoChange() {
        let saved = BirthdayFilter.only(names("Family", "Work"))
        var draft = BirthdayFilterDraft(saved)
        #expect(draft.filter == saved)
        draft.toggle("Family")
        #expect(draft.filter == .only(names("Work")))
        draft.toggle("Family")
        #expect(draft.filter == saved, "the order of the circles is no change")
    }

    @Test func theChoicesHoldTheFiltersOwnCirclesThatNoContactHas() {
        let saved = BirthdayFilter.only(names("work", "Gone"))
        var draft = BirthdayFilterDraft(saved)
        let expected = [("Family", true), ("Work", true), ("Gone", false)].map(BirthdayFilterDraft.Choice.init)
        #expect(draft.choices(inUse: ["Family", "Work"], saved: saved) == expected)
        draft.toggle("Gone")
        #expect(draft.choices(inUse: ["Family", "Work"], saved: saved) == expected, "a tap by mistake can be undone")
        #expect(draft.isChosen("Work"))
        #expect(!draft.isChosen("Gone"))
    }
}

@Suite struct BirthdayFilterClientTests {
    private static let filterPath = "/api/v1/users/birthday-circle-filter"

    private func filterReads(_ server: FieldSettingsServer) -> Int {
        server.stub.requests.count { $0.httpMethod == "GET" && StubServer.path($0) == Self.filterPath }
    }

    @Test func aRefreshReadsTheFilterOnce() async throws {
        let server = FieldSettingsServer(Stored(release: .v2, birthdayMode: "exclude", birthdayCircles: ["Work", "Chess"]))
        let snapshot = try await server.client().snapshot()
        #expect(snapshot.fieldSettings.birthdayFilter == .except(names("Work", "Chess")))
        #expect(filterReads(server) == 1)
    }

    @Test func aServerBeforeMeerkat2IsNotAskedForAFilter() async throws {
        let server = FieldSettingsServer()
        #expect(try await server.client().snapshot().fieldSettings.birthdayFilter == .all)
        #expect(filterReads(server) == 0)
    }

    @Test(arguments: [
        (BirthdayFilter.only(names(" Family ", "Work", "family")), #"{"circles":["Family","Work"],"mode":"include"}"#),
        (.except(names("Chess")), #"{"circles":["Chess"],"mode":"exclude"}"#),
        (.all, #"{"circles":[],"mode":"all"}"#),
    ])
    func aChangeSendsTheWholeFilter(_ filter: BirthdayFilter, _ body: String) async throws {
        let server = FieldSettingsServer(Stored(release: .v2, birthdayMode: "include", birthdayCircles: ["Old"]))
        #expect(try await server.client().changeFieldSettings(.birthdayFilter(filter)) == .birthdayFilter(filter))
        #expect(server.writes == ["birthday-circle-filter " + body])
        #expect(try await server.client().birthdayFilter() == filter)
    }

    @Test func aFilterTheServerAlreadyHoldsSendsNothing() async throws {
        let server = FieldSettingsServer(Stored(release: .v2, birthdayMode: "include", birthdayCircles: ["Work", "family"]))
        _ = try await server.client().changeFieldSettings(.birthdayFilter(.only(names("Family", "Work"))))
        #expect(server.writes.isEmpty)
    }

    @Test(arguments: [
        FieldSettingsChange.field(.role, on: true), .hidesEmpty(true), .customFields(.add("Pet")),
        .tab(.gifts, on: false), .selfContact(ContactID(rawValue: 1)),
    ])
    func anotherChangeDoesNotReadTheFilter(_ change: FieldSettingsChange) async throws {
        let server = FieldSettingsServer(Stored(release: .v2))
        _ = try await server.client().changeFieldSettings(change)
        #expect(server.writes.count == 1)
        #expect(filterReads(server) == 0)
    }

    @Test(arguments: [
        (Fixture.birthdayFilter("include", ["Work"]), "circles"), (Fixture.birthdayFilter("exclude", ["Family"]), "mode"),
        (Fixture.json(["mode": "include"]), "circles"), (Data("<html>".utf8), "circles"),
    ])
    func aReplyWithAnotherFilterMayHaveLanded(_ body: Data, _ key: String) async throws {
        let server = FieldSettingsServer(Stored(release: .v2)) { request, meerkat in
            request.httpMethod == "PATCH" ? .init(status: 200, body: body) : try meerkat(request)
        }
        let unread = MeerkatError.unexpectedResponse(context: "users/birthday-circle-filter.\(key)")
        await #expect(throws: SendFailure.outcomeUnknown(unread)) {
            try await server.client().changeFieldSettings(.birthdayFilter(.only(names("Family"))))
        }
    }
}

@Suite @MainActor struct BirthdayFilterEditingTests {
    @Test func tryAgainAfterALostReplyLandsWithoutASecondPatch() async throws {
        let lost = Mutex(true)
        let fay = Fixture.contact(1, "Fay", birthday: "--01-01")
        let server = FieldSettingsServer(Stored(release: .v2), contacts: [fay]) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "PATCH", lost.withLock({ first in defer { first = false }; return first }) {
                throw URLError(.networkConnectionLost)
            }
            return reply
        }
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        let editor = try #require(model.fieldSettingsEditor)
        let filter = BirthdayFilter.only(names("Family"))
        func listed() -> Int? { model.snapshot?.upcomingBirthdays(from: CalendarDay(2027, 1, 1)).count }

        editor.change(.birthdayFilter(filter))
        #expect(model.fieldSettings.birthdayFilter == filter, "Settings shows it at once")
        await editor.sending?.value
        #expect(editor.phase == .failed(.outcomeUnknown(.unreachable(.networkConnectionLost)), unsent: [.birthdayFilter(filter)]))
        #expect(listed() == 1, "not known to have landed")

        editor.dismiss()
        editor.send([.birthdayFilter(filter)])
        await editor.sending?.value

        #expect(editor.phase == .idle)
        #expect(model.snapshot?.fieldSettings.birthdayFilter == filter)
        #expect(listed() == 0)
        #expect(server.writes.count == 1)
    }
}
