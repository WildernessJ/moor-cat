import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import MoorCat

/// A picture of `width`×`height` pixels made of equal vertical stripes, left to right, encoded as
/// `type`; `orientation` is the EXIF orientation to store with it.
private func picture(_ width: Int, _ height: Int, stripes: [RGB], type: UTType = .png, orientation: Int? = nil) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let stripe = Double(width) / Double(stripes.count)
    for (index, color) in stripes.enumerated() {
        context.setFillColor(red: color.r, green: color.g, blue: color.b, alpha: 1)
        context.fill(CGRect(x: Double(index) * stripe, y: 0, width: stripe, height: Double(height)))
    }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    let properties = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
    CGImageDestinationAddImage(destination, context.makeImage()!, properties)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private struct RGB: Equatable {
    let r, g, b: Double
    static let red = RGB(r: 1, g: 0, b: 0)
    static let green = RGB(r: 0, g: 1, b: 0)
    static let blue = RGB(r: 0, g: 0, b: 1)

    /// Within JPEG's error of `other`.
    func near(_ other: RGB) -> Bool { abs(r - other.r) < 0.15 && abs(g - other.g) < 0.15 && abs(b - other.b) < 0.15 }
}

/// What a decoder makes of `data`: its type, size, and the colour at a point (from the top left).
private struct Decoded {
    let type: String
    let width: Int
    let height: Int
    private let pixels: [UInt8]

    init(_ data: Data) throws {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        type = CGImageSourceGetType(source) as String? ?? ""
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        width = image.width
        height = image.height
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try #require(context.data)
        pixels = Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }

    func color(x: Int, y: Int) -> RGB {
        let i = (y * width + x) * 4
        return RGB(r: Double(pixels[i]) / 255, g: Double(pixels[i + 1]) / 255, b: Double(pixels[i + 2]) / 255)
    }
}

@Suite struct PhotoPreparationTests {
    @Test func aWidePictureIsCroppedToItsCentredSquare() throws {
        let upload = try #require(PhotoUpload(imageData: picture(600, 200, stripes: [.red, .green, .blue])))

        let photo = try Decoded(upload.photo.data)
        #expect((photo.width, photo.height) == (200, 200))
        for (x, y) in [(2, 2), (197, 2), (2, 197), (197, 197), (100, 100)] {
            #expect(photo.color(x: x, y: y).near(.green), "(\(x), \(y)) is \(photo.color(x: x, y: y))")
        }
    }

    @Test func aSmallPictureIsNeverScaledUp() throws {
        let upload = try #require(PhotoUpload(imageData: picture(100, 60, stripes: [.red])))
        let photo = try Decoded(upload.photo.data)
        #expect((photo.width, photo.height) == (60, 60))
    }

    @Test func aLargePictureIsCappedAt400AndGetsA48Thumbnail() throws {
        let upload = try #require(PhotoUpload(imageData: picture(1200, 1600, stripes: [.red, .green, .blue])))

        let photo = try Decoded(upload.photo.data)
        #expect((photo.width, photo.height) == (400, 400))
        #expect(photo.color(x: 3, y: 200).near(.red), "the left third of the square is the left stripe")
        #expect(photo.color(x: 396, y: 200).near(.blue))
        let thumbnail = try Decoded(upload.thumbnailJPEG)
        #expect((thumbnail.width, thumbnail.height, thumbnail.type) == (48, 48, UTType.jpeg.identifier))
        #expect(thumbnail.color(x: 24, y: 24).near(.green))
    }

    @Test func aPNGBecomesAJPEG() throws {
        let upload = try #require(PhotoUpload(imageData: picture(300, 300, stripes: [.blue])))
        #expect(try Decoded(upload.photo.data).type == UTType.jpeg.identifier)
        #expect(upload.photo.data.starts(with: [0xFF, 0xD8, 0xFF]))
    }

    /// EXIF orientation 6: the stored pixels are shown turned a quarter clockwise, so the left
    /// stripe is on top. Meerkat's decoder ignores the tag, so the app must turn the pixels.
    @Test func aRotatedCameraPictureIsMadeUpright() throws {
        let data = picture(400, 200, stripes: [.red, .blue], type: .jpeg, orientation: 6)
        let upload = try #require(PhotoUpload(imageData: data))

        let photo = try Decoded(upload.photo.data)
        #expect((photo.width, photo.height) == (200, 200))
        for x in [10, 190] {
            #expect(photo.color(x: x, y: 10).near(.red), "top row at \(x)")
            #expect(photo.color(x: x, y: 190).near(.blue), "bottom row at \(x)")
        }
    }

    @Test func bytesThatAreNoPictureAreRefused() {
        #expect(PhotoUpload(imageData: Data("not a picture".utf8)) == nil)
        #expect(PhotoUpload(imageData: Data()) == nil)
    }
}

private let alice = ContactID(rawValue: 3)

