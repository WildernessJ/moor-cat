import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let alice = ContactID(rawValue: 3)
private let blue = picture(300, 200, stripes: [.blue])
private let green = picture(200, 300, stripes: [.green])

private func ref(_ name: String) -> PhotoRef { PhotoRef(meerkat: name)! }

private func note(image: String = "") -> [String: Any] {
    Fixture.note(7, owner: 3, date: "2026-11-02T00:00:00Z", content: "Old").merging(["image": image]) { $1 }
}

@MainActor private func signedIn(_ stub: StubServer, folder: URL = Sample.temporaryFolder()) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(stub.credentials), snapshotFolder: folder,
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@MainActor private func openNote(in model: AppModel) async throws -> RecordEditor<NoteResource> {
    let editor = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
    await editor.open()
    return editor
}

@MainActor private func alicesNote(in model: AppModel) -> Note? {
    model.directory.person(alice)?.details.notes.notes.first
}

/// The writes, such as `POST /notes/7/image`.
private func writes(_ stub: StubServer) -> [String] {
    stub.requests.filter { $0.httpMethod != "GET" }
        .map { "\($0.httpMethod ?? "") \(StubServer.path($0).replacingOccurrences(of: "/api/v1", with: ""))" }
}

private func isImageWrite(_ request: URLRequest) -> Bool {
    request.httpMethod != "GET" && StubServer.path(request).hasSuffix("/image")
}

@Suite struct ItemImageClientTests {
    @Test func theUploadIsOneMultipartPostAndTheReplyNamesTheImage() async throws {
        let server = NoteServer(notes: [note()], contacts: [3], release: .v2)
        let jpeg = try #require(PhotoJPEG(itemImage: blue))

        let uploaded = try await server.client().uploadImage(jpeg, of: .note(7))

        #expect(uploaded == ref("1_image.jpg"))
        #expect(writes(server.stub) == ["POST /notes/7/image"])
        #expect(server.images == ["1_image.jpg": jpeg.data])
        #expect(try await server.client().photo(.item(.note(7), uploaded)) == jpeg)
    }

    @Test func aReplyWithNoImageNameMayHaveLanded() async throws {
        let server = StubServer { _ in .init(status: 200, body: Fixture.json(["image": ""])) }
        await #expect(throws: SendFailure.outcomeUnknown(.unexpectedResponse(context: "activities/4/image.image"))) {
            try await server.client().uploadImage(PhotoJPEG(Fixture.jpeg())!, of: .activity(4))
        }
    }

    @Test func removingAnImageThatIsGoneIsASuccess() async throws {
        let server = NoteServer(notes: [note(image: "0_image.jpg")], contacts: [3], release: .v2)
        try await server.client().removeImage(of: .note(7))
        #expect(server.note(7)?["image"] == .string(""))
        try await server.client().removeImage(of: .note(7))
        try await server.client().removeImage(of: .note(99))
    }
}

@Suite @MainActor struct ItemImageEditorTests {
    @Test func aNewNoteIsSavedWithItsPhoto() async throws {
        let server = NoteServer(notes: [], contacts: [3], release: .v2)
        let folder = Sample.temporaryFolder()
        let model = await signedIn(server.stub, folder: folder)
        let editor = try #require(model.editor(EditTarget<NoteResource>.new(in: .journal)))
        await editor.pickImage { blue }
        #expect(!editor.canSave, "a photo alone is no note")
        editor.draft.content = "Boat"
        let jpeg = try #require(PhotoJPEG(itemImage: blue))
        #expect(editor.shownImage == .picked(jpeg))
        #expect(writes(server.stub).isEmpty, "nothing is sent before Save")

        await editor.save()

        #expect(editor.phase == .finished)
        #expect(writes(server.stub) == ["POST /notes", "POST /notes/101/image"])
        let saved = try #require(model.snapshot?.journal.notes.first)
        #expect(saved.content == "Boat")
        #expect(saved.image == ref("1_image.jpg"))
        #expect(await model.photo(for: try #require(saved.photoKey)) == jpeg)
        #expect(!server.requests.contains { $0.httpMethod == "GET" && StubServer.path($0).hasSuffix("/image") })
        let file = await SnapshotFile(folder: folder).load(key: SnapshotKey(server.credentials))
        #expect(file?.journal.notes == [saved])
    }

