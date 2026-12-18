import Foundation
import Synchronization
import Testing
@testable import MoorCat

/// #118: a Meerkat after 1.8.0 sends each thumbnail as a path, which the app fetches after the refresh.
@Suite @MainActor struct ThumbnailFillTests {
    @Test func everyPendingThumbnailFillsInListOrderAndIsSaved() async throws {
        let server = PathServer(contacts: [
            Fixture.contact(1, "Zed", thumbnail: Fixture.thumbnailPath(1, version: "z1")),
            Fixture.contact(2, "Amy", archived: true, thumbnail: Fixture.thumbnailPath(2, version: "a1")),
            Fixture.contact(3, "Bob", thumbnail: Fixture.thumbnailPath(3, version: "b1")),
            Fixture.contact(4, "Cat"),
            Fixture.contact(5, "Dan", thumbnail: Fixture.thumbnailDataURL(Fixture.jpeg(5))),
        ])
        let folder = Sample.temporaryFolder()
        let model = makeModel(server, folder: folder)

        await model.refresh()
        await model.thumbnailFill?.value

        #expect(server.thumbnailRequests == [3, 1, 2], "Bob and Zed as the list shows them, archived Amy last")
        let shown = [1, 2, 3, 4, 5].map { model.directory.person(ContactID(rawValue: $0))?.thumbnail.jpeg }
        #expect(shown == [Fixture.jpeg(1), Fixture.jpeg(2), Fixture.jpeg(3), nil, Fixture.jpeg(5)])
        let saved = await SnapshotFile(folder: folder).load(key: SnapshotKey(server.stub.credentials))
        #expect(saved?.directory.pendingThumbnails == [])
        #expect(saved?.directory.person(ContactID(rawValue: 2))?.thumbnail.jpeg == Fixture.jpeg(2))
    }

    @Test func moreThanOneBatchFillsCompletely() async throws {
        let server = PathServer(contacts: (1...45).map {
            Fixture.contact($0, "C\($0)", thumbnail: Fixture.thumbnailPath($0, version: "v\($0)"))
        })
        let model = makeModel(server)

        await model.refresh()
        await model.thumbnailFill?.value

        #expect(server.thumbnailRequests.count == 45)
        #expect(model.directory.pendingThumbnails.isEmpty)
        #expect(model.directory.people.allSatisfy { $0.thumbnail.jpeg == Fixture.jpeg(UInt8($0.id.rawValue)) })
    }

    @Test func aRefreshFetchesOnlyChangedThumbnails() async throws {
        let server = PathServer(contacts: [
            Fixture.contact(1, "Alice", thumbnail: Fixture.thumbnailPath(1, version: "a1")),
            Fixture.contact(2, "Bob", thumbnail: Fixture.thumbnailPath(2, version: "b1")),
        ])
        let folder = Sample.temporaryFolder()
        let model = makeModel(server, folder: folder)
        await model.refresh()
        await model.thumbnailFill?.value

        server.edit(2) { $0["photo_thumbnail"] = .string(Fixture.thumbnailPath(2, version: "b2")) }
        server.picture[2] = Fixture.jpeg(22)
        let relaunched = makeModel(server, folder: folder)
        await relaunched.refresh()
        await relaunched.thumbnailFill?.value

        #expect(server.thumbnailRequests == [1, 2, 2])
        #expect(relaunched.directory.person(ContactID(rawValue: 1))?.thumbnail.jpeg == Fixture.jpeg(1))
        #expect(relaunched.directory.person(ContactID(rawValue: 2))?.thumbnail.jpeg == Fixture.jpeg(22))
    }

