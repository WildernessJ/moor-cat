import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import MoorCat

@Suite struct PhotoStoreTests {
    private let alice = key(1, "a1_photo.jpg")

    @Test func secondRequestIsServedFromDisk() async {
        let server = StubServer { _ in .jpeg(Fixture.jpeg(1)) }
        let store = makeStore(server.credentials, folder: Sample.temporaryFolder())

        #expect(await store.photo(for: alice)?.data == Fixture.jpeg(1))
        #expect(await store.photo(for: alice)?.data == Fixture.jpeg(1))
        #expect(server.requests.count == 1)
        #expect(server.requests.first?.url?.path() == "/api/v1/contacts/1/profile_picture")
    }

    @Test func concurrentRequestsShareOneDownload() async {
        let server = StubServer { _ in
            Thread.sleep(forTimeInterval: 0.3)
            return .jpeg(Fixture.jpeg(1))
        }
        let store = makeStore(server.credentials, folder: Sample.temporaryFolder())

        async let first = store.photo(for: alice)
        async let second = store.photo(for: alice)
        let photos = await [first, second]

        #expect(photos.map { $0?.data } == [Fixture.jpeg(1), Fixture.jpeg(1)])
        #expect(server.requests.count == 1)
    }

    @Test func savedPhotoShowsOffline() async {
        let offline = Mutex(false)
        let server = StubServer { _ in
            if offline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return .jpeg(Fixture.jpeg(1))
        }
        let folder = Sample.temporaryFolder()
        _ = await makeStore(server.credentials, folder: folder).photo(for: alice)

        offline.withLock { $0 = true }
        let relaunched = makeStore(server.credentials, folder: folder)

        #expect(await relaunched.photo(for: alice)?.data == Fixture.jpeg(1))
        #expect(server.requests.count == 1)
    }

    @Test func anItemsImageComesFromItsOwnEndpointAndThenFromDisk() async {
        let server = StubServer { request in
            .jpeg(Fixture.jpeg(StubServer.path(request).contains("/notes/") ? 1 : 2))
        }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)
        let ref = PhotoRef(meerkat: "x_image.jpg")!
        let (note, activity) = (PhotoKey.item(.note(7), ref), PhotoKey.item(.activity(7), ref))

        for _ in 0..<2 {
            #expect(await store.photo(for: note)?.data == Fixture.jpeg(1))
            #expect(await store.photo(for: activity)?.data == Fixture.jpeg(2))
        }