    @Test func aNewPhotoAloneSendsNoPutAndTheOldFileLeavesThePhone() async throws {
        let server = NoteServer(notes: [note(image: "0_image.jpg")], contacts: [3], release: .v2)
        let folder = Sample.temporaryFolder()
        let model = await signedIn(server.stub, folder: folder)
        _ = await model.photo(for: .item(.note(7), ref("0_image.jpg")))
        let oldFiles = savedFiles(folder)
        #expect(oldFiles.count == 1)
        let editor = try await openNote(in: model)
        #expect(editor.shownImage == .saved(.item(.note(7), ref("0_image.jpg"))))
        #expect(!editor.hasChanges)

        await editor.pickImage { blue }
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(writes(server.stub) == ["POST /notes/7/image"])
        #expect(alicesNote(in: model)?.image == ref("1_image.jpg"))
        #expect(savedFiles(folder).count == 1)
        #expect(Set(savedFiles(folder)).isDisjoint(with: oldFiles))
    }

    @Test func anActivityGetsAPhotoWithItsOtherChanges() async throws {
        let server = ActivityServer(activities: [
            Fixture.activity(5, title: "Walk", date: "2026-11-02T00:00:00Z").merging(["participants": [3]]) { $1 },
        ], contacts: [3: "Alice"], release: .v2)
        let model = await signedIn(server.stub)
        let editor = try #require(model.editor(EditTarget<ActivityResource>.existing(5)))
        await editor.open()
        editor.draft.title = "Long walk"
        await editor.pickImage { green }

        await editor.save()

        #expect(writes(server.stub) == ["PUT /activities/5", "POST /activities/5/image"])
        let activity = try #require(model.directory.page(for: alice)?.activities.first?.activity)
        #expect(activity.title == "Long walk")
        #expect(activity.image == ref("1_image.jpg"))
        #expect(activity.participants == [alice])
    }

    @Test func aTextEditKeepsTheImage() async throws {
        let server = NoteServer(notes: [note(image: "0_image.jpg")], contacts: [3], release: .v2)
        let model = await signedIn(server.stub)
        let editor = try await openNote(in: model)
        editor.draft.content = "New"
        await editor.save()
        #expect(alicesNote(in: model)?.content == "New")
        #expect(alicesNote(in: model)?.image == ref("0_image.jpg"))
        #expect(writes(server.stub) == ["PUT /notes/7"])
    }

    /// The upload fails before or after it reaches Meerkat. The note is saved either way, so Try Again
    /// sends only the photo.
    @Test(arguments: [false, true])
    func tryAgainAfterAFailedPhotoPostsTheNoteOnce(landed: Bool) async throws {
        let down = Mutex(true)
        let server = NoteServer(notes: [], contacts: [3], release: .v2) { request, meerkat in
            guard isImageWrite(request), down.withLock({ $0 }) else { return try meerkat(request) }
            guard landed else { throw URLError(.notConnectedToInternet) }
            _ = try meerkat(request)
            throw URLError(.networkConnectionLost)
        }
        let model = await signedIn(server.stub)
        let editor = try #require(model.editor(EditTarget<NoteResource>.new(in: .contact(alice))))
        editor.draft.content = "Boat"
        await editor.pickImage { blue }

        await editor.save()

        let alert: EditorAlert = landed ? .outcomeUnknown(.unreachable(.networkConnectionLost), .sendImage)
            : .failed(.unreachable(.notConnectedToInternet), .sendImage)
        #expect(editor.alert == alert)
        #expect(alert.title(noun: "note") == (landed ? "Photo Maybe Not Saved" : "Photo Not Saved"))
        #expect(alert.message(noun: "note", isNew: editor.isNew).hasPrefix("The note was saved"))
        #expect(editor.phase == .editing)
        #expect(!editor.isNew)
        #expect(editor.draft.content == "Boat")
        #expect(editor.canSave, "the photo still waits for Save")
        #expect(alicesNote(in: model)?.content == "Boat")
        #expect(alicesNote(in: model)?.image == nil)

        down.withLock { $0 = false }
        await editor.retry(.sendImage)

        #expect(editor.phase == .finished)
        #expect(writes(server.stub) == ["POST /contacts/3/notes", "POST /notes/101/image", "POST /notes/101/image"])
        #expect(alicesNote(in: model)?.image == ref(landed ? "2_image.jpg" : "1_image.jpg"))
    }