    @Test func aMissingThumbnailStaysPendingAndTheOthersStillFill() async throws {
        let server = PathServer(contacts: [
            Fixture.contact(1, "Alice", thumbnail: Fixture.thumbnailPath(1, version: "a1")),
            Fixture.contact(2, "Bob", thumbnail: Fixture.thumbnailPath(2, version: "b1")),
            Fixture.contact(3, "Cat", thumbnail: Fixture.thumbnailPath(3, version: "c1")),
        ])
        server.failure[2] = .init(status: 404, body: Fixture.error("NOT_FOUND", "Thumbnail not found"))
        let model = makeModel(server)

        await model.refresh()
        await model.thumbnailFill?.value

        #expect(server.thumbnailRequests == [1, 2, 3])
        #expect(model.directory.pendingThumbnails.map(\.contact) == [ContactID(rawValue: 2)])
        #expect(model.directory.person(ContactID(rawValue: 3))?.thumbnail.jpeg == Fixture.jpeg(3))

        server.failure[2] = nil
        await model.refresh()
        await model.thumbnailFill?.value

        #expect(server.thumbnailRequests == [1, 2, 3, 2], "the next refresh tries the missing one again")
        #expect(model.directory.person(ContactID(rawValue: 2))?.thumbnail.jpeg == Fixture.jpeg(2))
    }

    @Test func aChangedPictureThatFailsToLoadKeepsShowingTheOldOne() async throws {
        let server = PathServer(contacts: [
            Fixture.contact(1, "Alice", thumbnail: Fixture.thumbnailPath(1, version: "a1")),
        ])
        let model = makeModel(server)
        await model.refresh()
        await model.thumbnailFill?.value

        server.edit(1) { $0["photo_thumbnail"] = .string(Fixture.thumbnailPath(1, version: "a2")) }
        server.failure[1] = .init(status: 404, body: Fixture.error("NOT_FOUND", "Thumbnail not found"))
        await model.refresh()
        await model.thumbnailFill?.value

        let alice = try #require(model.directory.person(ContactID(rawValue: 1)))
        #expect(alice.thumbnail.jpeg == Fixture.jpeg(1))
        #expect(alice.thumbnail.pending?.version == "a2")
    }

    @Test func aRateLimitStopsTheFillKeepsWhatItHasAndPausesAutomaticRefresh() async throws {
        let server = PathServer(contacts: [
            Fixture.contact(1, "Alice", thumbnail: Fixture.thumbnailPath(1, version: "a1")),
            Fixture.contact(2, "Bob", thumbnail: Fixture.thumbnailPath(2, version: "b1")),
            Fixture.contact(3, "Cat", thumbnail: Fixture.thumbnailPath(3, version: "c1")),
        ])
        server.failure[2] = .init(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED", "Too many requests"))
        let model = makeModel(server)

        await model.refresh()
        await model.thumbnailFill?.value

        #expect(server.thumbnailRequests == [1, 2])
        #expect(model.directory.person(ContactID(rawValue: 1))?.thumbnail.jpeg == Fixture.jpeg(1))
        #expect(model.directory.pendingThumbnails.map(\.contact) == [ContactID(rawValue: 2), ContactID(rawValue: 3)])
        #expect(model.refreshError == nil, "the contacts themselves are up to date")
        let sent = server.stub.requests.count
        await model.refreshIfDue()
        #expect(server.stub.requests.count == sent)
    }

    @Test(.timeLimit(.minutes(1))) func signOutStopsTheFillAndWritesNothing() async throws {
        let server = PathServer(contacts: [
            Fixture.contact(1, "Alice", thumbnail: Fixture.thumbnailPath(1, version: "a1")),
            Fixture.contact(2, "Bob", thumbnail: Fixture.thumbnailPath(2, version: "b1")),
        ])
        let folder = Sample.temporaryFolder()
        let model = makeModel(server, folder: folder, pacing: ThumbnailPacing(burst: 1, interval: .seconds(3600)))
        await model.refresh()
        let fill = try #require(model.thumbnailFill)
        for _ in 0..<500 where server.thumbnailRequests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }

        model.signOut()
        await fill.value

        #expect(server.thumbnailRequests == [1])
        #expect(!FileManager.default.fileExists(atPath: SnapshotFile(folder: folder).url.path()))
    }