private func sample() throws -> PhotoUpload {
    try #require(PhotoUpload(imageData: picture(120, 80, stripes: [.green])))
}

@Suite struct PhotoUploadClientTests {
    @Test func theUploadIsOneMultipartPostOfTheJPEG() async throws {
        let upload = try sample()
        let server = StubServer { _ in
            StubServer.Reply(status: 200, body: Fixture.json(Fixture.contact(3, "Alice", photo: "new_photo.jpg")))
        }

        _ = try await server.client().uploadPhoto(upload, of: alice)

        let request = try #require(server.requests.first)
        #expect(server.requests.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(StubServer.path(request) == "/api/v1/contacts/3/profile_picture")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(StubServer.token)")
        let type = try #require(request.value(forHTTPHeaderField: "Content-Type"))
        let boundary = try #require(type.wholeMatch(of: /multipart\/form-data; boundary=([A-Za-z0-9'()+_,.\/:=?-]{1,70})/)?.1)
        let expected = Data("--\(boundary)\r\n".utf8)
            + Data("Content-Disposition: form-data; name=\"photo\"; filename=\"photo.jpg\"\r\n".utf8)
            + Data("Content-Type: image/jpeg\r\n\r\n".utf8)
            + upload.photo.data
            + Data("\r\n--\(boundary)--\r\n".utf8)
        #expect(request.httpBody == expected)
    }

    @Test func theReplyNamesTheNewPicture() async throws {
        let server = ContactServer(contacts: [Fixture.contact(3, "Alice", photo: "old_photo.jpg")])
        let upload = try sample()

        let ref = try await server.client().uploadPhoto(upload, of: alice)

        #expect(ref == PhotoRef(meerkat: "1_photo.jpg"))
        #expect(server.contact(3)?["photo"] == .string("1_photo.jpg"))
        #expect(server.uploads["1_photo.jpg"] == upload.photo.data)
    }

    @Test(arguments: [
        Fixture.json(Fixture.contact(3, "Alice", photo: "")),
        Fixture.json(["message": "ok"]),
        Data("<html>".utf8),
    ])
    func aReplyWithoutAPictureNameMayHaveLanded(body: Data) async throws {
        let server = StubServer { _ in StubServer.Reply(status: 200, body: body) }
        await #expect(throws: SendFailure.outcomeUnknown(.unexpectedResponse(context: "contacts/3/profile_picture.photo"))) {
            try await server.client().uploadPhoto(sample(), of: alice)
        }
    }

    @Test func aPictureMeerkatCantReadIsRejectedWithItsReason() async throws {
        let reason = "Unsupported or damaged image. Use a JPEG, PNG or HEIC file"
        let server = StubServer { _ in StubServer.Reply(status: 400, body: Fixture.error("VALIDATION_ERROR", reason)) }
        await #expect(throws: SendFailure.rejected(message: reason)) {
            try await server.client().uploadPhoto(sample(), of: alice)
        }
    }

    @Test func aDeletedContactIsGone() async throws {
        let server = ContactServer(contacts: [Fixture.contact(4, "Bob")])
        await #expect(throws: SendFailure.gone) {
            try await server.client().uploadPhoto(sample(), of: alice)
        }
    }

    @Test func aRequestThatNeverLeftWasNotSaved() async throws {
        let server = StubServer { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: SendFailure.notSaved(.unreachable(.notConnectedToInternet))) {
            try await server.client().uploadPhoto(sample(), of: alice)
        }
    }
}

@MainActor private func signedIn(_ server: ContactServer, folder: URL = Sample.temporaryFolder()) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: folder,
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

/// Waits for a request the stub is holding.
@MainActor private func arrival(_ server: ContactServer, _ matches: (URLRequest) -> Bool) async throws {
    for _ in 0..<500 where !server.requests.contains(where: matches) {
        try await Task.sleep(for: .milliseconds(10))
    }
    let arrived = server.requests.contains(where: matches)
    try #require(arrived)
}

private func isUpload(_ request: URLRequest) -> Bool {
    request.httpMethod == "POST" && StubServer.path(request).hasSuffix("/profile_picture")
}

@Suite @MainActor struct PhotoUploaderTests {
    private let picked = picture(900, 600, stripes: [.red, .green, .blue])