    /// After a failed photo the form edits the saved note, so a change of its text is a PUT.
    @Test func textChangedAfterAFailedPhotoIsAnUpdate() async throws {
        let down = Mutex(true)
        let server = NoteServer(notes: [], contacts: [3], release: .v2) { request, meerkat in
            if isImageWrite(request), down.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let model = await signedIn(server.stub)
        let editor = try #require(model.editor(EditTarget<NoteResource>.new(in: .contact(alice))))
        editor.draft.content = "Boat"
        await editor.pickImage { blue }
        await editor.save()

        down.withLock { $0 = false }
        editor.draft.content = "Red boat"
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(writes(server.stub) == ["POST /contacts/3/notes", "POST /notes/101/image", "PUT /notes/101",
                                        "POST /notes/101/image"])
        #expect(alicesNote(in: model)?.content == "Red boat")
        #expect(alicesNote(in: model)?.image == ref("1_image.jpg"))
    }

    @Test func aRefusedPhotoOffersNoTryAgain() async throws {
        let server = NoteServer(notes: [note()], contacts: [3], release: .v2) { request, meerkat in
            isImageWrite(request) ? .init(status: 400, body: Fixture.error("VALIDATION_ERROR", "File too large"))
                : try meerkat(request)
        }
        let editor = try await openNote(in: await signedIn(server.stub))
        await editor.pickImage { blue }
        await editor.save()
        #expect(editor.alert == .rejected("File too large", .sendImage))
        #expect(editor.alert?.message(noun: "note", isNew: false)
            == "The note was saved, but the server refused the change of its photo: File too large")
    }

    /// `gone`: someone else removed the image after the form opened.
    @Test(arguments: [false, true])
    func removePhotoTakesItOffTheServerAndThePhone(gone: Bool) async throws {
        let server = NoteServer(notes: [note(image: "0_image.jpg")], contacts: [3], release: .v2)
        let folder = Sample.temporaryFolder()
        let model = await signedIn(server.stub, folder: folder)
        _ = await model.photo(for: .item(.note(7), ref("0_image.jpg")))
        let editor = try await openNote(in: model)
        if gone { server.edit(7) { $0["image"] = .string("") } }

        editor.removeImage()
        #expect(editor.shownImage == nil)
        #expect(editor.canSave)
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(writes(server.stub) == ["DELETE /notes/7/image"])
        #expect(server.note(7)?["image"] == .string(""))
        #expect(alicesNote(in: model)?.content == "Old")
        #expect(alicesNote(in: model)?.image == nil)
        #expect(savedFiles(folder).isEmpty)
    }

    @Test func removeDropsAPickedPhotoBeforeTheSavedOne() async throws {
        let server = NoteServer(notes: [note(image: "0_image.jpg")], contacts: [3], release: .v2)
        let editor = try await openNote(in: await signedIn(server.stub))
        let saved = EditorImage.saved(.item(.note(7), ref("0_image.jpg")))
        await editor.pickImage { blue }

        editor.removeImage()
        #expect(editor.shownImage == saved)
        #expect(!editor.hasChanges)

        editor.removeImage()
        #expect(editor.imageChange == .remove)
        editor.removeImage()
        #expect(editor.imageChange == .remove, "there is nothing left to remove")

        await editor.pickImage { blue }
        editor.removeImage()
        #expect(editor.shownImage == saved)
    }