    @Test func aMeerkat18RefreshMakesNoThumbnailRequests() async throws {
        let server = PathServer(contacts: [
            Fixture.contact(1, "Alice", thumbnail: Fixture.thumbnailDataURL(Fixture.jpeg(1))),
            Fixture.contact(2, "Bob"),
        ])
        let model = makeModel(server)

        await model.refresh()
        await model.thumbnailFill?.value

        #expect(server.thumbnailRequests.isEmpty)
        #expect(model.directory.person(ContactID(rawValue: 1))?.thumbnail == .inline(Fixture.jpeg(1)))
    }

    /// Meerkat's bucket: 500 requests, one back every 600 ms (`rate_limiter.go`).
    @Test func meerkatPacingNeverDrainsTheRateLimit() {
        let pacing = ThumbnailPacing.meerkat
        var tokens = 500.0
        var elapsed = Duration.zero
        for index in 0..<2000 {
            let delay = pacing.delay(before: index)
            elapsed += delay
            tokens = min(500, tokens + Double(delay.components.seconds) / 0.6) - 1
            #expect(tokens >= 400, "request \(index)")
        }
        #expect(elapsed < .seconds(2000), "a 2,000-contact fill still ends within the hour")
    }
}

@MainActor private func makeModel(_ server: PathServer, folder: URL = Sample.temporaryFolder(),
                                  pacing: ThumbnailPacing = .meerkat) -> AppModel {
    AppModel(store: InMemoryCredentialStore(server.stub.credentials), snapshotFolder: folder,
             stubProtocols: [StubProtocol.self], thumbnailPacing: pacing)
}

/// A Meerkat after 1.8.0: one page of contacts, and each thumbnail at its path. A thumbnail answers
/// `picture[id]`, `Fixture.jpeg(id)` by default, or `failure[id]` when set.
private final class PathServer: Sendable {
    private struct State {
        var contacts: [Int: JSONObject]
        var picture: [Int: Data] = [:]
        var failure: [Int: StubServer.Reply] = [:]
        var thumbnailRequests: [Int] = []
    }

    private final class Table: Sendable {
        let state: Mutex<State>
        init(_ state: State) { self.state = Mutex(state) }
    }

    private let table: Table
    let stub: StubServer

    init(contacts: [[String: Any]]) {
        let table = Table(State(contacts: Dictionary(uniqueKeysWithValues: contacts.map {
            ($0["ID"] as! Int, jsonObject($0))
        })))
        self.table = table
        stub = StubServer(contacts: { request in
            let path = request.url?.path() ?? ""
            guard let match = path.wholeMatch(of: /\/api\/v1\/contacts\/(\d+)\/profile_picture/), let id = Int(match.1)
            else {
                let page = table.state.withLock { $0.contacts.sorted { $0.key < $1.key }.map { JSONValue.object($0.value) } }
                return .init(status: 200, body: encode(["contacts": .array(page), "total": .integer(Int64(page.count))]))
            }
            return table.state.withLock { state in
                state.thumbnailRequests.append(id)
                return state.failure[id] ?? .jpeg(state.picture[id] ?? Fixture.jpeg(UInt8(id)))
            }
        })
    }

    var thumbnailRequests: [Int] { table.state.withLock { $0.thumbnailRequests } }

    var picture: [Int: Data] {
        get { table.state.withLock { $0.picture } }
        set { table.state.withLock { $0.picture = newValue } }
    }

    var failure: [Int: StubServer.Reply] {
        get { table.state.withLock { $0.failure } }
        set { table.state.withLock { $0.failure = newValue } }
    }

    func edit(_ id: Int, _ change: (inout JSONObject) -> Void) {
        table.state.withLock { change(&$0.contacts[id]!) }
    }
}