    @Test func anUploadShowsOnTheContactAndInTheSavedFileWithoutADownload() async throws {
        let server = ContactServer(contacts: [Fixture.contact(3, "Alice", photo: "old_photo.jpg")])
        let folder = Sample.temporaryFolder()
        let model = await signedIn(server, folder: folder)
        let uploader = try #require(model.photoUploader(for: alice))
        let expected = try #require(PhotoUpload(imageData: picked))

        await uploader.upload { [picked] in picked }

        #expect(uploader.phase == .idle)
        #expect(server.uploads["1_photo.jpg"] == expected.photo.data)
        let person = try #require(model.directory.person(alice))
        #expect(person.photo == PhotoRef(meerkat: "1_photo.jpg"))
        #expect(person.thumbnailJPEG == expected.thumbnailJPEG)
        let saved = await SnapshotFile(folder: folder).load(key: SnapshotKey(server.credentials))
        #expect(saved?.directory.person(alice)?.photo == PhotoRef(meerkat: "1_photo.jpg"))
        #expect(saved?.directory.person(alice)?.thumbnailJPEG == expected.thumbnailJPEG)
        #expect(await model.fullPhoto(for: person) == expected.photo)
        #expect(!server.requests.contains { $0.httpMethod == "GET" && StubServer.path($0).hasSuffix("/profile_picture") })
    }

    @Test func tryAgainAfterAnUnknownOutcomeSendsTheSamePictureAgain() async throws {
        let firstUpload = Mutex(true)
        let server = ContactServer(contacts: [Fixture.contact(3, "Alice")]) { request, meerkat in
            let reply = try meerkat(request)
            let first = isUpload(request) && firstUpload.withLock { first in
                defer { first = false }
                return first
            }
            if first { throw URLError(.networkConnectionLost) }
            return reply
        }
        let model = await signedIn(server)
        let uploader = try #require(model.photoUploader(for: alice))
        let expected = try #require(PhotoUpload(imageData: picked))

        await uploader.upload { [picked] in picked }

        #expect(uploader.phase == .failed(.upload(.outcomeUnknown(.unreachable(.networkConnectionLost))), retry: expected))
        #expect(model.directory.person(alice)?.photo == nil, "the page waits for an answer")

        await uploader.retry(expected)

        #expect(uploader.phase == .idle)
        #expect(server.uploads == ["1_photo.jpg": expected.photo.data, "2_photo.jpg": expected.photo.data])
        #expect(model.directory.person(alice)?.photo == PhotoRef(meerkat: "2_photo.jpg"))
    }

    @Test(arguments: [false, true])
    func aPickMoorCatCantReadSendsNothing(throwing: Bool) async throws {
        let server = ContactServer(contacts: [Fixture.contact(3, "Alice")])
        let model = await signedIn(server)
        let uploader = try #require(model.photoUploader(for: alice))

        await uploader.upload {
            if throwing { throw CocoaError(.fileReadCorruptFile) }
            return Data("not a picture".utf8)
        }

        #expect(uploader.phase == .failed(.unreadable, retry: nil))
        #expect(server.writes.isEmpty)
    }

    @Test func aRefusedPictureOffersNoTryAgain() async throws {
        let reason = "File too large. Maximum size is 10MB"
        let server = ContactServer(contacts: [Fixture.contact(3, "Alice")]) { request, meerkat in
            if isUpload(request) { return .init(status: 400, body: Fixture.error("VALIDATION_ERROR", reason)) }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        let uploader = try #require(model.photoUploader(for: alice))

        await uploader.upload { [picked] in picked }

        #expect(uploader.phase == .failed(.upload(.rejected(message: reason)), retry: nil))
        uploader.dismiss()
        #expect(uploader.phase == .idle)
    }

    @Test func aContactDeletedOnTheServerIsGone() async throws {
        let server = ContactServer(contacts: [Fixture.contact(3, "Alice")])
        let model = await signedIn(server)
        let uploader = try #require(model.photoUploader(for: alice))
        server.remove(3)

        await uploader.upload { [picked] in picked }

        #expect(uploader.phase == .failed(.upload(.gone), retry: nil))
    }

    @Test func anUploadThatFinishesAfterSignOutChangesNoOtherAccount() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = ContactServer(contacts: [Fixture.contact(3, "Alice")]) { request, meerkat in
            if isUpload(request) { release.wait() }
            return try meerkat(request)
        }
        let other = ContactServer(contacts: [Fixture.contact(3, "Alice")])
        let model = await signedIn(server)
        let uploader = try #require(model.photoUploader(for: alice))
        let upload = Task { [picked] in await uploader.upload { picked } }
        try await arrival(server, isUpload)

        model.signOut()
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        await model.refresh()
        release.signal()
        await upload.value

        #expect(uploader.phase == .idle)
        #expect(server.contact(3)?["photo"] == .string("1_photo.jpg"))
        let person = try #require(model.directory.person(alice))
        #expect(person.photo == nil, "the other account's Alice keeps no photo")
        #expect(await model.fullPhoto(for: person) == nil)
    }

    @Test func onlyAContactTheSignedInSnapshotHoldsCanChange() async throws {
        let signedOut = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                                 stubProtocols: [StubProtocol.self])
        #expect(signedOut.photoUploader(for: alice) == nil)
        let model = await signedIn(ContactServer(contacts: [Fixture.contact(3, "Alice")]))
        #expect(model.photoUploader(for: alice) != nil)
        #expect(model.photoUploader(for: ContactID(rawValue: 99)) == nil)
    }
}