    @Test(arguments: [false, true])
    func anUnreadablePickChangesNothing(throwing: Bool) async throws {
        let server = NoteServer(notes: [note()], contacts: [3], release: .v2)
        let editor = try await openNote(in: await signedIn(server.stub))
        await editor.pickImage {
            if throwing { throw CocoaError(.fileReadCorruptFile) }
            return Data("not a picture".utf8)
        }
        #expect(editor.alert == .unreadableImage)
        #expect(editor.imageChange == nil)
        #expect(!editor.isPreparingImage)
        #expect(!editor.hasChanges)
    }

    @Test func saveWaitsForAPickThatStillLoads() async throws {
        let server = NoteServer(notes: [note()], contacts: [3], release: .v2)
        let editor = try await openNote(in: await signedIn(server.stub))
        editor.draft.content = "New"
        let (picture, arrive) = AsyncStream.makeStream(of: Data.self)
        let pick = Task { await editor.pickImage { await picture.first { _ in true } } }
        for _ in 0..<500 where !editor.isPreparingImage { try await Task.sleep(for: .milliseconds(10)) }
        #expect(editor.isPreparingImage)
        #expect(!editor.canSave)

        arrive.yield(blue)
        await pick.value

        #expect(editor.canSave)
    }

    @Test func reloadAfterAConflictDropsThePickedPhoto() async throws {
        let server = NoteServer(notes: [note()], contacts: [3], release: .v2)
        let editor = try await openNote(in: await signedIn(server.stub))
        server.edit(7) { $0["content"] = .string("Theirs") }
        editor.draft.content = "Mine"
        await editor.pickImage { blue }

        await editor.save()
        #expect(editor.alert == .changed)
        #expect(editor.imageChange != nil)
        #expect(writes(server.stub).isEmpty, "no photo goes to a note that was not saved")

        editor.reload()
        #expect(editor.imageChange == nil)
        #expect(!editor.hasChanges)
    }

    @Test func aNoteDeletedBeforeThePhotoArrivesIsGone() async throws {
        let server = NoteServer(notes: [note()], contacts: [3], release: .v2) { request, meerkat in
            isImageWrite(request) ? .init(status: 404, body: Fixture.error("NOT_FOUND", "Note not found"))
                : try meerkat(request)
        }
        let model = await signedIn(server.stub)
        let editor = try await openNote(in: model)
        await editor.pickImage { blue }
        await editor.save()
        #expect(editor.alert == .gone)
        #expect(alicesNote(in: model) == nil)
    }

    @Test func aDeletedNotesPhotoLeavesThePhone() async throws {
        let server = NoteServer(notes: [note(image: "0_image.jpg")], contacts: [3], release: .v2)
        let folder = Sample.temporaryFolder()
        let model = await signedIn(server.stub, folder: folder)
        _ = await model.photo(for: .item(.note(7), ref("0_image.jpg")))
        #expect(savedFiles(folder).count == 1)
        let editor = try await openNote(in: model)
        await editor.delete()
        #expect(editor.phase == .finished)
        #expect(savedFiles(folder).isEmpty)
    }

    @Test func anUploadThatFinishesAfterSignOutLeavesNothingOnThePhone() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = NoteServer(notes: [note()], contacts: [3], release: .v2) { request, meerkat in
            if isImageWrite(request) { release.wait() }
            return try meerkat(request)
        }
        let other = NoteServer(notes: [note()], contacts: [3], release: .v2)
        let folder = Sample.temporaryFolder()
        let model = await signedIn(server.stub, folder: folder)
        let editor = try await openNote(in: model)
        await editor.pickImage { blue }
        let save = Task { await editor.save() }
        for _ in 0..<500 where !server.requests.contains(where: isImageWrite) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let arrived = server.requests.contains(where: isImageWrite)
        try #require(arrived)

        model.signOut()
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        await model.refresh()
        release.signal()
        await save.value

        #expect(editor.phase == .finished)
        #expect(server.note(7)?["image"] == .string("1_image.jpg"))
        #expect(alicesNote(in: model)?.content == "Old")
        #expect(alicesNote(in: model)?.image == nil, "the other account's note keeps no photo")
        #expect(savedFiles(folder).isEmpty)
    }
}
