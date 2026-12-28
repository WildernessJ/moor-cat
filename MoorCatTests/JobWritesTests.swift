import Foundation
import Testing
@testable import MoorCat

private typealias Failure = WriteFailure<JobResource>

private let alice = ContactID(rawValue: 3)
private let people = [3: "Alice", 4: "Bob"]

/// Alice's current job at Acme, with a key this app doesn't know.
private func acme(_ extra: [String: Any] = [:]) -> [String: Any] {
    Fixture.job(7, owner: 3, organization: "Acme", department: "R&D", jobTitle: "Engineer", start: "2019-03",
                notes: "Badge 12")
        .merging(["future": ["x": 1]]) { $1 }
        .merging(extra) { $1 }
}

/// Alice's ended job, and Bob's own job in another list.
private func jobs() -> [[String: Any]] {
    [acme(), Fixture.job(8, owner: 3, organization: "Initech", start: "2010", end: "2018-12"),
     Fixture.job(9, owner: 4, organization: "Globex")]
}

private func key(_ id: UInt, of contact: ContactID = alice) -> JobKey { JobKey(contact: contact, id: id) }

private func methods(_ server: JobServer) -> [String] {
    server.requests.map { "\($0.httpMethod ?? "GET") \(StubServer.path($0))" }
}

private func opened(_ server: JobServer, _ id: UInt) async throws -> (MeerkatClient, ServerCopy<JobResource>, JobDraft) {
    let client = server.client()
    let base = try await client.fetch(JobResource.self, key(id))
    return (client, base, JobResource.draft(of: base.value))
}

private func job(_ id: UInt, _ organization: String, start: String = "", end: String = "") -> Job {
    Job(id: id, organization: organization, department: "", jobTitle: "Title \(id)",
        role: "", start: PeriodDate(meerkat: start), end: PeriodEnd(meerkat: end), notes: "")
}

private func draft(organization: String = "Acme", start: PeriodDate? = nil, end: PeriodEnd = .current) -> JobDraft {
    JobDraft(organization: organization, department: "", jobTitle: "", role: "", start: start, end: end, notes: "")
}

@Suite struct JobResourceTests {
    @Test func parsesEveryUserField() throws {
        var record = jsonObject(acme())
        let value = try #require(JobResource.parse(record))
        #expect(JobResource.key(of: value) == key(7))
        #expect(JobResource.draft(of: value) == JobDraft(
            organization: "Acme", department: "R&D", jobTitle: "Engineer", role: "",
            start: .month(year: 2019, month: 3), end: .current, notes: "Badge 12"))

        record["end_date"] = .string("someday")
        #expect(JobResource.parse(record)?.job.end == .ended(nil), "ended, though the end is no date")
        record["role"] = nil
        #expect(JobResource.parse(record) == nil)
    }

    @Test func problemsFollowTheFormAndCountScalars() {
        #expect(JobResource.problems(JobResource.newDraft(today: .now)) == [
            "Give the job an organization, job title, department or role.",
        ])
        var blank = draft(organization: " \n")
        blank.role = "\t"
        #expect(JobResource.problems(blank) == ["Give the job an organization, job title, department or role."])

        let long = String(repeating: "é", count: 200)
        var fine = JobDraft(organization: long, department: long, jobTitle: long, role: long, start: nil, end: .current,
                            notes: String(repeating: "é", count: 1000))
        #expect(JobResource.problems(fine).isEmpty)
        fine.organization += "é"
        fine.jobTitle += "é"
        fine.department += "é"
        fine.role += "é"
        fine.notes += "é"
        #expect(JobResource.problems(fine) == [
            "An organization can hold up to 200 characters.", "A job title can hold up to 200 characters.",
            "A department can hold up to 200 characters.", "A role can hold up to 200 characters.",
            "Notes can hold up to 1,000 characters.",
        ])
    }

    /// Meerkat compares the first day of the start's period with the last day of the end's.
    @Test(arguments: [
        ("2020", "2020-01", true), ("2020-06", "2020", true), ("2020-06-15", "2020-06", true),
        ("2020-06-15", "2020-06-15", true), ("2021", "2020-12-31", false), ("2020-07", "2020-06-30", false),
        ("2020-06-15", "2020-06-14", false),
    ])
    func anEndBeforeTheStartIsAProblem(_ start: String, _ end: String, _ fine: Bool) {
        let problems = JobResource.problems(draft(start: PeriodDate(meerkat: start), end: PeriodEnd(meerkat: end)))
        #expect(problems == (fine ? [] : ["A job can’t end before it starts."]))
    }

    @Test func anEndThatIsNoDateMustBeChosenBeforeSave() {
        #expect(JobResource.problems(draft(end: .ended(nil))) == ["Choose an end date, or turn on Current Job."])
    }

    @Test func turningCurrentJobOffEndsTheJobTodayAndOnMakesItCurrent() {
        var job = draft(start: .year(2019))
        job.setCurrent(false, today: CalendarDay(2026, 12, 12))
        #expect(job.end == .ended(.day(year: 2026, month: 12, day: 12)))
        #expect(!job.isCurrent)
        job.setCurrent(true, today: CalendarDay(2026, 12, 12))
        #expect(job.end == .current)
    }

    @Test func thePatchPlacesTheJobAndSetsTheContactsWorkFieldsFromItsCurrentJob() throws {
        let alicePerson = Person(id: alice, firstName: "Alice", lastName: "Smith", nickname: "", birthday: nil,
                                 isArchived: false, thumbnail: .none, photo: nil,
                                 details: ContactDetails(organization: "Old", employment: EmploymentHistory([
                                     job(1, "Old", start: "2015", end: "2018"),
                                 ])))
        let snapshot = Snapshot(directory: Directory(people: [alicePerson], rows: []), journal: Journal([]),
                                fieldSettings: .default, fetchedAt: .now)
        let older = ContactJob(contact: alice, job: job(2, "Acme", start: "2019"))
        let newer = ContactJob(contact: alice, job: job(3, "Globex", start: "2021-06"))

        let one = try #require(JobResource.patch(snapshot, .saved(older)))
        let two = try #require(JobResource.patch(one, .saved(newer)))
        let again = try #require(JobResource.patch(two, .saved(newer)))

        func details(_ snapshot: Snapshot) throws -> ContactDetails { try #require(snapshot.directory.person(alice)).details }
        #expect(try details(one).organization == "Acme")
        #expect(try details(one).jobTitle == "Title 2")
        for patched in [two, again] {
            #expect(try details(patched).employment.jobs.map(\.id) == [3, 2, 1])
            #expect(try details(patched).organization == "Globex", "the latest start wins")
            #expect(try details(patched).jobTitle == "Title 3")
        }

        let endedNewer = ContactJob(contact: alice, job: job(3, "Globex", start: "2021-06", end: "2026-12"))
        let ended = try #require(JobResource.patch(two, .saved(endedNewer)))
        #expect(try details(ended).organization == "Acme")
        #expect(try details(ended).employment.jobs.map(\.id) == [2, 3, 1])

        let deleted = try #require(JobResource.patch(ended, .deleted(older)))
        #expect(try details(deleted).employment.jobs.map(\.id) == [3, 1])
        #expect(try details(deleted).organization == "", "no current job clears all four")
        #expect(try details(deleted).jobTitle == "")
        #expect(try details(deleted).department == "")
        #expect(try details(deleted).role == "")

        #expect(JobResource.patch(snapshot, .saved(ContactJob(contact: ContactID(rawValue: 99), job: job(4, "X"))))
            == nil, "a contact the snapshot lacks is the refresh's to place")
    }
}

