import Foundation
import Synchronization
import Testing
@testable import MoorCat

private let alice = ContactID(rawValue: 3)

private func contactNote(_ content: String = "Old") -> [String: Any] {
    Fixture.note(7, owner: 3, date: "2026-11-02T00:00:00Z", content: content)
}

@MainActor private func signedIn(_ server: NoteServer, folder: URL = Sample.temporaryFolder()) async -> AppModel {
    let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: folder,
                         stubProtocols: [StubProtocol.self])
    await model.refresh()
    return model
}

@MainActor private func notes(of id: ContactID, in model: AppModel) -> [String] {
    model.directory.page(for: id)?.person.details.notes.notes.map(\.content) ?? []
}

/// Waits for a request the stub is holding.
@MainActor private func arrival(_ server: NoteServer, _ matches: (URLRequest) -> Bool) async throws {
    for _ in 0..<500 where !server.requests.contains(where: matches) {
        try await Task.sleep(for: .milliseconds(10))
    }
    let arrived = server.requests.contains(where: matches)
    try #require(arrived)
}

@Suite @MainActor struct RecordEditorTests {
    @Test func savedEditShowsOnTheContactAndInTheSavedFile() async throws {
        let server = NoteServer(notes: [contactNote()], contacts: [3])
        let folder = Sample.temporaryFolder()
        let model = await signedIn(server, folder: folder)
        let editor = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        #expect(editor.phase == .opening)

        await editor.open()
        #expect(editor.draft.content == "Old")
        editor.draft.content = "New"
        await editor.save()

        #expect(editor.phase == .finished)
        #expect(notes(of: alice, in: model) == ["New"])
        let saved = await SnapshotFile(folder: folder).load(key: SnapshotKey(server.credentials))
        #expect(saved?.directory.page(for: alice)?.person.details.notes.notes.map(\.content) == ["New"])
    }

    @Test func createdJournalNoteShowsAndDeleteRemovesIt() async throws {
        let server = NoteServer(notes: [], contacts: [3])
        let model = await signedIn(server)
        let composer = try #require(model.editor(EditTarget<NoteResource>.new(in: .journal)))
        #expect(composer.phase == .editing)
        #expect(!composer.canSave, "an empty note can't be saved")
        composer.draft.content = "Hello"
        await composer.save()
        #expect(composer.phase == .finished)
        let id = try #require(model.snapshot?.journal.notes.first?.id)
        #expect(model.snapshot?.journal.notes.map(\.content) == ["Hello"])

        let editor = try #require(model.editor(EditTarget<NoteResource>.existing(id)))
        await editor.open()
        #expect(editor.canDelete)
        await editor.delete()

        #expect(editor.phase == .finished)
        #expect(model.snapshot?.journal.notes.isEmpty == true)
        #expect(server.note(id) == nil)
    }

    @Test func newParentNamesWhereANewNoteGoes() async throws {
        let server = NoteServer(notes: [contactNote()], contacts: [3])
        let model = await signedIn(server)
        let journal = try #require(model.editor(EditTarget<NoteResource>.new(in: .journal)))
        let contact = try #require(model.editor(EditTarget<NoteResource>.new(in: .contact(alice))))
        let existing = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        #expect(journal.newParent == .journal)
        #expect(contact.newParent == .contact(alice))
        #expect(existing.newParent == nil)
        #expect(journal.isNew && contact.isNew && !existing.isNew)
    }