        #expect(server.requests.map(StubServer.path) == ["/api/v1/notes/7/image", "/api/v1/activities/7/image"])
        store.forget([note])
        #expect(savedFiles(folder).count == 1)
        #expect(await store.photo(for: activity)?.data == Fixture.jpeg(2))
        #expect(server.requests.count == 2, "the activity's image came from disk")
    }

    /// The photos that an earlier version saved keep their names, and records with equal ids and
    /// picture names keep their own files.
    @Test func aContactsFileNameIsTheOneOfEarlierVersionsAndItemsHaveTheirOwn() async {
        let server = StubServer { _ in .jpeg(Fixture.jpeg(1)) }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)
        let nameKey = server.credentials.derivedKey(info: "moorcat.photos.name.v1")
        let code = HMAC<SHA256>.authenticationCode(for: Data("7:x.jpg".utf8), using: nameKey)
        let contactFile = code.prefix(16).map { String(format: "%02x", $0) }.joined() + ".sealed"
        let ref = PhotoRef(meerkat: "x.jpg")!

        store.save(PhotoJPEG(Fixture.jpeg(1))!, as: key(7, "x.jpg"))
        #expect(savedFiles(folder) == [contactFile])
        store.save(PhotoJPEG(Fixture.jpeg(2))!, as: .item(.note(7), ref))
        store.save(PhotoJPEG(Fixture.jpeg(3))!, as: .item(.activity(7), ref))

        #expect(savedFiles(folder).count == 3)
        #expect(await store.photo(for: key(7, "x.jpg"))?.data == Fixture.jpeg(1))
        #expect(await store.photo(for: .item(.note(7), ref))?.data == Fixture.jpeg(2))
        #expect(await store.photo(for: .item(.activity(7), ref))?.data == Fixture.jpeg(3))
        #expect(server.requests.isEmpty)
    }

    @Test(arguments: PhotoFailure.allCases)
    func serverErrorsReturnNilAndCacheNothing(_ failure: PhotoFailure) async {
        let server = StubServer { _ in try failure.reply() }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)

        #expect(await store.photo(for: alice) == nil)
        #expect(await store.photo(for: alice) == nil)
        #expect(server.requests.count == 2, "a failure is not remembered")
        #expect(savedFiles(folder).isEmpty)
    }

    @Test func changedPhotoRefDownloadsAgain() async {
        let calls = Counter()
        let server = StubServer { _ in .jpeg(Fixture.jpeg(UInt8(calls.next()))) }
        let store = makeStore(server.credentials, folder: Sample.temporaryFolder())

        #expect(await store.photo(for: alice)?.data == Fixture.jpeg(1))
        #expect(await store.photo(for: key(1, "a2_photo.jpg"))?.data == Fixture.jpeg(2))
        #expect(server.requests.count == 2)
    }

    @Test func forgetRemovesOnlyThosePhotos() async {
        let server = StubServer { request in .jpeg(Fixture.jpeg(contactID(request))) }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)
        let bob = key(2, "b1_photo.jpg")
        for photo in [alice, bob] { _ = await store.photo(for: photo) }
        #expect(savedFiles(folder).count == 2)

        store.forget([alice, key(3, "c1_photo.jpg")])

        #expect(savedFiles(folder).count == 1)
        #expect(await store.photo(for: bob)?.data == Fixture.jpeg(2))
        #expect(server.requests.count == 2, "Bob's photo came from disk")
    }

    @Test func retainRemovesStaleAndUnknownFiles() async throws {
        let server = StubServer { request in .jpeg(Fixture.jpeg(contactID(request))) }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)
        let bob = key(2, "b1_photo.jpg")
        let carol = key(3, "c1_photo.jpg")
        for photo in [alice, bob, carol] { _ = await store.photo(for: photo) }
        try Data("left behind".utf8).write(to: PhotoStore.folder(in: folder).appending(path: "notes.txt"))
        #expect(savedFiles(folder).count == 4)

        let refreshed: Set = [key(1, "a2_photo.jpg"), carol]
        await store.retain(refreshed)
        let kept = savedFiles(folder)
        await store.retain(refreshed)

        #expect(kept.count == 1)
        #expect(savedFiles(folder) == kept, "a second retain changes nothing")
        #expect(await store.photo(for: carol)?.data == Fixture.jpeg(3))
        #expect(server.requests.count == 3, "Carol's photo came from disk")
        _ = await store.photo(for: alice)
        #expect(server.requests.count == 4, "Alice's old photo was removed")
    }

    @Test(arguments: [true, false])
    func anotherAccountCannotReadOrMatchFiles(sameServer: Bool) async {
        let first = StubServer { _ in .jpeg(Fixture.jpeg(1)) }
        let second = sameServer ? first : StubServer { _ in .jpeg(Fixture.jpeg(2)) }
        let other = sameServer
            ? Credentials(server: first.credentials.server, token: APIToken(userInput: "meerkat_ANOTHERTOKEN42")!)
            : second.credentials
        let folder = Sample.temporaryFolder()
        _ = await makeStore(first.credentials, folder: folder).photo(for: alice)
        let firstFiles = savedFiles(folder)
        let requestsBefore = second.requests.count

        let otherStore = makeStore(other, folder: folder)
        _ = await otherStore.photo(for: alice)
        #expect(second.requests.count == requestsBefore + 1, "the other account downloaded its own copy")

        await otherStore.retain([alice])
        #expect(savedFiles(folder).count == 1)
        #expect(Set(savedFiles(folder)).isDisjoint(with: firstFiles), "the first account's file was removed")
    }

    @Test func damagedFileIsRemovedAndRefetched() async throws {
        let server = StubServer { _ in .jpeg(Fixture.jpeg(1)) }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)
        _ = await store.photo(for: alice)
        let url = PhotoStore.folder(in: folder).appending(path: try #require(savedFiles(folder).first))
        var data = try Data(contentsOf: url)
        data[data.count / 2] ^= 0x01
        try data.write(to: url)

        #expect(await store.photo(for: alice)?.data == Fixture.jpeg(1))
        #expect(server.requests.count == 2)
        #expect(await store.photo(for: alice)?.data == Fixture.jpeg(1))
        #expect(server.requests.count == 2, "the refetched photo was saved again")
    }

    @Test func fileRenamedOntoAnotherSlotFailsToOpen() async throws {
        let server = StubServer { request in .jpeg(Fixture.jpeg(contactID(request))) }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)
        let bob = key(2, "b1_photo.jpg")
        _ = await store.photo(for: alice)
        let aliceFile = try #require(savedFiles(folder).first)
        _ = await store.photo(for: bob)
        let bobFile = try #require(savedFiles(folder).first { $0 != aliceFile })
        let photos = PhotoStore.folder(in: folder)
        try FileManager.default.removeItem(at: photos.appending(path: bobFile))
        try FileManager.default.copyItem(at: photos.appending(path: aliceFile), to: photos.appending(path: bobFile))

        #expect(await store.photo(for: bob)?.data == Fixture.jpeg(2))
        #expect(server.requests.count == 3)
    }

    @Test func fileNamesRevealNothing() async throws {
        let server = StubServer { _ in .jpeg(Fixture.jpeg(9)) }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)
        // Ten digits: a short id can turn up in a random hex name by chance.
        _ = await store.photo(for: key(4_242_424_242, "secretname_photo.jpg"))

        let name = try #require(savedFiles(folder).first)
        #expect(name.wholeMatch(of: /[0-9a-f]{32}\.sealed/) != nil, "\(name)")
        for revealing in ["4242424242", "secretname", server.host] {
            #expect(!name.contains(revealing))
        }
        let contents = try Data(contentsOf: PhotoStore.folder(in: folder).appending(path: name))
        #expect(contents.range(of: Fixture.jpeg(9)) == nil, "the file holds no plain JPEG")
    }

    @Test func noWriteAfterClose() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = StubServer { _ in
            _ = release.wait(timeout: .now() + 5)
            return .jpeg(Fixture.jpeg(1))
        }
        let folder = Sample.temporaryFolder()
        let store = makeStore(server.credentials, folder: folder)

        async let photo = store.photo(for: alice)
        for _ in 0..<500 where server.requests.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        store.close()
        release.signal()

        #expect(await photo == nil)
        #expect(server.requests.count == 1)
        #expect(savedFiles(folder).isEmpty)
    }

    @Test func closedStoreSendsNoRequest() async {
        let server = StubServer { _ in .jpeg(Fixture.jpeg(1)) }
        let store = makeStore(server.credentials, folder: Sample.temporaryFolder())

        store.close()
        store.close()

        #expect(await store.photo(for: alice) == nil)
        #expect(server.requests.isEmpty)
    }

    @Test func closedStoreLeavesTheNextAccountsFilesAlone() async {
        let server = StubServer { _ in .jpeg(Fixture.jpeg(1)) }
        let folder = Sample.temporaryFolder()
        let old = makeStore(Sample.otherToken, folder: folder)
        old.close()
        _ = await makeStore(server.credentials, folder: folder).photo(for: alice)

        await old.retain([])

        #expect(savedFiles(folder).count == 1)
    }
}