@Suite struct JobUpdateTests {
    @Test func theFreshReadIsTheJobInItsContactsList() async throws {
        let server = JobServer(jobs: jobs(), contacts: people)

        let copy = try await server.client().fetch(JobResource.self, key(8))

        #expect(methods(server) == ["GET /api/v1/contacts/3/employment-history"])
        #expect(copy.value.job.organization == "Initech")
    }

    @Test func anEditSendsEveryStoredKeyWithTheChangeAndReadsTheWrappedReply() async throws {
        let server = JobServer(jobs: jobs(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        var draft = fresh
        draft.jobTitle = "Staff Engineer"

        let saved = try await client.update(base, to: draft)

        #expect(methods(server) == [
            "GET /api/v1/contacts/3/employment-history", "GET /api/v1/contacts/3/employment-history",
            "PUT /api/v1/contacts/3/employment-history/7",
        ], "the wrapped PUT reply is read with no extra GET")
        var expected = jsonObject(acme())
        expected["job_title"] = .string("Staff Engineer")
        #expect(JobServer.body(try #require(server.requests.last)) == expected, "`future` too")
        #expect(JobResource.draft(of: saved.value) == draft)
    }

    @Test func anEndThatIsNoDateGoesBackAsTheServerSentIt() async throws {
        let server = JobServer(jobs: [acme(["end_date": "someday"])], contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        #expect(fresh.end == .ended(nil))
        var draft = fresh
        draft.notes = "Badge 13"

        _ = try await client.update(base, to: draft)

        #expect(JobServer.body(try #require(server.requests.last))["end_date"] == .string("someday"))
        #expect(server.job(7)?["end_date"] == .string("someday"), "never \"\", which would make the job current")
    }

    @Test func turningCurrentJobOffSendsTodayAsTheEnd() async throws {
        let server = JobServer(jobs: jobs(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        var draft = fresh
        draft.setCurrent(false, today: CalendarDay(2026, 12, 12))

        let saved = try await client.update(base, to: draft)

        let body = JobServer.body(try #require(server.requests.last))
        #expect(body["end_date"] == .string("2026-12-12"))
        #expect(body["start_date"] == .string("2019-03"))
        #expect(saved.value.job.end == .ended(.day(year: 2026, month: 12, day: 12)))
    }

    @Test(arguments: [true, false])
    func aJobChangedSinceItOpenedIsAConflict(touch: Bool) async throws {
        let server = JobServer(jobs: jobs(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        // Touched alone, or a field changed with `UpdatedAt` left: either is someone else's write.
        server.edit(7, touch: touch) { if !touch { $0["future"] = .string("changed") } }
        var draft = fresh
        draft.role = "Lead"

        let latest = try await client.fetch(JobResource.self, key(7))
        await #expect(throws: Failure.changedOnServer(latest)) { try await client.update(base, to: draft) }
        #expect(server.writes.isEmpty)
    }

    @Test func aJobGoneFromTheListIsGone() async throws {
        let server = JobServer(jobs: jobs(), contacts: people)
        let (client, base, fresh) = try await opened(server, 7)
        server.remove(7)
        var draft = fresh
        draft.role = "Lead"

        await #expect(throws: Failure.gone) { try await client.update(base, to: draft) }
        #expect(server.writes.isEmpty)
    }
}

@Suite struct JobCreateTests {
    private let new = JobDraft(organization: "Hooli", department: "", jobTitle: "Founder", role: "",
                               start: .day(year: 2024, month: 2, day: 29), end: .current, notes: "")

    @Test func postsEveryInputFieldAndReadsTheWrappedReply() async throws {
        let server = JobServer(jobs: jobs(), contacts: people)

        let created = try await server.client().create(JobResource.self, new, in: alice, knownKeys: [])

        #expect(methods(server) == ["POST /api/v1/contacts/3/employment-history"])
        #expect(JobServer.body(server.requests[0]) == [
            "organization": .string("Hooli"), "department": .string(""), "job_title": .string("Founder"),
            "role": .string(""), "start_date": .string("2024-02-29"), "end_date": .string(""), "notes": .string(""),
        ])
        #expect(created.key == key(101))
        #expect(JobResource.draft(of: created.value) == new)
    }

    @Test func aTimedOutPostThatLandedIsFoundInTheContactsListWithoutPostingAgain() async throws {
        let server = JobServer(jobs: jobs(), contacts: people) { request, meerkat in
            let reply = try meerkat(request)
            if request.httpMethod == "POST" { throw URLError(.timedOut) }
            return reply
        }

        let found = try await server.client().create(JobResource.self, new, in: alice, knownKeys: [key(7), key(8)])

        #expect(found.key == key(101))
        #expect(methods(server) == [
            "POST /api/v1/contacts/3/employment-history", "GET /api/v1/contacts/3/employment-history",
        ])
    }
}

@Suite struct JobDeleteTests {
    @Test func deleteRemovesTheJob() async throws {
        let server = JobServer(jobs: jobs(), contacts: people)
        let (client, base, _) = try await opened(server, 7)

        try await client.delete(base)

        #expect(server.writes == ["DELETE /api/v1/contacts/3/employment-history/7"])
        #expect(server.job(7) == nil)
    }

    @Test func aJobAlreadyGoneFromTheListIsDeleted() async throws {
        let server = JobServer(jobs: jobs(), contacts: people)
        let (client, base, _) = try await opened(server, 7)
        server.remove(7)

        try await client.delete(base)

        #expect(server.writes.isEmpty)
    }
}

@Suite @MainActor struct JobEditorTests {
    @Test func addingEndingAndDeletingAJobKeepsTheContactsWorkFieldsOnItsCurrentJob() async throws {
        let server = JobServer(jobs: [Fixture.job(8, owner: 3, organization: "Initech", start: "2010", end: "2018-12")],
                               contacts: people)
        let model = AppModel(store: InMemoryCredentialStore(server.credentials), snapshotFolder: Sample.temporaryFolder(),
                             stubProtocols: [StubProtocol.self])
        await model.refresh()
        func work() -> (String, [UInt])? {
            model.directory.person(alice).map { ($0.details.organization, $0.details.employment.jobs.map(\.id)) }
        }

        let adding = try #require(model.editor(EditTarget<JobResource>.new(in: alice)))
        #expect(!adding.hasChanges)
        adding.draft.organization = "Hooli"
        adding.draft.start = .year(2020)
        await adding.save()

        #expect(adding.phase == .finished)
        let saved = try #require(adding.savedKey)
        #expect(work()?.0 == "Hooli")
        #expect(work()?.1 == [saved.id, 8])

        let ending = try #require(model.editor(EditTarget<JobResource>.existing(saved)))
        await ending.open()
        ending.draft.setCurrent(false, today: CalendarDay(2025, 1, 31))
        await ending.save()

        #expect(ending.phase == .finished)
        #expect(work()?.0 == "", "no current job is left")
        #expect(work()?.1 == [saved.id, 8])

        let deleting = try #require(model.editor(EditTarget<JobResource>.existing(saved)))
        await deleting.open()
        await deleting.delete()

        #expect(deleting.phase == .finished)
        #expect(work()?.1 == [8])
        #expect(server.job(saved.id) == nil)
    }
}