    @Test func aFailedSaveKeepsTheDraftAndTryAgainSaves() async throws {
        let down = Mutex(true)
        let server = NoteServer(notes: [contactNote()], contacts: [3]) { request, meerkat in
            if request.httpMethod == "PUT", down.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        await editor.open()
        editor.draft.content = "Typed on the train"

        await editor.save()

        #expect(editor.phase == .editing)
        #expect(editor.draft.content == "Typed on the train")
        #expect(editor.alert == .failed(.unreachable(.notConnectedToInternet), .save))
        #expect(notes(of: alice, in: model) == ["Old"])

        down.withLock { $0 = false }
        await editor.retry(.save)
        #expect(editor.phase == .finished)
        #expect(notes(of: alice, in: model) == ["Typed on the train"])
    }

    /// #103: the draft changes between "Maybe Not Saved" and Try Again. The retry must find the
    /// record the first POST made, not post a second one.
    @Test func tryAgainAfterAnUnknownCreateWithAnEditedDraftMakesNoDuplicate() async throws {
        let unsure = Mutex(false)
        let server = NoteServer(notes: [], contacts: [3]) { request, meerkat in
            guard unsure.withLock({ $0 }) else { return try meerkat(request) }
            if request.httpMethod == "POST" {
                _ = try meerkat(request)
                throw URLError(.networkConnectionLost)
            }
            if request.url?.path == "/api/v1/notes" { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        let composer = try #require(model.editor(EditTarget<NoteResource>.new(in: .journal)))
        composer.draft.content = "Hello"
        unsure.withLock { $0 = true }
        await composer.save()
        #expect(composer.alert == .outcomeUnknown(.unreachable(.networkConnectionLost), .save))

        unsure.withLock { $0 = false }
        composer.draft.content = "Hello again"
        await composer.retry(.save)

        #expect(composer.phase == .finished)
        #expect(server.requests.filter { $0.httpMethod == "POST" }.count == 1)
        #expect(server.note(101)?["content"] == .string("Hello again"))
        #expect(server.note(102) == nil)
        #expect(model.snapshot?.journal.notes.map(\.content) == ["Hello again"])
    }

    @Test func tryAgainAfterAnUnknownCreateThatNeverLandedPostsTheEditedDraftOnce() async throws {
        let unsure = Mutex(false)
        let server = NoteServer(notes: [], contacts: [3]) { request, meerkat in
            guard unsure.withLock({ $0 }) else { return try meerkat(request) }
            if request.httpMethod == "POST" { throw URLError(.networkConnectionLost) }
            if request.url?.path == "/api/v1/notes" { throw URLError(.notConnectedToInternet) }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        let composer = try #require(model.editor(EditTarget<NoteResource>.new(in: .journal)))
        composer.draft.content = "Hello"
        unsure.withLock { $0 = true }
        await composer.save()
        #expect(composer.alert == .outcomeUnknown(.unreachable(.networkConnectionLost), .save))

        unsure.withLock { $0 = false }
        composer.draft.content = "Hello again"
        await composer.retry(.save)

        #expect(composer.phase == .finished)
        #expect(server.note(101)?["content"] == .string("Hello again"))
        #expect(server.note(102) == nil)
        #expect(model.snapshot?.journal.notes.map(\.content) == ["Hello again"])
    }

    @Test func aConflictReloadsTheServersVersionWithoutAnotherRequest() async throws {
        let server = NoteServer(notes: [contactNote()], contacts: [3])
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        await editor.open()
        server.edit(7) { $0["content"] = .string("Theirs") }
        editor.draft.content = "Mine"

        await editor.save()
        #expect(editor.alert == .changed)
        #expect(editor.draft.content == "Mine")
        let sent = server.requests.count

        editor.reload()
        #expect(editor.draft.content == "Theirs")
        #expect(editor.alert == nil)
        #expect(server.requests.count == sent)

        editor.draft.content = "Mine, after reading theirs"
        await editor.save()
        #expect(editor.phase == .finished)
        #expect(server.note(7)?["content"] == .string("Mine, after reading theirs"))
    }

    @Test func aNoteDeletedElsewhereLeavesTheContactPageOnSave() async throws {
        let server = NoteServer(notes: [contactNote()], contacts: [3])
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        await editor.open()
        _ = try server.respond({
            var request = URLRequest(url: URL(string: "https://\(server.stub.host)/api/v1/notes/7")!)
            request.httpMethod = "DELETE"
            return request
        }())
        editor.draft.content = "New"

        await editor.save()

        #expect(editor.alert == .gone)
        #expect(editor.draft.content == "New")
        #expect(notes(of: alice, in: model).isEmpty)
    }

    @Test func aRefreshThatReadTheServerBeforeTheSaveKeepsTheSave() async throws {
        let holdJournal = Mutex(false)
        let release = DispatchSemaphore(value: 0)
        let server = NoteServer(notes: [contactNote()], contacts: [3]) { request, meerkat in
            if StubServer.path(request) == "/api/v1/notes", holdJournal.withLock({ $0 }) { release.wait() }
            return try meerkat(request)
        }
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        await editor.open()
        let journalReads = server.requests.filter { StubServer.path($0) == "/api/v1/notes" }.count
        holdJournal.withLock { $0 = true }
        let refresh = Task { await model.refresh() }
        try await arrival(server) { _ in
            server.requests.filter { StubServer.path($0) == "/api/v1/notes" }.count > journalReads
        }

        editor.draft.content = "New"
        await editor.save()
        #expect(notes(of: alice, in: model) == ["New"])
        release.signal()
        await refresh.value

        #expect(model.refreshError == nil)
        #expect(notes(of: alice, in: model) == ["New"], "the refresh read the contact before the save")
    }

    @Test func aSaveThatFinishesAfterSignOutChangesNoOtherAccount() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = NoteServer(notes: [contactNote()], contacts: [3]) { request, meerkat in
            if request.httpMethod == "PUT" { release.wait() }
            return try meerkat(request)
        }
        let other = NoteServer(notes: [], contacts: [3])
        let model = await signedIn(server)
        let editor = try #require(model.editor(EditTarget<NoteResource>.existing(7)))
        await editor.open()
        editor.draft.content = "New"
        let save = Task { await editor.save() }
        try await arrival(server) { $0.httpMethod == "PUT" }

        model.signOut()
        #expect(await model.signIn(serverInput: other.stub.host, tokenInput: StubServer.token) == nil)
        await model.refresh()
        release.signal()
        await save.value

        #expect(editor.phase == .finished)
        #expect(server.note(7)?["content"] == .string("New"))
        #expect(notes(of: alice, in: model).isEmpty)
    }

    @Test func signedOutCannotEdit() {
        let model = AppModel(store: InMemoryCredentialStore(), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        #expect(!model.canEdit)
        #expect(model.editor(EditTarget<NoteResource>.new(in: .journal)) == nil)
    }

    @Test func signedInBeforeTheFirstSnapshotCannotEdit() async {
        let server = NoteServer(notes: []) { _, _ in throw URLError(.notConnectedToInternet) }
        let model = await signedIn(server)
        #expect(model.snapshot == nil)
        #expect(!model.canEdit)
    }
}

/// The local patch after a write gives what a refresh would download after it.
@Suite struct NotePatchParityTests {
    @Test func patchedSnapshotEqualsTheNextDownload() async throws {
        let server = NoteServer(notes: [contactNote(), Fixture.note(9, owner: nil, date: "2026-10-01T08:15:00Z",
                                                                    content: "Journal")], contacts: [3, 4])
        let client = server.client()
        var snapshot = try await client.snapshot()

        func check(_ change: RecordChange<HomedNote>, _ step: Comment) async throws {
            snapshot = try #require(NoteResource.patch(snapshot, change))
            let downloaded = try await client.snapshot()
            #expect(snapshot.directory.people == downloaded.directory.people, step)
            #expect(snapshot.journal == downloaded.journal, step)
        }

        let note = try await client.fetch(NoteResource.self, 7)
        var draft = NoteResource.draft(of: note.value)
        draft.content = "Edited"
        draft.day = CalendarDay(2026, 12, 9)
        try await check(.saved(try await client.update(note, to: draft).value), "edit a contact note")

        let created = try await client.create(NoteResource.self, NoteDraft(content: "New", day: CalendarDay(2026, 12, 1)),
                                              in: .contact(ContactID(rawValue: 4)), knownKeys: [])
        try await check(.saved(created.value), "create a contact note")

        let journal = try await client.fetch(NoteResource.self, 9)
        try await client.delete(journal)
        try await check(.deleted(journal.value), "delete a journal note")

        let written = try await client.create(NoteResource.self, NoteDraft(content: "Diary", day: CalendarDay(2026, 12, 9)),
                                              in: .journal, knownKeys: [])
        try await check(.saved(written.value), "create a journal note")
        try await check(.saved(written.value), "the same patch again")
    }
}