enum PhotoFailure: CaseIterable, Sendable {
    case notFound, rateLimited, tokenRejected, offline, notJPEG

    func reply() throws -> StubServer.Reply {
        switch self {
        case .notFound: .init(status: 404, body: Fixture.error("NOT_FOUND", "Photo not found"))
        case .rateLimited: .init(status: 429, body: Fixture.error("RATE_LIMIT_EXCEEDED"))
        case .tokenRejected: .init(status: 401, body: Fixture.error("TOKEN_INVALID"))
        case .offline: throw URLError(.notConnectedToInternet)
        case .notJPEG: .jpeg(Data("<html>Sign in</html>".utf8))
        }
    }
}

private func key(_ id: UInt, _ name: String) -> PhotoKey {
    .contact(ContactID(rawValue: id), PhotoRef(meerkat: name)!)
}

func makeStore(_ credentials: Credentials, folder: URL) -> PhotoStore {
    PhotoStore(snapshotFolder: folder, credentials: credentials,
               client: MeerkatClient(credentials: credentials, stubProtocols: [StubProtocol.self]))
}

/// File names in the store's folder, sorted.
func savedFiles(_ snapshotFolder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: PhotoStore.folder(in: snapshotFolder).path())) ?? [])
        .sorted()
}

/// The contact id in a `contacts/:id/profile_picture` request, as a byte to tag its photo.
private func contactID(_ request: URLRequest) -> UInt8 {
    let parts = request.url?.pathComponents ?? []
    return parts.firstIndex(of: "contacts").flatMap { UInt8(parts[$0 + 1]) } ?? 0
}
