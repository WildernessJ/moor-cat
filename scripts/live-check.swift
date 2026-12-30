import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct LiveCheck {
    /// Meerkat refills its per-IP bucket at one request per 600 ms; staying slower never
    /// drains the bucket other clients share.
    static let pause = Duration.milliseconds(650)

    static func main() async {
        // Write each progress line at once, also when stdout is a file (#39).
        setvbuf(stdout, nil, _IOLBF, 0)
        let env = ProcessInfo.processInfo.environment
        guard let rawToken = env["MEERKAT_TOKEN"], let rawURL = env["MEERKAT_URL"] else {
            exit("Set MEERKAT_URL and MEERKAT_TOKEN in the environment. The token is never taken as an argument.", 2)
        }
        guard let server = ServerURL(userInput: rawURL) else { exit("MEERKAT_URL must be an https:// address, or http:// for a server on the local network or Tailscale.", 2) }
        guard let token = APIToken(userInput: rawToken) else { exit("MEERKAT_TOKEN must start with meerkat_.", 2) }
        let secret = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        // Opt-in, because live-check is sometimes pointed at a server with real data.
        let allowWrites = env["MEERKAT_ALLOW_WRITES"] == "1"
        let writesOnly = env["MEERKAT_WRITES_ONLY"] == "1"
        if writesOnly && !allowWrites { exit("MEERKAT_WRITES_ONLY=1 needs MEERKAT_ALLOW_WRITES=1.", 2) }
        if let username = env["MEERKAT_USERNAME"], let password = env["MEERKAT_PASSWORD"],
           !username.isEmpty, !password.isEmpty {
            await checkPasswordSignIn(server: server, username: username, password: password)
            await checkDeviceSignIn(server: server, token: token, username: username, password: password)
            if allowWrites {
                await checkPasswordChange(server: server, username: username, password: password)
            } else {
                print("password change: skipped; MEERKAT_ALLOW_WRITES=1 changes the password of MEERKAT_USERNAME "
                    + "and changes it back")
            }
        }

        let client = MeerkatClient(credentials: Credentials(server: server, token: token))
        let snapshot: Snapshot
        do {
            snapshot = try await client.snapshot()
        } catch {
            exit("Snapshot fetch failed: \(error)", 2)
        }
        let release = snapshot.fieldSettings.release
        print("server: Meerkat \(release == .v2 ? "2.0 or later" : "1.8.0 or later, before 2.0")")
        if allowWrites {
            if release == .v1 {
                print("contact note, pronouns and free-text gender, relationship date, activity end date, note and "
                    + "activity photo, hidden page sections, own contact, birthday filter, life event, gift and bulk writes: skipped; only Meerkat 2.0 has them")
            }
            await checkNoteWrites(client, snapshot)
            await checkReminderWrites(client, snapshot)
            await checkActivityWrites(client, snapshot)
            await checkRelationshipWrites(client, snapshot)
            await checkJobWrites(client, release)
            if release == .v2 {
                await checkLifeEventWrites(client)
                await checkGiftWrites(client)
                await checkBulkEdit(client)
            }
            await checkBirthdayReminderWrites(client, release)
            await checkContactWrites(client, snapshot)
            await checkFieldSettingsWrites(client, snapshot, server: server, secret: secret)
        } else {
            print("note, reminder, activity, relationship, job, life event, gift, bulk, birthday reminder, contact and "
                + "field settings writes: skipped; MEERKAT_ALLOW_WRITES=1 creates, edits, completes and deletes test notes, "
                + "reminders, activities, a relationship, jobs, a life event, a gift and contacts on this server, and "
                + "changes the account's field settings and restores them")
        }
        if writesOnly { Foundation.exit(0) }
        let directory = snapshot.directory
        let thumbnailProblems = await checkThumbnails(client, directory)
        let photoProblems = await checkItemPhotos(client, snapshot)

        let session = URLSession(configuration: MeerkatClient.sessionConfiguration())
        func fetch<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as _: T.Type) async -> T {
            try? await Task.sleep(for: pause)
            var url = server.url.appending(path: "api/v1/\(path)")
            if !query.isEmpty { url.append(queryItems: query) }
            var request = URLRequest(url: url)
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else { exit("GET \(path) answered HTTP \(status).", 2) }
                return try JSONDecoder().decode(T.self, from: data)
            } catch {
                exit("GET \(path) failed: \(error)", 2)
            }
        }

        // Another parser than the app's, so a parsing slip shows up as a mismatch.
        let wholeSeconds = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func time(_ raw: String) -> Date {
            guard let date = fractional.date(from: raw) ?? wholeSeconds.date(from: raw) else {
                exit("date \(raw) is not RFC 3339.", 2)
            }
            return date
        }

        // The app downloads the same endpoint, so this checks its paging, parsing and order, and that
        // it keeps an activity with no participants.
        var listed: [EndpointActivity] = []
        var activityPage = 1
        while true {
            let reply = await fetch("activities", query: [
                URLQueryItem(name: "include", value: "contacts"),
                URLQueryItem(name: "limit", value: "100"),
                URLQueryItem(name: "page", value: String(activityPage)),
            ], as: ActivitiesReply.self)
            let batch = reply.activities ?? []
            listed += batch
            guard !batch.isEmpty, listed.count < reply.total else { break }
            activityPage += 1
        }
        var activityProblems: [String] = []
        let endpointIDs = Set(listed.map(\.ID)), heldIDs = Set(directory.activities.map(\.id))
        if endpointIDs != heldIDs {
            activityProblems.append("activities only in the snapshot \(sorted(heldIDs.subtracting(endpointIDs))), "
                + "only endpoint \(sorted(endpointIDs.subtracting(heldIDs)))")
        } else if listed.map(\.ID) != directory.activities.map(\.id) {
            activityProblems.append("activity order differs from the endpoint's date DESC, id DESC")
        }
        let heldActivities = Dictionary(uniqueKeysWithValues: directory.activities.map { ($0.id, $0) })
        let longer = listed.filter { $0.end_date != nil }.count
        let peopleless = listed.filter { ($0.contacts ?? []).isEmpty }.count
        var participants = 0
        for endpoint in listed {
            let endpointParticipants = Set((endpoint.contacts ?? []).map(\.ID))
            participants += endpointParticipants.count
            guard let held = heldActivities[endpoint.ID] else { continue }
            var differs: [String] = []
            if held.title != endpoint.title { differs.append("title") }
            if held.location != endpoint.location { differs.append("location") }
            if held.description != endpoint.description { differs.append("description") }
            if abs(held.date.timeIntervalSince(time(endpoint.date))) >= 0.001 { differs.append("date") }
            if held.endDate != endpoint.end_date.map(time) { differs.append("end_date") }
            if held.image != endpoint.image.flatMap(PhotoRef.init(meerkat:)) { differs.append("image") }
            let heldParticipants = Set(held.participants.map(\.rawValue))
            if heldParticipants != endpointParticipants {
                differs.append("participants only in the snapshot "
                    + "\(sorted(heldParticipants.subtracting(endpointParticipants))), "
                    + "only endpoint \(sorted(endpointParticipants.subtracting(heldParticipants)))")
            }
            if !differs.isEmpty {
                activityProblems.append("activity \(endpoint.ID): " + differs.joined(separator: ", "))
            }
        }
        for problem in activityProblems { print("MISMATCH \(problem)") }
        print("activities (endpoint): \(listed.count), with no participants: \(peopleless), with an end date: \(longer), "
            + "participants: \(participants), activity mismatches: \(activityProblems.count)")

        // GET /reminders sends every reminder of the account in one request, remind_at ascending.
        let endpointReminders = await fetch("reminders", as: RemindersReply.self).reminders ?? []
        var reminderProblems: [String] = []
        let endpointDates = endpointReminders.map { time($0.remind_at) }
        if zip(endpointDates, endpointDates.dropFirst()).contains(where: { $0 > $1 }) {
            reminderProblems.append("GET /reminders is not in remind_at order")
        }
        let snapshotIDs = Set(directory.contactIDs.map(\.rawValue))
        let orphans = Set(endpointReminders.filter { !snapshotIDs.contains($0.contact_id) }.map(\.ID))
        if !orphans.isEmpty { reminderProblems.append("reminders on no snapshot contact \(sorted(orphans))") }
        let remindersByContact = Dictionary(grouping: endpointReminders, by: \.contact_id)
        let today = CalendarDay(.now, in: .current)
        var overdue = 0
        for id in directory.contactIDs {
            let derived = directory.page(for: id)!.person.details.reminders.reminders
            let endpoint = (remindersByContact[id.rawValue] ?? [])
                .map { (id: $0.ID, at: time($0.remind_at), message: $0.message, recurrence: $0.recurrence,
                         byMail: $0.by_mail ?? false, reoccurs: $0.reoccur_from_completion ?? false) }
                .sorted { a, b in a.at != b.at ? a.at < b.at : a.id < b.id }
            overdue += derived.filter { $0.isOverdue(on: today) }.count
            guard derived.map(\.id) == endpoint.map(\.id) else {
                reminderProblems.append("contact \(id.rawValue): reminder order derived \(derived.map(\.id)), "
                    + "endpoint \(endpoint.map(\.id))")
                continue
            }
            for (derived, endpoint) in zip(derived, endpoint) {
                var differs: [String] = []
                if derived.message != endpoint.message { differs.append("message") }
                if abs(derived.remindAt.timeIntervalSince(endpoint.at)) >= 0.001 { differs.append("remind_at") }
                if derived.recurrence.meerkatValue != endpoint.recurrence { differs.append("recurrence") }
                if derived.byMail != endpoint.byMail { differs.append("by_mail") }
                if derived.reoccursFromCompletion != endpoint.reoccurs { differs.append("reoccur_from_completion") }
                if !differs.isEmpty {
                    reminderProblems.append("reminder \(derived.id): " + differs.joined(separator: ", "))
                }
            }
        }
        let recurrences = Dictionary(grouping: endpointReminders, by: \.recurrence).mapValues(\.count)
            .sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        let completed = endpointReminders.filter(\.completed).count
        for problem in reminderProblems { print("MISMATCH \(problem)") }
        print("reminders (endpoint): \(endpointReminders.count), on \(remindersByContact.count) contacts, "
            + "overdue now: \(overdue), completed: \(completed); \(recurrences); "
            + "reminder mismatches: \(reminderProblems.count)")

        // Circles: GET /contacts/circles names them (archived and deleted contacts' too), and
        // GET /contacts?circle= lists each one's members, so a few requests check every contact.
        let endpointCircles = Set(await fetch("contacts/circles", as: [String]?.self) ?? [])
        var circleProblems: [String] = []
        let everyone = directory.contactIDs.compactMap { directory.page(for: $0)?.person }
        let snapshotCircles = Set(everyone.flatMap(\.circles))
        if !snapshotCircles.isSubset(of: endpointCircles) {
            circleProblems.append("circles only in the snapshot \(snapshotCircles.subtracting(endpointCircles).sorted())")
        }
        var memberships = 0
        for circle in endpointCircles.sorted() {
            var members: [UInt] = []
            var circlePage = 1
            while true {
                let reply = await fetch("contacts", query: [
                    URLQueryItem(name: "circle", value: circle),
                    URLQueryItem(name: "include_archived", value: "true"),
                    URLQueryItem(name: "fields", value: "ID"),
                    URLQueryItem(name: "limit", value: "100"),
                    URLQueryItem(name: "page", value: String(circlePage)),
                ], as: ContactIDsReply.self)
                let batch = reply.contacts ?? []
                members += batch.map(\.ID)
                guard !batch.isEmpty, members.count < reply.total else { break }
                circlePage += 1
            }
            memberships += members.count
            let endpoint = Set(members)
            let derived = Set(everyone.filter { $0.circles.contains(circle) }.map(\.id.rawValue))
            if endpoint != derived {
                circleProblems.append("circle \(circle): only derived \(sorted(derived.subtracting(endpoint))), "
                    + "only endpoint \(sorted(endpoint.subtracting(derived)))")
            }
        }
        for problem in circleProblems { print("MISMATCH \(problem)") }
        print("circles (endpoint): \(endpointCircles.count), in the app's filter: \(directory.circles.count), "
            + "memberships: \(memberships), circle mismatches: \(circleProblems.count)")

        // GET /notes lists only the notes with no contact, date DESC, id DESC: Meerkat's own order.
        var endpointJournal: [EndpointNote] = []
        var journalPage = 1
        while true {
            let reply = await fetch("notes", query: [
                URLQueryItem(name: "limit", value: "100"),
                URLQueryItem(name: "page", value: String(journalPage)),
            ], as: JournalReply.self)
            let batch = reply.notes ?? []
            endpointJournal += batch
            guard !batch.isEmpty, endpointJournal.count < reply.total else { break }
            journalPage += 1
        }
        let journal = snapshot.journal.notes
        var journalProblems: [String] = []
        let withContact = endpointJournal.filter { $0.contact_id != nil }.map(\.ID)
        if !withContact.isEmpty { journalProblems.append("GET /notes sent notes with a contact \(withContact)") }
        if journal.map(\.id) != endpointJournal.map(\.ID) {
            journalProblems.append("journal order derived \(journal.map(\.id)), endpoint \(endpointJournal.map(\.ID))")
        } else {
            for (derived, endpoint) in zip(journal, endpointJournal) {
                var differs: [String] = []
                if abs(derived.date.timeIntervalSince(time(endpoint.date))) >= 0.001 { differs.append("date") }
                if derived.content != endpoint.content { differs.append("content") }
                if derived.image != endpoint.image.flatMap(PhotoRef.init(meerkat:)) { differs.append("image") }
                if !differs.isEmpty {
                    journalProblems.append("journal note \(derived.id): " + differs.joined(separator: ", "))
                }
            }
        }
        let contactNoteIDs = Set(everyone.flatMap { $0.details.notes.notes.map(\.id) })
        let onAContact = journal.map(\.id).filter(contactNoteIDs.contains)
        if !onAContact.isEmpty { journalProblems.append("journal notes also on a contact \(onAContact)") }
        for problem in journalProblems { print("MISMATCH \(problem)") }
        print("journal notes (endpoint): \(endpointJournal.count), in the snapshot: \(journal.count), "
            + "journal mismatches: \(journalProblems.count)")

        var birthdayProblems: [String] = []
        if release == .v2 {
            let settings = snapshot.fieldSettings
            let endpointBirthdays = await fetch("contacts/birthdays", as: BirthdaysReply.self).birthdays
            birthdayProblems = Self.birthdayProblems(snapshot, endpointBirthdays)
            for problem in birthdayProblems { print("MISMATCH \(problem)") }
            print("upcoming birthdays (endpoint, this month and next, cut after two weeks and five entries): "
                + "\(endpointBirthdays.count), of relatives: \(endpointBirthdays.filter { $0.type == "relationship" }.count), "
                + "birthday filter: \(settings.birthdayFilter.meerkatMode), own contact: "
                + "\(settings.selfContact == nil ? "none" : "marked"), birthday mismatches: \(birthdayProblems.count)")
        }

        let rowsByID = Dictionary(directory.rows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let ids = directory.contactIDs
        let endpoints = release == .v2 ? 6 : 4
        print("contacts in snapshot: \(ids.count); checking \(endpoints) endpoints each, "
            + "about \(ids.count * endpoints * 27 / 40) s")
        if release == .v1 { print("life events, gifts, upcoming birthdays and photos of notes and activities: skipped; only Meerkat 2.0 has them") }
        var outgoingRows = 0, datedRows = 0, incomingRows = 0, collapsedRows = 0, jobs = 0, notes = 0, mismatches = 0
        var lifeEvents = 0, unreadableDates = 0, gifts = Set<UInt>(), sharedGifts = Set<UInt>()

        for (index, id) in ids.enumerated() {
            let page = directory.page(for: id)!
            let outgoing = await fetch("contacts/\(id.rawValue)/relationships", as: OutgoingReply.self)
                .relationships ?? []
            let incoming = await fetch("contacts/\(id.rawValue)/incoming-relationships", as: IncomingReply.self)
                .incoming_relationships ?? []
            let endpointJobs = await fetch("contacts/\(id.rawValue)/employment-history", as: EmploymentReply.self)
                .employment_history?.map(\.ID) ?? []
            let endpointNotes = (await fetch("contacts/\(id.rawValue)/notes", as: NotesReply.self).notes ?? [])
                .map { (id: $0.ID, date: time($0.date), content: $0.content, image: $0.image.flatMap(PhotoRef.init(meerkat:))) }
                .sorted { a, b in a.date != b.date ? a.date > b.date : a.id > b.id }
            let endpointEvents = release == .v2
                ? await fetch("contacts/\(id.rawValue)/life-events", as: LifeEventsReply.self).life_events : []
            let endpointGifts = release == .v2
                ? await fetch("contacts/\(id.rawValue)/gifts", as: GiftsReply.self).gifts : []

            let derivedOut = Set(page.outgoing.map(\.rowID)), endpointOut = Set(outgoing.map(\.ID))
            let derivedIn = Set(page.incoming.map(\.rowID)), endpointIn = Set(incoming.map(\.ID))
            let linkedFromHere = Set(outgoing.compactMap(\.related_contact_id))
            let reciprocal = Set(incoming.filter { linkedFromHere.contains($0.contact_id) }.map(\.ID))

            var problems: [String] = []
            if derivedOut != endpointOut {
                problems.append("outgoing only derived \(sorted(derivedOut.subtracting(endpointOut))), "
                    + "only endpoint \(sorted(endpointOut.subtracting(derivedOut)))")
            }
            if !derivedIn.isSubset(of: endpointIn) {
                problems.append("incoming only derived \(sorted(derivedIn.subtracting(endpointIn)))")
            }
            let missing = endpointIn.subtracting(derivedIn)
            if !missing.isSubset(of: reciprocal) {
                problems.append("incoming missing and not reciprocal \(sorted(missing.subtracting(reciprocal)))")
            }
            if !derivedIn.isDisjoint(with: reciprocal) {
                problems.append("reciprocal incoming not collapsed \(sorted(derivedIn.intersection(reciprocal)))")
            }
            let genderDiffers = outgoing.filter { endpoint in
                rowsByID[endpoint.ID].map { $0.gender != endpoint.gender } ?? false
            }
            if !genderDiffers.isEmpty {
                problems.append("row gender differs \(sorted(Set(genderDiffers.map(\.ID))))")
            }
            let datesDiffer = (outgoing + incoming).filter { endpoint in
                rowsByID[endpoint.ID].map { !holds($0.period, start: endpoint.start_date, end: endpoint.end_date) } ?? false
            }
            if !datesDiffer.isEmpty {
                problems.append("row dates differ \(sorted(Set(datesDiffer.map(\.ID))))")
            }
            let derivedJobs = page.person.details.employment.jobs.map(\.id)
            if derivedJobs != endpointJobs {
                problems.append("job order derived \(derivedJobs), endpoint \(endpointJobs)")
            }
            let derivedNotes = page.person.details.notes.notes
            if derivedNotes.map(\.id) != endpointNotes.map(\.id) {
                problems.append("note order derived \(derivedNotes.map(\.id)), endpoint \(endpointNotes.map(\.id))")
            } else {
                for (derived, endpoint) in zip(derivedNotes, endpointNotes) {
                    if abs(derived.date.timeIntervalSince(endpoint.date)) >= 0.001 {
                        problems.append("note \(derived.id) date derived \(derived.date), endpoint \(endpoint.date)")
                    }
                    if derived.content != endpoint.content {
                        problems.append("note \(derived.id) content differs")
                    }
                    if derived.image != endpoint.image { problems.append("note \(derived.id) image differs") }
                }
            }
            // The app got these from the export's CSV. It puts the dates that are no real day last, and
            // the endpoint sorts them among the others.
            let derivedEvents = page.person.details.lifeEvents.events
            let noDay = endpointEvents.filter { PartialDate(meerkat: $0.date) == nil }.sorted { $0.ID > $1.ID }
            let orderedEvents = endpointEvents.filter { PartialDate(meerkat: $0.date) != nil } + noDay
            if derivedEvents.map(\.id) != orderedEvents.map(\.ID) {
                problems.append("life event order derived \(derivedEvents.map(\.id)), endpoint \(orderedEvents.map(\.ID))")
            } else {
                for (derived, endpoint) in zip(derivedEvents, orderedEvents) {
                    if derived.type != endpoint.type { problems.append("life event \(derived.id) type differs") }
                    if derived.note != endpoint.note { problems.append("life event \(derived.id) note differs") }
                    if let date = derived.date, date.meerkatString != endpoint.date {
                        problems.append("life event \(derived.id) date derived \(date.meerkatString), endpoint \(endpoint.date)")
                    }
                }
            }
            // From the export too, with the same rule for a date that is no date.
            let derivedGifts = directory.gifts.filter { $0.contacts.contains(id) }
            let undated = endpointGifts.filter { PeriodDate(meerkat: $0.date) == nil }.sorted { $0.ID > $1.ID }
            let orderedGifts = endpointGifts.filter { PeriodDate(meerkat: $0.date) != nil } + undated
            if derivedGifts.map(\.id) != orderedGifts.map(\.ID) {
                problems.append("gift order derived \(derivedGifts.map(\.id)), endpoint \(orderedGifts.map(\.ID))")
            } else {
                for (derived, endpoint) in zip(derivedGifts, orderedGifts) {
                    if derived.title != endpoint.title { problems.append("gift \(derived.id) title differs") }
                    if derived.description != endpoint.description { problems.append("gift \(derived.id) description differs") }
                    if derived.url != endpoint.url { problems.append("gift \(derived.id) link differs") }
                    if derived.status.meerkatValue != endpoint.status { problems.append("gift \(derived.id) status differs") }
                    if let date = derived.date, date.meerkatString != endpoint.date {
                        problems.append("gift \(derived.id) date derived \(date.meerkatString), endpoint \(endpoint.date)")
                    }
                    if Set(derived.contacts.map(\.rawValue)) != Set(endpoint.contacts.map(\.ID)) {
                        problems.append("gift \(derived.id) contacts differ")
                    }
                }
            }
            if !problems.isEmpty {
                mismatches += 1
                print("MISMATCH contact \(id.rawValue): " + problems.joined(separator: "; "))
            }
            outgoingRows += endpointOut.count
            datedRows += outgoing.filter { !($0.start_date ?? "").isEmpty || !($0.end_date ?? "").isEmpty }.count
            incomingRows += endpointIn.count
            collapsedRows += missing.intersection(reciprocal).count
            jobs += endpointJobs.count
            notes += endpointNotes.count
            lifeEvents += endpointEvents.count
            unreadableDates += noDay.count
            gifts.formUnion(endpointGifts.map(\.ID))
            sharedGifts.formUnion(endpointGifts.filter { $0.contacts.count > 1 }.map(\.ID))
            if (index + 1) % 20 == 0 { print("checked \(index + 1)/\(ids.count)") }
        }

        print("""
            contacts checked: \(ids.count)
            outgoing rows (endpoint): \(outgoingRows), with dates: \(datedRows)
            incoming rows (endpoint): \(incomingRows), collapsed as reciprocal: \(collapsedRows)
            jobs (endpoint): \(jobs)
            notes (endpoint): \(notes)
            life events (endpoint): \(lifeEvents), with a date that is no real day: \(unreadableDates)
            gifts (endpoint): \(gifts.count), shared: \(sharedGifts.count)
            activities (endpoint): \(listed.count), with no participants: \(peopleless), participants: \(participants)
            reminders (endpoint): \(endpointReminders.count), overdue now: \(overdue)
            circles (endpoint): \(endpointCircles.count), memberships: \(memberships)
            journal notes (endpoint): \(endpointJournal.count)
            contacts with a mismatch: \(mismatches)
            activity mismatches: \(activityProblems.count)
            reminder mismatches: \(reminderProblems.count)
            circle mismatches: \(circleProblems.count)
            journal mismatches: \(journalProblems.count)
            birthday mismatches: \(birthdayProblems.count)
            problems with photos of notes and activities: \(photoProblems.count)
            """)
        let clean = mismatches == 0 && activityProblems.isEmpty && reminderProblems.isEmpty && circleProblems.isEmpty
            && journalProblems.isEmpty && birthdayProblems.isEmpty && thumbnailProblems.isEmpty && photoProblems.isEmpty
        if !clean {
            print("A contact edited during the check can mismatch; rerun before trusting a single one.")
        }
        Foundation.exit(clean ? 0 : 1)
    }

    /// What differs between the app's upcoming birthdays and `GET /contacts/birthdays`. The server's time
    /// zone is unknown, so its day can be the one before or after this Mac's.
    private static func birthdayProblems(_ snapshot: Snapshot, _ listed: [BirthdaysReply.Birthday]) -> [String] {
        let today = CalendarDay(.now, in: .current)
        let problems = [0, -1, 1].map { birthdayProblems(snapshot, listed, on: today.adding(days: $0)) }
        return problems.first(where: \.isEmpty) ?? problems[0]
    }

    /// The endpoint lists only the birthdays of this month and the next, soonest first, and cuts the list:
    /// it keeps all those within two weeks, and up to five in any case (`GetUpcomingBirthdays`). This
    /// applies both rules to the app's list. The server gives birthdays of one day in no fixed order, so on
    /// the last day before the cut any of them can be listed.
    private static func birthdayProblems(_ snapshot: Snapshot, _ listed: [BirthdaysReply.Birthday],
                                         on today: CalendarDay) -> [String] {
        let rows = Dictionary(snapshot.directory.rows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        func key(_ contact: UInt, relative: String?, _ birthday: String) -> String {
            "\(relative.map { "relative \($0) of " } ?? "")contact \(contact), \(birthday)"
        }
        var derived: [(key: String, daysAway: Int)] = []
        for entry in snapshot.upcomingBirthdays(from: today) {
            let (month, day) = (entry.birthday.month, entry.birthday.day)
            guard month == today.month % 12 + 1 || month == today.month && day >= today.day else { continue }
            let birthday = entry.birthday.meerkatString
            switch entry.celebrant {
            case .contact(let person):
                derived.append((key(person.id.rawValue, relative: nil, birthday), entry.daysAway))
            case .relative(_, let via, let alsoVia):
                // The app shows a relative of two contacts once. The endpoint lists each row.
                for via in [via] + alsoVia {
                    derived.append((key(via.owner.id.rawValue, relative: rows[via.rowID]?.name ?? "", birthday), entry.daysAway))
                }
            }
        }
        let kept = max(derived.filter { $0.daysAway <= 14 }.count, min(5, derived.count))
        let lastDay = kept == 0 ? 0 : derived[kept - 1].daysAway
        let endpoint = Set(listed.map { key($0.contact_id, relative: $0.type == "relationship" ? $0.name : nil, $0.birthday) })
        let missing = Set(derived.filter { $0.daysAway < lastDay }.map(\.key)).subtracting(endpoint)
        let extra = endpoint.subtracting(derived.filter { $0.daysAway <= lastDay }.map(\.key))
        var problems: [String] = []
        if listed.count != kept { problems.append("upcoming birthdays: derived \(kept), endpoint \(listed.count)") }
        if !missing.isEmpty { problems.append("upcoming birthdays only derived: \(missing.sorted())") }
        if !extra.isEmpty { problems.append("upcoming birthdays only endpoint: \(extra.sorted())") }
        return problems
    }

    /// True when `period` says the dates an endpoint sent, null before Meerkat 2.0. An end that is no
    /// date still ends the relationship.
    private static func holds(_ period: Period, start: String?, end: String?) -> Bool {
        let endHolds = switch period.end {
        case .current: (end ?? "").isEmpty
        case .ended(let date?): date.meerkatString == end
        case .ended(nil): !(end ?? "").isEmpty
        }
        return endHolds && (period.start?.meerkatString ?? "") == start ?? ""
    }

    /// Every contact with a photo has a thumbnail the app can show: a 1.8.0 data URL, or a path that
    /// later releases send (#118). Each path is fetched through the app's client, paced like every other
    /// request here, and must be a 48×48 JPEG.
    static func checkThumbnails(_ client: MeerkatClient, _ directory: Directory) async -> [String] {
        var problems: [String] = []
        var inline = 0, fetched = 0
        for person in directory.people where person.photo != nil {
            switch person.thumbnail {
            case .none:
                problems.append("contact \(person.id.rawValue) has a photo but no thumbnail")
            case .inline:
                inline += 1
            case .fetched(let ref, _), .pending(let ref, _):
                try? await Task.sleep(for: pause)
                do {
                    let jpeg = try await client.thumbnail(ref)
                    if let size = jpegSize(jpeg.data), size == (48, 48) {
                        fetched += 1
                    } else {
                        problems.append("contact \(person.id.rawValue): thumbnail is not a 48x48 JPEG")
                    }
                } catch {
                    problems.append("contact \(person.id.rawValue): thumbnail fetch failed: \(error)")
                }
            }
        }
        for problem in problems { print("MISMATCH \(problem)") }
        print("thumbnails: \(inline) data URL, \(fetched) fetched by path, problems: \(problems.count)")
        return problems
    }

    /// Fetches each image that a note or an activity names, through the app's client and paced like every
    /// other request here. Each must be a JPEG of at most 1600 pixels a side.
    static func checkItemPhotos(_ client: MeerkatClient, _ snapshot: Snapshot) async -> [String] {
        guard snapshot.fieldSettings.release == .v2 else { return [] }
        var problems: [String] = []
        var fetched = 0
        for key in snapshot.photoKeys {
            guard case .item(let item, _) = key else { continue }
            try? await Task.sleep(for: pause)
            do {
                let side = PhotoJPEG.maxItemImageSide
                if let size = jpegSize(try await client.photo(key).data), size.width <= side, size.height <= side {
                    fetched += 1
                } else {
                    problems.append("\(item.imagePath) is not a JPEG of at most \(side) pixels a side")
                }
            } catch {
                problems.append("\(item.imagePath): fetch failed: \(error)")
            }
        }
        for problem in problems { print("MISMATCH \(problem)") }
        print("photos of notes and activities: \(fetched) fetched, problems: \(problems.count)")
        return problems
    }

    /// One sign-in attempt only: Meerkat locks the account from the 5th failure, so never probe a wrong password.
    static func checkPasswordSignIn(server: ServerURL, username: String, password: String) async {
        guard let login = PasswordLogin(identifier: username, password: password) else {
            exit("MEERKAT_USERNAME and MEERKAT_PASSWORD must not be blank.", 2)
        }
        let credentials: Credentials
        do throws(SignInError) {
            credentials = try await MeerkatClient.mintCredentials(server: server, login: login,
                                                                  tokenName: MintedToken.name(signedInAt: .now))
        } catch {
            exit("Password sign-in failed: \(error)", 2)
        }
        guard case .minted(let minted) = credentials.origin else { exit("Password sign-in made no token.", 2) }
        let leftover = "Delete the token \"\(minted.name)\" in Meerkat's settings."
        let client = MeerkatClient(credentials: credentials)
        do throws(MeerkatError) {
            try? await Task.sleep(for: pause)
            try await client.verify()
            try? await Task.sleep(for: pause)
            try await client.revokeOwnToken()
        } catch {
            exit("The new token failed: \(error). \(leftover)", 1)
        }
        try? await Task.sleep(for: pause)
        do throws(MeerkatError) {
            try await client.verify()
            exit("The token still works after it was revoked. \(leftover)", 1)
        } catch .tokenRejected {
            print("password sign-in: created \"\(minted.name)\", used it, revoked it, refused after: ok")
        } catch {
            exit("Checking the revoked token failed: \(error). \(leftover)", 1)
        }
    }

    /// Signs in as the app does with a browser (#145), and approves and refuses as Meerkat's approval page
    /// does, with a password session. Meerkat 1.8.0 has no such sign-in, and the app must say so.
    static func checkDeviceSignIn(server: ServerURL, token: APIToken, username: String, password: String) async {
        let release: MeerkatRelease
        do throws(MeerkatError) {
            try? await Task.sleep(for: pause)
            release = try await MeerkatClient(credentials: Credentials(server: server, token: token)).storedFieldSettings().release
        } catch {
            exit("browser sign-in: GET users/me failed: \(error)", 2)
        }
        if release == .v1 {
            do throws(DeviceSignInError) {
                _ = try await startDeviceSignIn(server)
                exit("browser sign-in: a server before Meerkat 2.0 started one", 1)
            } catch .unsupported {
                print("browser sign-in: the app reports it as unsupported on this server, before Meerkat 2.0: ok")
                return
            } catch {
                exit("browser sign-in: expected unsupported, got \(error)", 1)
            }
        }
        do {
            try await deviceSignInRoundTrip(server, username: username, password: password)
        } catch {
            exit("browser sign-in: \(error). If a token \"Moor Cat on iPhone …\" of today is left, delete it in Meerkat's settings.", 1)
        }
        print("browser sign-in: pending, approved, used the token, revoked it, refused after, no second token; "
            + "a denied one gave no token: ok")
    }

    private static func startDeviceSignIn(_ server: ServerURL) async throws(DeviceSignInError) -> DeviceAuthorization {
        try? await Task.sleep(for: pause)
        return try await MeerkatClient.startDeviceSignIn(server: server, tokenName: MintedToken.name(signedInAt: .now))
    }

    private static func deviceSignInRoundTrip(_ server: ServerURL, username: String, password: String) async throws {
        let jwt = try await browserSession(server, username: username, password: password)

        let approved = try await startDeviceSignIn(server)
        guard case .pending = try await MeerkatClient.pollDeviceSignIn(approved) else {
            throw WriteCheckFailed(description: "the first poll was not pending")
        }
        guard case .slowDown = try await MeerkatClient.pollDeviceSignIn(approved) else {
            throw WriteCheckFailed(description: "a second poll at once was not told to slow down")
        }
        try await decide("approve", approved, server, jwt)
        try await Task.sleep(for: approved.interval)
        guard case .approved(let credentials) = try await MeerkatClient.pollDeviceSignIn(approved) else {
            throw WriteCheckFailed(description: "the poll after the approval gave no token")
        }
        let client = MeerkatClient(credentials: credentials)
        try await client.verify()
        try await client.revokeOwnToken()
        do throws(MeerkatError) {
            try await client.verify()
            throw .unexpectedResponse(context: "the token still works after it was revoked")
        } catch .tokenRejected {}
        try await expect(.expired, from: approved)

        let denied = try await startDeviceSignIn(server)
        try await decide("deny", denied, server, jwt)
        try await expect(.denied, from: denied)
    }

    private static func expect(_ expected: DeviceSignInError, from authorization: DeviceAuthorization) async throws {
        let poll: DeviceSignInPoll
        do throws(DeviceSignInError) {
            poll = try await MeerkatClient.pollDeviceSignIn(authorization)
        } catch {
            guard error == expected else { throw error }
            return
        }
        throw WriteCheckFailed(description: "expected \(expected), the poll gave \(poll)")
    }

    /// The session JWT that Meerkat's web app gets as a cookie. An API token can't approve.
    private static func browserSession(_ server: ServerURL, username: String, password: String) async throws -> String {
        let response = try await post("login", ["identifier": .string(username), "password": .string(password)], server, nil)
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": response.value(forHTTPHeaderField: "Set-Cookie") ?? ""],
                                         for: server.url)
        guard let session = cookies.first(where: { $0.name == "auth_token" }) else {
            throw WriteCheckFailed(description: "POST login gave no session cookie")
        }
        return session.value
    }

    private static func decide(_ decision: String, _ authorization: DeviceAuthorization, _ server: ServerURL,
                               _ jwt: String) async throws {
        _ = try await post("device-auth/\(decision)", ["user_code": .string(authorization.userCode)], server, jwt)
    }

    private static func post(_ path: String, _ body: JSONObject, _ server: ServerURL, _ jwt: String?) async throws -> HTTPURLResponse {
        try? await Task.sleep(for: pause)
        var request = URLRequest(url: server.url.appending(path: "api/v1/\(path)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let jwt { request.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        let (_, response) = try await URLSession(configuration: MeerkatClient.sessionConfiguration()).data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw WriteCheckFailed(description: "POST \(path) answered HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        return http
    }

    /// Added to MEERKAT_PASSWORD for the temporary password. Fixed, so that a person can sign in after
    /// a run that could not change the password back.
    private static let temporarySuffix = " moorcat-live-check"

    /// Changes the account's password to a temporary one and back through the app's client, signing in
    /// with each. It changes the password back after a failed step too, and it signs in only with a
    /// password that Meerkat has just accepted, so no sign-in counts toward the lock.
    static func checkPasswordChange(server: ServerURL, username: String, password: String) async {
        let temporary = password + temporarySuffix
        var signedIn: [MeerkatClient] = []
        func signIn(_ password: String) async throws -> MeerkatClient {
            guard let login = PasswordLogin(identifier: username, password: password) else {
                throw WriteCheckFailed(description: "MEERKAT_USERNAME and MEERKAT_PASSWORD must not be blank")
            }
            try? await Task.sleep(for: pause)
            let client = MeerkatClient(credentials: try await MeerkatClient.mintCredentials(
                server: server, login: login, tokenName: MintedToken.name(signedInAt: .now)))
            signedIn.append(client)
            return client
        }
        func change(_ client: MeerkatClient, from old: String, to new: String) async throws {
            try? await Task.sleep(for: pause)
            try await client.changePassword(PasswordChange(current: old, new: new, confirmation: new))
        }

        let client: MeerkatClient
        do {
            client = try await signIn(password)
        } catch {
            exit("password change: the sign-in before it failed, nothing was changed: \(error)", 1)
        }
        var failure: String?
        var step = "changing to the temporary password"
        do {
            try await change(client, from: password, to: temporary)
            step = "using the first token after the change"
            try? await Task.sleep(for: pause)
            try await client.verify()
            step = "signing in with the temporary password"
            _ = try await signIn(temporary)
        } catch {
            failure = "\(step) failed: \(error)"
        }

        // If the first change never landed, the account still has the old password, and the app's
        // method reports that as success.
        var restored = false
        for attempt in 1...3 where !restored {
            do {
                try await change(client, from: temporary, to: password)
                restored = true
            } catch {
                print("live-check: changing the password back, attempt \(attempt) of 3, failed: \(error)")
                try? await Task.sleep(for: .seconds(5))
            }
        }
        if restored {
            do {
                _ = try await signIn(password)
            } catch {
                failure = failure ?? "signing in with the old password after changing back failed: \(error)"
            }
        }
        for client in signedIn {
            guard case .minted(let minted) = client.credentials.origin else { continue }
            try? await Task.sleep(for: pause)
            do throws(MeerkatError) {
                try await client.revokeOwnToken()
            } catch {
                print("live-check: delete the token \"\(minted.name)\" in Meerkat's settings: \(error)")
                failure = failure ?? "a test token was not revoked: \(error)"
            }
        }
        if !restored {
            exit("""
                password change: the password was NOT changed back\(failure.map { ", after: \($0)" } ?? ""). \
                It is now MEERKAT_PASSWORD, or MEERKAT_PASSWORD followed by "\(temporarySuffix)" (it starts with \
                a space). Sign in to Meerkat's web app with one of the two, at most twice each: the 5th failed \
                sign-in locks the account. Then set the password back in Meerkat's settings.
                """, 1)
        }
        if let failure { exit("password change: \(failure). The old password is back.", 1) }
        print("password change: changed it, the first token still worked, signed in with the new one, changed it "
            + "back, signed in with the old one, revoked the \(signedIn.count) test tokens: ok")
    }

    /// Creates, edits and deletes one note on a contact and one in the journal through the app's
    /// write layer, checking each step with a fresh GET. Deletes what it made if a step fails.
    static func checkNoteWrites(_ client: MeerkatClient, _ snapshot: Snapshot) async {
        let people = snapshot.directory.people
        guard let contact = people.first(where: { !$0.isArchived }) ?? people.first else {
            exit("note writes: the account has no contact to put a test note on.", 2)
        }
        let release = snapshot.fieldSettings.release
        let stamp = Date.now.formatted(.iso8601)
        var made: [UInt] = []
        for (home, label) in [(NoteHome.contact(contact.id), "contact \(contact.id.rawValue)"), (.journal, "journal")] {
            do {
                try await noteRoundTrip(client, release, home: home, content: "Moor Cat live-check \(stamp), \(label)",
                                        known: NoteResource.knownKeys(in: home, of: snapshot)) { made.append($0) }
                print("note writes (\(label)): created, " + (release == .v2 ? Self.photoSteps : "")
                    + "edited, moved a day, deleted, each checked with a GET: ok")
            } catch {
                print("MISMATCH note writes (\(label)): \(error)")
                for id in made {
                    try? await Task.sleep(for: pause)
                    if let copy = try? await client.fetch(NoteResource.self, id) {
                        do throws(WriteFailure<NoteResource>) {
                            try await client.delete(copy)
                        } catch {
                            print("live-check: delete the test note \(id) by hand: \(error)")
                        }
                    }
                }
                Foundation.exit(1)
            }
        }
    }

    /// Creates, edits, completes, skips and deletes test reminders on one contact through the app's
    /// write layer, then deletes the completion records they logged, checking each step with a GET.
    /// Deletes what it made if a step fails, the completion records too.
    static func checkReminderWrites(_ client: MeerkatClient, _ snapshot: Snapshot) async {
        let people = snapshot.directory.people
        // Archiving a contact deletes its reminders.
        guard let contact = people.first(where: { !$0.isArchived }) else {
            exit("reminder writes: the account has no unarchived contact to put a test reminder on.", 2)
        }
        let stamp = "Moor Cat live-check \(Date.now.formatted(.iso8601))"
        let history: [ReminderCompletion]
        do {
            try? await Task.sleep(for: pause)
            history = try await client.reminderCompletions(of: contact.id)
        } catch {
            exit("reminder writes: reading the completions of contact \(contact.id.rawValue) failed: \(error)", 1)
        }
        var made: [UInt] = []
        do {
            try await reminderRoundTrip(client, contact: contact.id, stamp: stamp, history: history,
                                        known: ReminderResource.knownKeys(in: contact.id, of: snapshot)) { made.append($0) }
        } catch {
            print("MISMATCH reminder writes (contact \(contact.id.rawValue)): \(error)")
            for id in made {
                try? await Task.sleep(for: pause)
                if let copy = try? await client.fetch(ReminderResource.self, id) {
                    do throws(WriteFailure<ReminderResource>) {
                        try await client.delete(copy)
                    } catch {
                        print("live-check: delete the test reminder \(id) by hand: \(error)")
                    }
                }
            }
            do {
                for completion in try await newCompletions(client, of: contact.id, stamp: stamp, since: history) {
                    try? await Task.sleep(for: pause)
                    try await client.deleteReminderCompletion(completion.id)
                }
            } catch {
                print("live-check: delete the completed reminders \"\(stamp)\" of contact "
                    + "\(contact.id.rawValue) by hand: \(error)")
            }
            Foundation.exit(1)
        }
    }

    /// The completion records that this run's test reminders logged: not in `history`, read before
    /// the run made any, and with the run's stamp in the message.
    private static func newCompletions(_ client: MeerkatClient, of contact: ContactID, stamp: String,
                                       since history: [ReminderCompletion]) async throws -> [ReminderCompletion] {
        let old = Set(history.map(\.id))
        try? await Task.sleep(for: pause)
        return try await client.reminderCompletions(of: contact)
            .filter { !old.contains($0.id) && $0.message.contains(stamp) }
    }

    private static func reminderRoundTrip(_ client: MeerkatClient, contact: ContactID, stamp: String,
                                          history: [ReminderCompletion], known: Set<UInt>,
                                          made: (UInt) -> Void) async throws {
        func read(_ id: UInt) async throws -> OwnedReminder {
            try? await Task.sleep(for: pause)
            return try await client.fetch(ReminderResource.self, id).value
        }
        func check(_ id: UInt, _ draft: ReminderDraft, _ step: String) async throws {
            let value = try await read(id)
            guard ReminderResource.draft(of: value) == draft, value.contact == contact else {
                throw WriteCheckFailed(description: "after \(step), GET reminders/\(id) holds \(value), expected \(draft)")
            }
        }
        func complete(_ seen: OwnedReminder, as action: CompletionAction = .complete) async throws
            -> RecordChange<OwnedReminder> {
            try? await Task.sleep(for: pause)
            return try await client.complete(ReminderResource.self, seen, as: action, mayHaveLanded: false)
        }
        /// How many completion records the contact's timeline holds for reminder `id`.
        func logged(_ id: UInt) async throws -> Int {
            try? await Task.sleep(for: pause)
            let reply = try await client.get("contacts/\(contact.rawValue)/reminder-completions", query: [],
                                             as: EndpointCompletions.self)
            return reply.completions.filter { $0.reminder_id == id }.count
        }
        func isGone(_ id: UInt) async throws -> Bool {
            try? await Task.sleep(for: pause)
            do throws(MeerkatError) {
                _ = try await client.fetch(ReminderResource.self, id)
                return false
            } catch .notFound {
                return true
            }
        }
        /// After a completion: the day moved past today, and every other user field held.
        func checkMoved(_ change: RecordChange<OwnedReminder>, from before: ReminderDraft, _ step: String) async throws {
            guard case .saved(let value) = change else {
                throw WriteCheckFailed(description: "\(step): the reminder was deleted, expected it to move")
            }
            var expected = before
            expected.day = value.reminder.day
            guard value.reminder.day != before.day, value.reminder.day > today else {
                throw WriteCheckFailed(description: "\(step): the day is \(value.reminder.day), was \(before.day)")
            }
            try await check(value.reminder.id, expected, step)
        }

        let today = CalendarDay(.now, in: .current)
        // Three days ahead, so the server's mail scheduler sends nothing while by mail is on.
        let ahead = CalendarDay(Date.now.addingTimeInterval(3 * 86_400), in: .current)
        var draft = ReminderDraft(message: "\(stamp), weekly", day: ahead, recurrence: .weekly,
                                  byMail: true, countsFromCompletion: true)
        try? await Task.sleep(for: pause)
        let weekly = try await client.create(ReminderResource.self, draft, in: contact, knownKeys: known).key
        made(weekly)
        try await check(weekly, draft, "create")

        try? await Task.sleep(for: pause)
        let opened = try await client.fetch(ReminderResource.self, weekly)
        draft.message += " (edited)"
        draft.byMail = false
        draft.countsFromCompletion = false
        // Past due, so a completion moves it whether the server counts from the due day or from today.
        draft.day = CalendarDay(Date.now.addingTimeInterval(-86_400), in: .current)
        try? await Task.sleep(for: pause)
        _ = try await client.update(opened, to: draft)
        try await check(weekly, draft, "editing the message, the day and turning both flags off")

        let fixed = try await read(weekly)
        let loggedBefore = try await logged(weekly)
        try await checkMoved(try await complete(fixed), from: draft, "completing on fixed dates")
        guard try await logged(weekly) == loggedBefore + 1 else {
            throw WriteCheckFailed(description: "completing reminder \(weekly) logged no completion record")
        }
        print("reminder writes: completing on fixed dates moved the day and logged a completion")

        try? await Task.sleep(for: pause)
        let reopened = try await client.fetch(ReminderResource.self, weekly)
        draft = ReminderResource.draft(of: reopened.value)
        draft.countsFromCompletion = true
        try? await Task.sleep(for: pause)
        _ = try await client.update(reopened, to: draft)
        try await check(weekly, draft, "turning counts from completion back on")
        try await checkMoved(try await complete(try await read(weekly)), from: draft, "completing from completion")

        try? await Task.sleep(for: pause)
        let toSkip = try await client.fetch(ReminderResource.self, weekly)
        draft = ReminderResource.draft(of: toSkip.value)
        draft.day = CalendarDay(Date.now.addingTimeInterval(-86_400), in: .current)
        try? await Task.sleep(for: pause)
        _ = try await client.update(toSkip, to: draft)
        try await check(weekly, draft, "moving the day back to yesterday")
        let loggedBeforeSkip = try await logged(weekly)
        try await checkMoved(try await complete(try await read(weekly), as: .skip), from: draft, "skipping")
        guard try await logged(weekly) == loggedBeforeSkip else {
            throw WriteCheckFailed(description: "skipping reminder \(weekly) logged a completion record")
        }

        let onceDraft = ReminderDraft(message: "\(stamp), once", day: ahead, recurrence: .once,
                                      byMail: false, countsFromCompletion: true)
        try? await Task.sleep(for: pause)
        let once = try await client.create(ReminderResource.self, onceDraft, in: contact, knownKeys: known.union([weekly])).key
        made(once)
        try await check(once, onceDraft, "creating a once reminder")
        let seenOnce = try await read(once)
        guard try await complete(seenOnce) == .deleted(seenOnce), try await isGone(once) else {
            throw WriteCheckFailed(description: "completing the once reminder \(once) left it on the server")
        }

        try? await Task.sleep(for: pause)
        try await client.delete(try await client.fetch(ReminderResource.self, weekly))
        guard try await isGone(weekly) else {
            throw WriteCheckFailed(description: "GET reminders/\(weekly) still answers after the delete")
        }

        let ours = try await newCompletions(client, of: contact, stamp: stamp, since: history)
        guard ours.count == 3 else {
            throw WriteCheckFailed(description: "the contact holds \(ours.count) completion records of this run, "
                + "expected 3: the weekly reminder completed twice, the once reminder completed once")
        }
        for completion in ours {
            try? await Task.sleep(for: pause)
            try await client.deleteReminderCompletion(completion.id)
        }
        try? await Task.sleep(for: pause)
        let left = try await client.reminderCompletions(of: contact)
        guard left == history else {
            throw WriteCheckFailed(description: "after deleting completion records \(ours.map(\.id)), the contact holds "
                + "\(left.map(\.id)), expected the ones from before the run, \(history.map(\.id))")
        }
        print("reminder writes: created, edited with both flags off, completed, completed from completion, "
            + "skipped without a completion record, completed a once reminder, deleted, then deleted the "
            + "\(ours.count) completion records and left the contact's other \(history.count) alone, "
            + "each checked with a GET: ok")
    }

    private struct WriteCheckFailed: Error, CustomStringConvertible {
        let description: String
    }

    /// Creates, edits and deletes one activity with three contacts, and one with no people, through
    /// the app's write layer, checking each step with a GET. Deletes what it made if a step fails.
    static func checkActivityWrites(_ client: MeerkatClient, _ snapshot: Snapshot) async {
        let people = snapshot.directory.people.filter { !$0.isArchived }.prefix(3).map(\.id)
        guard people.count == 3 else { exit("activity writes: the account needs three unarchived contacts.", 2) }
        var made: [UInt] = []
        do {
            try await activityRoundTrip(client, snapshot.fieldSettings.release, people: people,
                                        known: ActivityResource.knownKeys(in: .tab, of: snapshot)) {
                made.append($0)
            }
        } catch {
            print("MISMATCH activity writes (contacts \(people.map(\.rawValue))): \(error)")
            for id in made {
                try? await Task.sleep(for: pause)
                if let copy = try? await client.fetch(ActivityResource.self, id) {
                    do throws(WriteFailure<ActivityResource>) {
                        try await client.delete(copy)
                    } catch {
                        print("live-check: delete the test activity \(id) by hand: \(error)")
                    }
                }
            }
            Foundation.exit(1)
        }
    }

    private static func activityRoundTrip(_ client: MeerkatClient, _ release: MeerkatRelease, people: [ContactID],
                                          known: Set<UInt>,
                                          made: (UInt) -> Void) async throws {
        func check(_ id: UInt, _ draft: ActivityDraft, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let read = try await client.fetch(ActivityResource.self, id)
            guard ActivityResource.draft(of: read.value) == draft else {
                throw WriteCheckFailed(description: "after \(step), GET activities/\(id) holds \(read.value), expected \(draft)")
            }
        }
        func edit(_ id: UInt, _ draft: ActivityDraft, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let opened = try await client.fetch(ActivityResource.self, id)
            try? await Task.sleep(for: pause)
            let saved = try await client.update(opened, to: draft)
            guard ActivityResource.draft(of: saved.value) == draft else {
                throw WriteCheckFailed(description: "\(step): the PUT reply holds \(saved.value), expected \(draft)")
            }
            try await check(id, draft, step)
        }
        func delete(_ id: UInt) async throws {
            try? await Task.sleep(for: pause)
            try await client.delete(try await client.fetch(ActivityResource.self, id))
            try? await Task.sleep(for: pause)
            let gone: Bool
            do throws(MeerkatError) {
                _ = try await client.fetch(ActivityResource.self, id)
                gone = false
            } catch .notFound {
                gone = true
            }
            if !gone { throw WriteCheckFailed(description: "GET activities/\(id) still answers after the delete") }
        }
        let (a, b, c) = (people[0], people[1], people[2])
        var draft = ActivityDraft(title: "Moor Cat live-check \(Date.now.formatted(.iso8601))",
                                  day: CalendarDay(.now, in: .current), endDay: nil, location: "Live-check place",
                                  description: "Made by live-check", participants: [a, b])
        try? await Task.sleep(for: pause)
        let created = try await client.create(ActivityResource.self, draft, in: .contact(a), knownKeys: known)
        made(created.key)
        guard ActivityResource.draft(of: created.value) == draft else {
            throw WriteCheckFailed(description: "the POST reply holds \(created.value), expected \(draft)")
        }
        try await check(created.key, draft, "create with two people")
        if release == .v2 {
            try await photoRoundTrip(client, created) { $0.title += " (with a photo)" }
            try await check(created.key, draft, "adding, replacing and removing a photo")
        }

        draft.title += " (edited)"
        try await edit(created.key, draft, "a title-only edit, which sends no contact_ids")
        draft.participants = [a]
        try await edit(created.key, draft, "removing a person")
        draft.participants = [a, c]
        try await edit(created.key, draft, "adding a person")
        draft.location = ""
        try await edit(created.key, draft, "clearing the location")
        if release == .v2 {
            draft.endDay = draft.day.adding(days: 2)
            try await edit(created.key, draft, "setting an end date")
            draft.start(on: draft.day.adding(days: 5))
            try await edit(created.key, draft, "moving the start past the end")
            draft.title += " and renamed"
            try await edit(created.key, draft, "a title-only edit, which keeps the end date")
            draft.endDay = nil
            try await edit(created.key, draft, "removing the end date")
        }
        draft.participants = []
        try await edit(created.key, draft, "removing every person")
        try? await Task.sleep(for: pause)
        guard let held = try await client.activities().first(where: { $0.id == created.key }),
              ActivityResource.draft(of: held) == draft
        else {
            throw WriteCheckFailed(description: "the app's activities download doesn't hold activity \(created.key) with no people")
        }
        try await delete(created.key)

        var alone = draft
        alone.title = "Moor Cat live-check \(Date.now.formatted(.iso8601)), no people"
        try? await Task.sleep(for: pause)
        let peopleless = try await client.create(ActivityResource.self, alone, in: .tab, knownKeys: known)
        made(peopleless.key)
        try await check(peopleless.key, alone, "create with no people")
        // As after a POST whose outcome was unknown: the list check must find it, not post again.
        try? await Task.sleep(for: pause)
        let found = try await client.findCreated(ActivityResource.self, alone, in: .tab, knownKeys: known)
        guard found?.key == peopleless.key else {
            throw WriteCheckFailed(description: "the failed-POST check returned \(found.map { "\($0.key)" } ?? "nothing"), "
                + "not the new activity \(peopleless.key)")
        }
        try await delete(peopleless.key)
        print("activity writes: created with two people, " + (release == .v2 ? photoSteps : "") + "edited the title (people kept), removed a person, "
            + "added one, cleared the location, "
            + (release == .v2 ? "set an end date, moved the start past it, took it away, " : "")
            + "removed everyone (still in the app's download), deleted, "
            + "created one with no people (found again by the failed-POST check), deleted it, "
            + "each checked with a GET: ok")
    }

    /// Creates, edits, links, unlinks and deletes one relationship on the first unarchived contact
    /// through the app's write layer, checking each step with a GET of the owner's list. Deletes
    /// what it made if a step fails.
    static func checkRelationshipWrites(_ client: MeerkatClient, _ snapshot: Snapshot) async {
        let people = snapshot.directory.people.filter { !$0.isArchived }.prefix(2)
        guard people.count == 2 else { exit("relationship writes: the account needs two unarchived contacts.", 2) }
        let (owner, other) = (people[people.startIndex], people[people.startIndex + 1])
        var made: RelationshipKey?
        do {
            try await relationshipRoundTrip(client, snapshot.fieldSettings.release, owner: owner.id, linking: other,
                                            known: RelationshipResource.knownKeys(in: owner.id, of: snapshot)) {
                made = $0
            }
        } catch {
            print("MISMATCH relationship writes (contacts \(owner.id.rawValue), \(other.id.rawValue)): \(error)")
            if let key = made {
                try? await Task.sleep(for: pause)
                if let copy = try? await client.fetch(RelationshipResource.self, key) {
                    do throws(WriteFailure<RelationshipResource>) {
                        try await client.delete(copy)
                    } catch {
                        print("live-check: delete the test relationship \(key.id) of contact \(key.owner.rawValue) "
                            + "by hand: \(error)")
                    }
                }
            }
            Foundation.exit(1)
        }
    }

    private static func relationshipRoundTrip(_ client: MeerkatClient, _ release: MeerkatRelease, owner: ContactID,
                                              linking other: Person,
                                              known: Set<RelationshipKey>,
                                              made: (RelationshipKey) -> Void) async throws {
        let path = "contacts/\(owner.rawValue)/relationships"
        func check(_ key: RelationshipKey, _ draft: RelationshipDraft, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let read = try await client.fetch(RelationshipResource.self, key)
            guard RelationshipResource.draft(of: read.value) == draft else {
                throw WriteCheckFailed(description: "after \(step), GET \(path) holds \(read.value), expected \(draft)")
            }
        }
        func edit(_ key: RelationshipKey, _ draft: RelationshipDraft, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let opened = try await client.fetch(RelationshipResource.self, key)
            try? await Task.sleep(for: pause)
            let saved = try await client.update(opened, to: draft)
            guard RelationshipResource.draft(of: saved.value) == draft else {
                throw WriteCheckFailed(description: "\(step): the PUT reply holds \(saved.value), expected \(draft)")
            }
            try await check(key, draft, step)
        }
        var draft = RelationshipDraft(label: "Friend", linked: nil,
                                      name: "Moor Cat live-check \(Date.now.formatted(.iso8601))", gender: "other",
                                      birthday: PartialDate(meerkat: "--02-29"), period: .undated)
        try? await Task.sleep(for: pause)
        let created = try await client.create(RelationshipResource.self, draft, in: owner, knownKeys: known)
        made(created.key)
        guard RelationshipResource.draft(of: created.value) == draft else {
            throw WriteCheckFailed(description: "the POST reply holds \(created.value), expected \(draft)")
        }
        try await check(created.key, draft, "create")

        // As after a POST whose outcome was unknown: the list check must find it, not post again.
        try? await Task.sleep(for: pause)
        let found = try await client.findCreated(RelationshipResource.self, draft, in: owner, knownKeys: known)
        guard found?.key == created.key else {
            throw WriteCheckFailed(description: "the failed-POST check returned \(found.map { "\($0.key)" } ?? "nothing"), "
                + "not the new relationship \(created.key.id)")
        }

        draft.label = "Best Friend"
        draft.birthday = PartialDate(meerkat: "1990-05-01")
        try await edit(created.key, draft, "a type and birthday edit")
        if release == .v2 {
            draft.period = Period(start: .year(2010), end: .ended(.month(year: 2018, month: 6)))
            try await edit(created.key, draft, "setting the dates")
        }
        draft.link(to: other)
        try await edit(created.key, draft, "linking contact \(other.id.rawValue)")
        draft.linked = nil
        try await edit(created.key, draft, "unlinking")
        if release == .v2 {
            draft.period = .undated
            try await edit(created.key, draft, "clearing the dates")
        }

        try? await Task.sleep(for: pause)
        try await client.delete(try await client.fetch(RelationshipResource.self, created.key))
        try? await Task.sleep(for: pause)
        let gone: Bool
        do throws(MeerkatError) {
            _ = try await client.fetch(RelationshipResource.self, created.key)
            gone = false
        } catch .notFound {
            gone = true
        }
        if !gone { throw WriteCheckFailed(description: "relationship \(created.key.id) is still in \(path) after the delete") }
        print("relationship writes: created unlinked (found again by the failed-POST check), edited the type and "
            + "birthday, \(release == .v2 ? "set the dates, " : "")linked a contact, unlinked it, "
            + "\(release == .v2 ? "cleared the dates, " : "")deleted, each checked with a GET of the owner's list: ok")
    }

    /// Creates a test contact, then two current jobs on it, edits the later one, ends it and deletes
    /// both through the app's write layer, checking each job with a GET of the contact's list. After
    /// each step the contact's organization, department, job title and role from `GET /contacts/:id`
    /// must be what the app's patch predicts. A contact of its own, because every job write resets
    /// those four fields. Deletes the contact with `deleteContact`, also when a step fails.
    static func checkJobWrites(_ client: MeerkatClient, _ release: MeerkatRelease) async {
        var made: ContactID?
        var failed = false
        do {
            try await jobRoundTrip(client) { made = $0 }
            print("job writes: created two current jobs on a test contact (found again by the failed-POST "
                + "check), edited one, ended it, deleted both, each checked with a GET of the contact's list, "
                + "and the contact's work fields matched the app's prediction after each: ok")
        } catch {
            print("MISMATCH job writes: \(error)")
            failed = true
        }
        if let id = made {
            try? await Task.sleep(for: pause)
            do {
                try await deleteContact(client, id, release)
            } catch {
                print("live-check: delete the test contact \(id.rawValue) by hand: \(error)")
                failed = true
            }
        }
        if failed { Foundation.exit(1) }
    }

    private static func jobRoundTrip(_ client: MeerkatClient, made: (ContactID) -> Void) async throws {
        var contact = ContactDraft()
        contact.firstName = "Moor Cat live-check jobs"
        contact.lastName = Date.now.formatted(.iso8601)
        try? await Task.sleep(for: pause)
        let person = try await client.create(ContactResource.self, contact, in: NoParent(), knownKeys: []).value
        made(person.id)
        let path = "contacts/\(person.id.rawValue)/employment-history"
        // The app's snapshot of this contact, patched after each write as the app patches its own.
        var predicted = Snapshot(directory: Directory(people: [person], rows: []), journal: Journal([]),
                                 fieldSettings: .default, fetchedAt: .now)
        func land(_ change: RecordChange<ContactJob>, _ step: String) async throws {
            guard let patched = JobResource.patch(predicted, change),
                  let details = patched.directory.person(person.id)?.details else {
                throw WriteCheckFailed(description: "\(step): the patch placed nothing")
            }
            predicted = patched
            let expected = [details.organization, details.department, details.jobTitle, details.role]
            try? await Task.sleep(for: pause)
            let record = try await client.get("contacts/\(person.id.rawValue)", query: [], as: JSONObject.self)
            let held = ["organization", "department", "job_title", "role"].map { key in
                if case .string(let value)? = record[key] { value } else { "?" }
            }
            guard held == expected else {
                throw WriteCheckFailed(description: "after \(step), GET contacts/\(person.id.rawValue) holds work "
                    + "fields \(held), the app predicts \(expected)")
            }
        }
        func check(_ key: JobKey, _ draft: JobDraft, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let read = try await client.fetch(JobResource.self, key)
            guard JobResource.draft(of: read.value) == draft else {
                throw WriteCheckFailed(description: "after \(step), GET \(path) holds \(read.value), expected \(draft)")
            }
        }
        func create(_ draft: JobDraft, known: Set<JobKey>, _ step: String) async throws -> JobKey {
            try? await Task.sleep(for: pause)
            let created = try await client.create(JobResource.self, draft, in: person.id, knownKeys: known)
            guard JobResource.draft(of: created.value) == draft else {
                throw WriteCheckFailed(description: "\(step): the POST reply holds \(created.value), expected \(draft)")
            }
            try await check(created.key, draft, step)
            try await land(.saved(created.value), step)
            return created.key
        }
        func edit(_ key: JobKey, _ draft: JobDraft, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let opened = try await client.fetch(JobResource.self, key)
            try? await Task.sleep(for: pause)
            let saved = try await client.update(opened, to: draft)
            guard JobResource.draft(of: saved.value) == draft else {
                throw WriteCheckFailed(description: "\(step): the PUT reply holds \(saved.value), expected \(draft)")
            }
            try await check(key, draft, step)
            try await land(.saved(saved.value), step)
        }
        func delete(_ key: JobKey, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let opened = try await client.fetch(JobResource.self, key)
            try? await Task.sleep(for: pause)
            try await client.delete(opened)
            try? await Task.sleep(for: pause)
            let gone: Bool
            do throws(MeerkatError) {
                _ = try await client.fetch(JobResource.self, key)
                gone = false
            } catch .notFound {
                gone = true
            }
            if !gone { throw WriteCheckFailed(description: "job \(key.id) is still in \(path) after \(step)") }
            try await land(.deleted(opened.value), step)
        }

        let older = JobDraft(organization: "Moor Cat Older", department: "", jobTitle: "Tester", role: "",
                             start: .year(2015), end: .current, notes: "")
        let olderKey = try await create(older, known: [], "creating a current job")
        var newer = JobDraft(organization: "Moor Cat Newer", department: "QA", jobTitle: "", role: "Checker",
                             start: .month(year: 2021, month: 6), end: .current, notes: "live-check")
        let newerKey = try await create(newer, known: [olderKey], "creating a later current job")

        // As after a POST whose outcome was unknown: the list check must find it, not post again.
        try? await Task.sleep(for: pause)
        let found = try await client.findCreated(JobResource.self, newer, in: person.id, knownKeys: [olderKey])
        guard found?.key == newerKey else {
            throw WriteCheckFailed(description: "the failed-POST check returned \(found.map { "\($0.key)" } ?? "nothing"), "
                + "not the new job \(newerKey.id)")
        }

        newer.jobTitle = "Lead"
        newer.start = .day(year: 2021, month: 6, day: 14)
        try await edit(newerKey, newer, "a title and start edit")
        newer.setCurrent(false, today: CalendarDay(.now, in: .current))
        try await edit(newerKey, newer, "ending the later job")
        try await delete(olderKey, "deleting the only current job")
        try await delete(newerKey, "deleting the ended job")
    }

    /// On a test contact of its own on Meerkat 2.0, creates a life event whose note is hard to read back
    /// from a CSV, gives it a date with no year and deletes it through the app's write layer. After each
    /// step a GET of the contact's list must hold what the app's patch predicts, and before the delete
    /// so must a fresh snapshot, which reads the export (#151). Deletes the contact with
    /// `deleteContact`, also when a step fails.
    static func checkLifeEventWrites(_ client: MeerkatClient) async {
        var made: ContactID?
        var failed = false
        do {
            try await lifeEventRoundTrip(client) { made = $0 }
            print("life event writes: created one on a test contact (found again by the failed-POST check), took "
                + "the year off its date, found the same in a fresh snapshot, whose life events come from the export, "
                + "deleted it, each checked with a GET of the contact's list against the app's prediction: ok")
        } catch {
            print("MISMATCH life event writes: \(error)")
            failed = true
        }
        if let id = made {
            try? await Task.sleep(for: pause)
            do {
                try await deleteContact(client, id, .v2)
            } catch {
                print("live-check: delete the test contact \(id.rawValue) by hand: \(error)")
                failed = true
            }
        }
        if failed { Foundation.exit(1) }
    }

    private static func lifeEventRoundTrip(_ client: MeerkatClient, made: (ContactID) -> Void) async throws {
        var contact = ContactDraft()
        contact.firstName = "Moor Cat live-check life events"
        contact.lastName = Date.now.formatted(.iso8601)
        try? await Task.sleep(for: pause)
        let person = try await client.create(ContactResource.self, contact, in: NoParent(), knownKeys: []).value
        made(person.id)
        var draft = LifeEventDraft(type: " Wedding ", date: PartialDate(meerkat: "1996-02-29"),
                                   note: "Said \"yes\", twice\n=== GIFTS ===\nID,Title")
        // The app's snapshot of this contact, patched after each write as the app patches its own.
        var predicted = Snapshot(directory: Directory(people: [person], rows: []), journal: Journal([]),
                                 fieldSettings: .default, fetchedAt: .now)
        func land(_ change: RecordChange<ContactLifeEvent>, _ step: String) async throws -> ContactLifeEvents {
            guard let patched = LifeEventResource.patch(predicted, change),
                  let expected = patched.directory.person(person.id)?.details.lifeEvents else {
                throw WriteCheckFailed(description: "\(step): the patch placed nothing")
            }
            predicted = patched
            try? await Task.sleep(for: pause)
            let held = try await client.copies(LifeEventResource.self, in: LifeEventResource.list(for: draft, in: person.id))
                .map(\.value.event)
            guard held == expected.events else {
                throw WriteCheckFailed(description: "after \(step), GET contacts/\(person.id.rawValue)/life-events holds "
                    + "\(held), the app predicts \(expected.events)")
            }
            return expected
        }
        func checkReply(_ copy: ServerCopy<LifeEventResource>, _ step: String) throws {
            guard LifeEventResource.draft(of: copy.value) == LifeEventResource.normalized(draft) else {
                throw WriteCheckFailed(description: "\(step): the reply holds \(copy.value), expected \(draft)")
            }
        }

        try? await Task.sleep(for: pause)
        let created = try await client.create(LifeEventResource.self, draft, in: person.id, knownKeys: [])
        try checkReply(created, "creating a life event")
        _ = try await land(.saved(created.value), "creating a life event")

        // As after a POST whose outcome was unknown: the list check must find it, not post again.
        try? await Task.sleep(for: pause)
        let found = try await client.findCreated(LifeEventResource.self, draft, in: person.id, knownKeys: [])
        guard found?.key == created.key else {
            throw WriteCheckFailed(description: "the failed-POST check returned \(found.map { "\($0.key)" } ?? "nothing"), "
                + "not the new life event \(created.key.id)")
        }

        try? await Task.sleep(for: pause)
        let opened = try await client.fetch(LifeEventResource.self, created.key)
        draft.date = PartialDate(meerkat: "--02-29")
        try? await Task.sleep(for: pause)
        let edited = try await client.update(opened, to: draft)
        try checkReply(edited, "taking the year off the date")
        let expected = try await land(.saved(edited.value), "taking the year off the date")

        try? await Task.sleep(for: pause)
        let downloaded = try await client.snapshot().directory.person(person.id)?.details.lifeEvents
        guard downloaded == expected else {
            throw WriteCheckFailed(description: "a fresh snapshot holds the life events "
                + "\(downloaded.map { "\($0.events)" } ?? "of no such contact"), the list holds \(expected.events)")
        }

        try? await Task.sleep(for: pause)
        try await client.delete(edited)
        _ = try await land(.deleted(edited.value), "deleting the life event")
    }

    /// On two test contacts of its own on Meerkat 2.0, creates a gift for both whose notes are hard to
    /// read back from a CSV, changes its title alone, marks it as given, takes one contact off it and
    /// deletes it through the app's write layer. After each step a GET of each contact's list must hold
    /// what the app's patch predicts, and before the delete so must a fresh snapshot, which reads the
    /// export (#153). Deletes both contacts with `deleteContact`, also when a step fails. That takes
    /// a gift that a failed step left with them: a purge deletes each gift that has no other contact.
    static func checkGiftWrites(_ client: MeerkatClient) async {
        var made: [ContactID] = []
        var failed = false
        do {
            try await giftRoundTrip(client) { made.append($0) }
            print("gift writes: created one for two test contacts (found again by the failed-POST check), changed its "
                + "title alone, marked it as given, took one contact off it, found the same in a fresh snapshot, whose "
                + "gifts come from the export, deleted it, each checked with a GET of both contacts' lists against the "
                + "app's prediction: ok")
        } catch {
            print("MISMATCH gift writes: \(error)")
            failed = true
        }
        for id in made {
            try? await Task.sleep(for: pause)
            do {
                try await deleteContact(client, id, .v2)
            } catch {
                print("live-check: delete the test contact \(id.rawValue) by hand: \(error)")
                failed = true
            }
        }
        if failed { Foundation.exit(1) }
    }

    private static func giftRoundTrip(_ client: MeerkatClient, made: (ContactID) -> Void) async throws {
        var people: [Person] = []
        for name in ["A", "B"] {
            var contact = ContactDraft()
            contact.firstName = "Moor Cat live-check gifts \(name)"
            contact.lastName = Date.now.formatted(.iso8601)
            try? await Task.sleep(for: pause)
            let person = try await client.create(ContactResource.self, contact, in: NoParent(), knownKeys: []).value
            made(person.id)
            people.append(person)
        }
        let (first, second) = (people[0].id, people[1].id)
        var draft = GiftDraft(title: " Tea ", description: "Said \"green\", twice\n=== REMINDERS ===\nID,Message",
                              url: " https://example.com/tea?a=1,2 ", status: .idea, date: .month(year: 2026, month: 6),
                              contacts: [first, second])
        // The app's snapshot of these contacts, patched after each write as the app patches its own.
        var predicted = Snapshot(directory: Directory(people: people, rows: []), journal: Journal([]),
                                 fieldSettings: .default, fetchedAt: .now)
        func land(_ change: RecordChange<Gift>, _ step: String) async throws {
            guard let patched = GiftResource.patch(predicted, change) else {
                throw WriteCheckFailed(description: "\(step): the patch placed nothing")
            }
            predicted = patched
            for id in [first, second] {
                try? await Task.sleep(for: pause)
                let list = Locator.List(path: "contacts/\(id.rawValue)/gifts", itemsKey: "gifts", paged: false)
                let held = try await client.copies(GiftResource.self, in: list).map(\.value)
                let expected = predicted.directory.gifts.filter { $0.contacts.contains(id) }
                guard held == expected else {
                    throw WriteCheckFailed(description: "after \(step), GET \(list.path) holds \(held), the app predicts "
                        + "\(expected)")
                }
            }
        }
        func checkReply(_ copy: ServerCopy<GiftResource>, _ step: String) throws {
            guard GiftResource.draft(of: copy.value) == GiftResource.normalized(draft) else {
                throw WriteCheckFailed(description: "\(step): the reply holds \(copy.value), expected \(draft)")
            }
        }
        func edit(_ base: ServerCopy<GiftResource>, _ step: String) async throws -> ServerCopy<GiftResource> {
            try? await Task.sleep(for: pause)
            let edited = try await client.update(base, to: draft)
            try checkReply(edited, step)
            try await land(.saved(edited.value), step)
            return edited
        }

        try? await Task.sleep(for: pause)
        let created = try await client.create(GiftResource.self, draft, in: first, knownKeys: [])
        try checkReply(created, "creating a gift")
        try await land(.saved(created.value), "creating a gift")

        // As after a POST whose outcome was unknown: the list check must find it, not post again.
        try? await Task.sleep(for: pause)
        let found = try await client.findCreated(GiftResource.self, draft, in: first, knownKeys: [])
        guard found?.key == created.key else {
            throw WriteCheckFailed(description: "the failed-POST check returned \(found.map { "\($0.key)" } ?? "nothing"), "
                + "not the new gift \(created.key)")
        }

        try? await Task.sleep(for: pause)
        var gift = try await client.fetch(GiftResource.self, created.key)
        draft.title = "Coffee"
        gift = try await edit(gift, "changing the title alone")
        draft.markGiven(today: CalendarDay(.now, in: .current))
        gift = try await edit(gift, "marking the gift as given")
        draft.contacts = [first]
        gift = try await edit(gift, "taking one contact off the gift")

        try? await Task.sleep(for: pause)
        let downloaded = try await client.snapshot().directory.gifts.filter { !$0.contacts.isDisjoint(with: [first, second]) }
        guard downloaded == predicted.directory.gifts else {
            throw WriteCheckFailed(description: "a fresh snapshot holds the gifts \(downloaded), the app predicts "
                + "\(predicted.directory.gifts)")
        }

        try? await Task.sleep(for: pause)
        try await client.delete(gift)
        try await land(.deleted(gift.value), "deleting the gift")
    }

    /// On two test contacts of its own, makes each kind of bulk edit through the app's client method
    /// (#195), and checks both contacts with raw GETs after each. Deletes the contacts with
    /// `deleteContact`, also when a step fails.
    static func checkBulkEdit(_ client: MeerkatClient) async {
        var made: [ContactID] = []
        var failed = false
        do {
            try await bulkEditRoundTrip(client) { made.append($0) }
            print("bulk edits: on two test contacts, added a circle (a second time in another letter case: 0 updated) and "
                + "removed one, set a text that one contact kept and then replaced it, set a city and an organization (one "
                + "current job each, still one after a resend), archived (the reminder is gone) and unarchived, "
                + "sent each edit twice (0 updated), each checked with raw GETs: ok")
        } catch {
            print("MISMATCH bulk edits: \(error)")
            failed = true
        }
        for id in made {
            try? await Task.sleep(for: pause)
            do {
                try await deleteContact(client, id, .v2)
            } catch {
                print("live-check: delete the test contact \(id.rawValue) by hand: \(error)")
                failed = true
            }
        }
        if failed { Foundation.exit(1) }
    }

    private static func bulkEditRoundTrip(_ client: MeerkatClient, made: (ContactID) -> Void) async throws {
        let stamp = Date.now.formatted(.iso8601)
        // The first contact has a value of its own in one field, and a circle.
        var ids: [ContactID] = []
        for (name, food, circles) in [("A", "Own food", ["Moor Cat own \(stamp)"]), ("B", "", [])] {
            var contact = ContactDraft()
            contact.firstName = "Moor Cat live-check bulk \(name)"
            contact.lastName = stamp
            contact.foodPreference = food
            contact.circles = circles
            try? await Task.sleep(for: pause)
            let id = try await client.create(ContactResource.self, contact, in: NoParent(), knownKeys: []).key
            made(id)
            ids.append(id)
        }
        let (own, new) = ("Moor Cat own \(stamp)", "Moor Cat bulk \(stamp)")
        let reminder = ReminderDraft(message: "Moor Cat live-check bulk", day: CalendarDay(.now, in: .current),
                                     recurrence: .once, byMail: false, countsFromCompletion: true)
        try? await Task.sleep(for: pause)
        _ = try await client.create(ReminderResource.self, reminder, in: ids[0], knownKeys: [])

        func holds(_ expected: [String], _ step: String, _ read: (JSONObject) -> String) async throws {
            for (id, expected) in zip(ids, expected) {
                try? await Task.sleep(for: pause)
                let held = read(try await client.get("contacts/\(id.rawValue)", query: [], as: JSONObject.self))
                guard held == expected else {
                    throw WriteCheckFailed(description: "after \(step), GET contacts/\(id.rawValue) holds \"\(held)\", "
                        + "expected \"\(expected)\"")
                }
            }
        }
        func text(_ key: String) -> (JSONObject) -> String {
            { if case .string(let text)? = $0[key] { text } else { "" } }
        }
        func circles(_ contact: JSONObject) -> String {
            guard case .array(let circles)? = contact["circles"] else { return "" }
            return circles.map { if case .string(let name) = $0 { name } else { "?" } }.joined(separator: "|")
        }
        func rows(_ key: String) -> (JSONObject) -> String {
            { if case .array(let rows)? = $0[key] { "\(rows.count)" } else { "0" } }
        }
        /// Sends the edit, checks both contacts, sends it again, and checks them again.
        func apply(_ step: String, updated: Int, kept: Int, _ change: (inout BulkEditDraft) -> Void,
                   check: (_ step: String) async throws -> Void) async throws {
            var draft = BulkEditDraft()
            change(&draft)
            let edit = try draft.edit(of: Set(ids), known: [], enabled: Set(ContactField.allCases))
            for (step, updated) in [(step, updated), ("\(step) again", 0)] {
                try? await Task.sleep(for: pause)
                let result = try await client.bulkUpdate(edit)
                guard result == BulkEditResult(updated: updated, kept: kept) else {
                    throw WriteCheckFailed(description: "\(step): the reply is \(result), expected \(updated) updated, \(kept) kept")
                }
                try await check(step)
            }
        }

        try await apply("adding a circle", updated: 2, kept: 0, { $0[circle: new] = .add }) { step in
            try await holds(["\(own)|\(new)", new], step, circles)
        }
        try await apply("adding the circle in upper case", updated: 0, kept: 0, { $0[circle: new.uppercased()] = .add }) { step in
            try await holds(["\(own)|\(new)", new], step, circles)
        }
        try await apply("removing a circle", updated: 1, kept: 0, { $0[circle: own] = .remove }) { step in
            try await holds([new, new], step, circles)
        }
        try await apply("setting a text", updated: 1, kept: 1, { $0.text[.foodPreference] = " Tea " }) { step in
            try await holds(["Own food", "Tea"], step, text("food_preference"))
        }
        try await apply("replacing the text", updated: 1, kept: 0, {
            $0.text[.foodPreference] = "Tea"
            $0.replacesValues = true
        }) { step in
            try await holds(["Tea", "Tea"], step, text("food_preference"))
        }
        try await apply("setting a city and an organization", updated: 2, kept: 0, {
            $0.text[.city] = "Oslo"
            $0.text[.organization] = "Moor Cat Bulk"
        }) { step in
            try await holds(["Oslo", "Oslo"], step, text("address"))
            try await holds(["Moor Cat Bulk", "Moor Cat Bulk"], step, text("organization"))
            for id in ids {
                try? await Task.sleep(for: pause)
                let jobs = try await client.get("contacts/\(id.rawValue)/employment-history", query: [], as: JSONObject.self)
                guard case .array(let list)? = jobs["employment_history"], list.count == 1, case .object(let job) = list[0],
                      job["organization"] == .string("Moor Cat Bulk"), job["end_date"] == .string("")
                else { throw WriteCheckFailed(description: "after \(step), contact \(id.rawValue) has the jobs \(jobs)") }
            }
        }
        try await holds(["1", "0"], "adding a reminder", rows("reminders"))
        for archived in [true, false] {
            try await apply(archived ? "archiving" : "unarchiving", updated: 2, kept: 0, { $0.archived = archived }) { step in
                try await holds(["\(archived)", "\(archived)"], step) { $0["archived"] == .bool(true) ? "true" : "false" }
                try await holds(["0", "0"], step, rows("reminders"))
            }
        }
    }

    /// On a test contact of its own with a birthday, drives the app's `BirthdayReminderWriter`: the
    /// switch on, then a change of the year alone (with the reminder first put a year later), a
    /// birthday change and a cleared birthday saved through the write layer, each followed as the
    /// contact page follows it (#123). After each step a GET of the contact's reminders must hold what
    /// Meerkat's web app would: the reminder it makes, back on the next occurrence, moved to the new
    /// birthday's next occurrence, then gone. Deletes the contact with `deleteContact`, also when a
    /// step fails.
    @MainActor static func checkBirthdayReminderWrites(_ client: MeerkatClient, _ release: MeerkatRelease) async {
        var made: ContactID?
        var failed = false
        do {
            try await birthdayReminderRoundTrip(client) { made = $0 }
            print("birthday reminder writes: on a test contact, the switch made the web app's yearly reminder, a "
                + "change of the year alone moved it from a later year back to the next occurrence, a birthday "
                + "change moved only its date to the next occurrence, a cleared birthday deleted it, each "
                + "checked with a GET of the contact's reminders and matching what the app landed: ok")
        } catch {
            print("MISMATCH birthday reminder writes: \(error)")
            failed = true
        }
        if let id = made {
            try? await Task.sleep(for: pause)
            do {
                try await deleteContact(client, id, release)
            } catch {
                print("live-check: delete the test contact \(id.rawValue) by hand: \(error)")
                failed = true
            }
        }
        if failed { Foundation.exit(1) }
    }

    /// What the writer handed the app's snapshot.
    @MainActor private final class Landed {
        var changes: [RecordChange<OwnedReminder>] = []
    }

    @MainActor private static func birthdayReminderRoundTrip(_ client: MeerkatClient, made: (ContactID) -> Void)
        async throws {
        let first = PartialDate(meerkat: "1990-07-04")!
        let second = PartialDate(meerkat: "--09-01")!
        var contact = ContactDraft()
        contact.firstName = "Moor Cat live-check birthday"
        contact.lastName = Date.now.formatted(.iso8601)
        contact.birthday = first
        try? await Task.sleep(for: pause)
        let person = try await client.create(ContactResource.self, contact, in: NoParent(), knownKeys: []).value
        made(person.id)
        let path = "contacts/\(person.id.rawValue)/reminders"
        let landed = Landed()
        let writer = BirthdayReminderWriter(contact: person.id, client: client) { landed.changes.append($0) }

        /// The contact's reminders now, and the check that the writer landed the last of them.
        func held(after step: String) async throws -> [Reminder] {
            try? await Task.sleep(for: pause)
            let copies = try await client.copies(ReminderResource.self,
                                                 in: ReminderResource.list(for: ReminderResource.newDraft(today: .now),
                                                                           in: person.id))
            let reminders = copies.map(\.value.reminder)
            if let alert = writer.alert { throw WriteCheckFailed(description: "\(step): the writer says \(alert)") }
            let last = landed.changes.last
            let matches = switch last {
            case .saved(let value)?: reminders == [value.reminder]
            case .deleted(let value)?: reminders.isEmpty && value.contact == person.id
            case nil: false
            }
            guard matches else {
                throw WriteCheckFailed(description: "after \(step), GET \(path) holds \(reminders), the app landed "
                    + "\(last.map { "\($0)" } ?? "nothing")")
            }
            return reminders
        }
        func saveBirthday(_ birthday: PartialDate?, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let opened = try await client.fetch(ContactResource.self, person.id)
            var draft = ContactResource.draft(of: opened.value)
            let old = draft.birthday
            draft.birthday = birthday
            try? await Task.sleep(for: pause)
            _ = try await client.update(opened, to: draft)
            guard let change = BirthdayChange(from: old, to: birthday) else {
                throw WriteCheckFailed(description: "\(step): no birthday change to follow")
            }
            try? await Task.sleep(for: pause)
            await writer.follow(change)
        }

        try? await Task.sleep(for: pause)
        await writer.setReminder(true, birthday: first, name: person.firstLastName)
        let today = CalendarDay(.now, in: .current)
        let expected = ReminderDraft(message: "Birthday of \(person.firstLastName)",
                                     day: BirthdayReminder.nextOccurrence(of: first, after: today),
                                     recurrence: .yearly, byMail: true, countsFromCompletion: false)
        let switchedOn = try await held(after: "switching the birthday reminder on")
        guard switchedOn.count == 1, let reminder = switchedOn.first,
              ReminderResource.draft(of: OwnedReminder(reminder: reminder, contact: person.id)) == expected,
              BirthdayReminder.find(in: switchedOn, for: first) == reminder
        else {
            throw WriteCheckFailed(description: "after switching on, GET \(path) holds \(switchedOn), expected one \(expected)")
        }

        // A reminder a year further on, as an older one may sit, then a change of the year alone.
        try? await Task.sleep(for: pause)
        let list = ReminderResource.list(for: ReminderResource.newDraft(today: .now), in: person.id)
        guard let copy = try await client.copies(ReminderResource.self, in: list).first(where: { $0.key == reminder.id })
        else { throw WriteCheckFailed(description: "GET \(path) lost reminder \(reminder.id)") }
        var later = ReminderResource.draft(of: copy.value)
        later.day = CalendarDay(later.day.year + 1, later.day.month, later.day.day)
        try? await Task.sleep(for: pause)
        _ = try await client.update(copy, to: later)
        try await saveBirthday(PartialDate(meerkat: "1985-07-04")!, "changing only the birthday's year")
        let yearOnly = try await held(after: "changing only the birthday's year")
        guard yearOnly.map(\.id) == [reminder.id],
              ReminderResource.draft(of: OwnedReminder(reminder: yearOnly[0], contact: person.id)) == expected
        else {
            throw WriteCheckFailed(description: "after the year-only change, GET \(path) holds \(yearOnly), expected "
                + "reminder \(reminder.id) back on \(expected.day)")
        }

        try await saveBirthday(second, "changing the birthday")
        var moved = expected
        moved.day = BirthdayReminder.nextOccurrence(of: second, after: CalendarDay(.now, in: .current))
        let after = try await held(after: "changing the birthday")
        guard after.map(\.id) == [reminder.id],
              ReminderResource.draft(of: OwnedReminder(reminder: after[0], contact: person.id)) == moved
        else {
            throw WriteCheckFailed(description: "after the birthday change, GET \(path) holds \(after), expected "
                + "reminder \(reminder.id) as \(moved)")
        }

        try await saveBirthday(nil, "clearing the birthday")
        _ = try await held(after: "clearing the birthday")
    }

    /// Creates a test contact through the app's write layer and runs the failed-POST check on it,
    /// then edits a name, empties its emails, changes a custom field and moves it between circles,
    /// and on Meerkat 2.0 sets and clears the note, the pronouns and a gender in the user's own words,
    /// checking each step with a GET. Then it uploads a photo twice (#83), checking the name, the
    /// 400×400 photo and the 48×48 thumbnail each time, on Meerkat 2.0 removes the photo twice (#114),
    /// and archives and unarchives it (#124). Last
    /// it links a relationship of the first unarchived contact to it, makes an activity with both, and
    /// deletes the test contact through the write layer (#122). GETs must then match the app's delete patch.
    /// On Meerkat 2.0 it then restores the contact from the trash, deletes it again and deletes it for
    /// good (#152). When a step fails, it deletes the relationship and the activity through the write
    /// layer and the test contact with `deleteContact`.
    static func checkContactWrites(_ client: MeerkatClient, _ snapshot: Snapshot) async {
        var made: [TestRecord] = []
        do {
            try await contactRoundTrip(client, snapshot) { made.append($0) }
            print("contact writes: created (found again by the failed-POST check), edited the last name, emptied "
                + "the emails (legacy email cleared), changed a custom field, changed circles, "
                + (snapshot.fieldSettings.release == .v2 ? "set and cleared a note, pronouns and a free-text gender, " : "")
                + "uploaded a photo "
                + "twice (a new name each time, 400x400 photo, 48x48 thumbnail), "
                + (snapshot.fieldSettings.release == .v2 ? "removed the photo twice, " : "")
                + "archived with a reminder (reminder "
                + "deleted) and unarchived (none restored) as the app's patch predicts, deleted through the write layer "
                + "with a relationship and an activity of another contact pointing at it, each checked with a GET "
                + "(after the delete: contact 404, relationship kept unlinked, activity kept without it, as the "
                + "app's patch predicts)"
                + (snapshot.fieldSettings.release == .v2
                    ? ", restored from the trash (same fields and life event, back in the activity, relationship "
                        + "still unlinked), "
                        + "deleted again and deleted for good (not in the trash, contact 404)" : "")
                + ": ok")
        } catch {
            print("MISMATCH contact writes: \(error)")
            for record in made {
                try? await Task.sleep(for: pause)
                await remove(record, client, snapshot.fieldSettings.release)
            }
            Foundation.exit(1)
        }
    }

    /// Makes each kind of field settings change through the app's client method, checking all the
    /// settings with a GET each time (#161). On Meerkat 2.0 that includes the hidden contact page
    /// sections, the contact that is the user (#85) and the birthday filter (#192). Then, also after a failed step, it puts the account's old
    /// values back exactly, null included, and checks that.
    static func checkFieldSettingsWrites(_ client: MeerkatClient, _ snapshot: Snapshot, server: ServerURL,
                                         secret: String) async {
        let release = snapshot.fieldSettings.release
        let old: JSONObject
        do {
            old = try await rawFieldSettings(client, release)
        } catch {
            exit("field settings writes: reading the old settings failed: \(error)", 1)
        }
        var failure: (any Error)?
        do {
            try await fieldSettingsRoundTrip(client, snapshot, old)
        } catch {
            failure = error
        }
        do {
            var patches = [("enabled-contact-fields", "fields", "enabled_contact_fields"),
                           ("custom-fields", "names", "custom_field_names"),
                           ("contact-field-display", "hide_empty_contact_fields", "hide_empty_contact_fields")]
            if release == .v2 { patches.append(("hidden-contact-tabs", "tabs", "hidden_contact_tabs")) }
            for (path, key, replyKey) in patches {
                try await writeUser("PATCH", path, [key: old[replyKey] ?? .null], server: server, secret: secret)
            }
            if release == .v2 {
                let marked = old["self_contact_id"] ?? .null
                try await writeUser(marked == .null ? "DELETE" : "PUT", "self-contact",
                                    marked == .null ? nil : ["contact_id": marked], server: server, secret: secret)
                guard case .object(let filter)? = old[birthdayFilterPath] else {
                    throw WriteCheckFailed(description: "GET users/\(birthdayFilterPath) sent no filter")
                }
                try await writeUser("PATCH", birthdayFilterPath, filter, server: server, secret: secret)
            }
            let restored = try await rawFieldSettings(client, release)
            guard restored == old else {
                throw WriteCheckFailed(description: "after the restore, the server holds \(restored)")
            }
        } catch {
            print("live-check: put the account's field settings back by hand to \(old): \(error)")
            failure = failure ?? error
        }
        if let failure {
            print("MISMATCH field settings writes: \(failure)")
            Foundation.exit(1)
        }
        print("field settings writes: switched a field off and on, flipped hide empty fields, added, renamed and "
            + "removed a custom field name, "
            + (release == .v2 ? "hid and showed the employment history and the gifts, "
                + "set each mode of the birthday filter, marked an own contact and took the mark off, with the app's "
                + "upcoming birthdays the same as the server's each time, " : "")
            + "each checked with a GET, then restored the old values: ok")
    }

    private static let birthdayFilterPath = "birthday-circle-filter"

    /// The settings as `GET /users/me` sends them, before the app reads them, and on Meerkat 2.0 the
    /// birthday filter from its own GET, under the last part of its path. The last two keys of
    /// `/users/me` are only on Meerkat 2.0.
    private static func rawFieldSettings(_ client: MeerkatClient, _ release: MeerkatRelease) async throws -> JSONObject {
        try? await Task.sleep(for: pause)
        let me = try await client.get("users/me", query: [], as: JSONObject.self)
        var settings = me.filter {
            ["enabled_contact_fields", "custom_field_names", "hide_empty_contact_fields", "hidden_contact_tabs",
             "self_contact_id"].contains($0.key)
        }
        if release == .v2 {
            try? await Task.sleep(for: pause)
            let filter = try await client.get("users/\(birthdayFilterPath)", query: [], as: JSONObject.self)
            settings[birthdayFilterPath] = .object(filter.filter { ["mode", "circles"].contains($0.key) })
        }
        return settings
    }

    /// A plain write, because the app never sends null.
    private static func writeUser(_ method: String, _ path: String, _ body: JSONObject?, server: ServerURL,
                                  secret: String) async throws {
        try? await Task.sleep(for: pause)
        var request = URLRequest(url: server.url.appending(path: "api/v1/users/\(path)"))
        request.httpMethod = method
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (_, response) = try await URLSession(configuration: MeerkatClient.sessionConfiguration()).data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw WriteCheckFailed(description: "\(method) users/\(path) answered HTTP \(status)") }
    }

    private static func fieldSettingsRoundTrip(_ client: MeerkatClient, _ snapshot: Snapshot,
                                               _ old: JSONObject) async throws {
        func strings(_ key: String) -> [String]? {
            guard case .array(let items)? = old[key] else { return nil }
            return items.compactMap { if case .string(let text) = $0 { text } else { nil } }
        }
        let release = snapshot.fieldSettings.release
        var expected = old
        var settings = snapshot.fieldSettings
        func change(_ change: FieldSettingsChange, _ key: String, _ value: JSONValue, _ step: String) async throws {
            expected[key] = value
            try? await Task.sleep(for: pause)
            settings = settings.replacing(try await client.changeFieldSettings(change))
            let held = try await rawFieldSettings(client, release)
            guard held == expected else {
                throw WriteCheckFailed(description: "after \(step), the server holds \(held), expected \(expected)")
            }
        }
        /// The settings changed; the contacts of the snapshot did not.
        func checkBirthdays(_ step: String) async throws {
            try? await Task.sleep(for: pause)
            let listed = try await client.get("contacts/birthdays", query: [], as: BirthdaysReply.self).birthdays
            let problems = birthdayProblems(snapshot.replacing(fieldSettings: settings), listed)
            guard problems.isEmpty else {
                throw WriteCheckFailed(description: "after \(step): \(problems.joined(separator: "; "))")
            }
        }
        func list(_ items: [String]) -> JSONValue { .array(items.map(JSONValue.string)) }

        let field = ContactField.howWeMet
        let enabled = StoredFieldSettings(release: release, enabled: strings("enabled_contact_fields"), customFieldNames: nil,
                                          hidesEmpty: false, hiddenTabs: [], selfContact: nil).enabled
        let others = enabled.filter { $0 != field.rawValue }
        let wasOn = others != enabled
        for on in [!wasOn, wasOn] {
            try await change(.field(field, on: on), "enabled_contact_fields", list(on ? others + [field.rawValue] : others),
                             "switching \(field.rawValue) \(on ? "on" : "off")")
        }

        guard case .bool(let hidesEmpty)? = old["hide_empty_contact_fields"] else {
            throw WriteCheckFailed(description: "GET users/me has no hide_empty_contact_fields")
        }
        try await change(.hidesEmpty(!hidesEmpty), "hide_empty_contact_fields", .bool(!hidesEmpty), "flipping hide empty fields")

        let names = strings("custom_field_names") ?? []
        let name = "Moor Cat live-check \(Date.now.formatted(.iso8601))"
        try await change(.customFields(.add(name)), "custom_field_names", list(names + [name]), "adding a custom field")
        try await change(.customFields(.rename(name, to: name + " B")), "custom_field_names", list(names + [name + " B"]),
                         "renaming the custom field")
        try await change(.customFields(.remove(name + " B")), "custom_field_names", list(names), "removing the custom field")

        guard release == .v2 else { return }
        var hidden = strings("hidden_contact_tabs") ?? []
        for tab in ContactTab.allCases {
            let otherTabs = hidden.filter { $0 != tab.rawValue }
            let wasShown = otherTabs == hidden
            for on in [!wasShown, wasShown] {
                hidden = on ? otherTabs : otherTabs + [tab.rawValue]
                try await change(.tab(tab, on: on), "hidden_contact_tabs", list(hidden),
                                 "\(on ? "showing" : "hiding") \(tab.rawValue)")
            }
        }
        // The contacts with the next birthdays first, so that the filter and the mark change the list.
        let unfiltered = snapshot.replacing(fieldSettings: settings.replacing(.birthdayFilter(.all)))
        let people = unfiltered.upcomingBirthdays(from: CalendarDay(.now, in: .current)).compactMap { entry -> Person? in
            if case .contact(let person) = entry.celebrant { person } else { nil }
        } + snapshot.directory.people
        // Two spellings: circle names match whatever the letter case.
        let circle = people.lazy.compactMap(\.circles.first).first ?? "Moor Cat live-check"
        let filters: [BirthdayFilter] = [
            BirthdayFilter(meerkatMode: "include", circles: [circle]),
            BirthdayFilter(meerkatMode: "exclude", circles: [circle.uppercased()]), .all,
        ]
        for filter in filters {
            let step = "setting the birthday filter to \(filter.meerkatMode)"
            try await change(.birthdayFilter(filter), birthdayFilterPath,
                             .object(["mode": .string(filter.meerkatMode), "circles": list(filter.circles)]), step)
            try await checkBirthdays(step)
        }

        guard let contact = people.first(where: { $0.id != snapshot.fieldSettings.selfContact })?.id else {
            throw WriteCheckFailed(description: "the own contact check needs a contact that is not the marked one")
        }
        try await change(.selfContact(contact), "self_contact_id", .integer(Int64(contact.rawValue)),
                         "marking contact \(contact.rawValue) as the user")
        try await checkBirthdays("marking contact \(contact.rawValue) as the user")
        try await change(.selfContact(nil), "self_contact_id", .null, "taking the mark off")
        try await checkBirthdays("taking the mark off")
    }

    /// What `contactRoundTrip` made, for the cleanup after a failed step.
    private enum TestRecord {
        case contact(ContactID)
        case relationship(RelationshipKey)
        case activity(UInt)
    }

    /// Deletes one test record if it is still there. Prints what to delete by hand when that fails.
    private static func remove(_ record: TestRecord, _ client: MeerkatClient, _ release: MeerkatRelease) async {
        do {
            switch record {
            case .contact(let id):
                do {
                    try await deleteContact(client, id, release)
                } catch MeerkatError.notFound {}
            case .relationship(let key):
                guard let copy = try? await client.fetch(RelationshipResource.self, key) else { return }
                try? await Task.sleep(for: pause)
                try await client.delete(copy)
            case .activity(let id):
                guard let copy = try? await client.fetch(ActivityResource.self, id) else { return }
                try? await Task.sleep(for: pause)
                try await client.delete(copy)
            }
        } catch {
            print("live-check: delete the test \(record) by hand: \(error)")
        }
    }

    /// A plain `DELETE /contacts/:id`. On Meerkat 2.0 it also deletes that one contact from the trash,
    /// where the DELETE or an earlier step put it.
    ///
    /// Never call `emptyTrash()` in live-check: the trash can hold real contacts of the account.
    private static func deleteContact(_ client: MeerkatClient, _ id: ContactID, _ release: MeerkatRelease) async throws {
        do throws(MeerkatError) {
            _ = try await client.send("contacts/\(id.rawValue)", method: "DELETE", query: [], accept: "application/json")
        } catch .notFound where release == .v2 {}
        guard release == .v2 else { return }
        try? await Task.sleep(for: pause)
        try await client.purgeContact(id)
    }

    private static func contactRoundTrip(_ client: MeerkatClient, _ snapshot: Snapshot,
                                         made: (TestRecord) -> Void) async throws {
        func read(_ id: ContactID) async throws -> ServerCopy<ContactResource> {
            try? await Task.sleep(for: pause)
            return try await client.fetch(ContactResource.self, id)
        }
        func check(_ id: ContactID, _ draft: ContactDraft, _ step: String) async throws {
            let held = ContactResource.draft(of: try await read(id).value)
            guard held == draft else {
                throw WriteCheckFailed(description: "after \(step), GET contacts/\(id.rawValue) holds \(held), expected \(draft)")
            }
        }
        func edit(_ id: ContactID, _ draft: ContactDraft, _ step: String) async throws {
            let opened = try await read(id)
            try? await Task.sleep(for: pause)
            let saved = try await client.update(opened, to: draft)
            guard ContactResource.draft(of: saved.value) == draft else {
                throw WriteCheckFailed(description: "\(step): the PUT reply holds \(saved.value), expected \(draft)")
            }
            try await check(id, draft, step)
        }
        let known = ContactResource.knownKeys(in: NoParent(), of: snapshot)
        // Fixed names, so runs don't add circles or custom fields: `GET /contacts/circles` still
        // names a deleted contact's circles.
        let label = "Moor Cat live-check"
        var draft = ContactDraft()
        draft.firstName = label
        draft.lastName = Date.now.formatted(.iso8601)
        draft.birthday = PartialDate(meerkat: "--02-29")
        draft.emails = [LabeledValue(label: "home", value: "live-check@example.org")]
        draft.customFields = [label: "one"]
        draft.circles = [label]
        try? await Task.sleep(for: pause)
        let created = try await client.create(ContactResource.self, draft, in: NoParent(), knownKeys: known)
        made(.contact(created.key))
        let id = created.key
        guard ContactResource.draft(of: created.value) == draft else {
            throw WriteCheckFailed(description: "the POST reply holds \(created.value), expected \(draft)")
        }
        try await check(id, draft, "create")

        // As after a POST whose outcome was unknown: the list check must find it, not post again.
        try? await Task.sleep(for: pause)
        let found = try await client.findCreated(ContactResource.self, draft, in: NoParent(), knownKeys: known)
        guard found?.key == id else {
            if let other = found { made(.contact(other.key)) }
            throw WriteCheckFailed(description: "the failed-POST check returned "
                + "\(found.map { "contacts/\($0.key.rawValue)" } ?? "nothing"), not the new contacts/\(id.rawValue)")
        }

        draft.lastName += " (edited)"
        try await edit(id, draft, "a last-name edit")
        draft.emails = []
        try await edit(id, draft, "emptying the emails")
        try? await Task.sleep(for: pause)
        let record = try await client.get("contacts/\(id.rawValue)", query: [], as: JSONObject.self)
        guard record["email"] == .string("") else {
            throw WriteCheckFailed(description: "with no emails, the legacy email still holds \(record["email"] ?? .null)")
        }
        draft.customFields[label] = "two"
        try await edit(id, draft, "changing a custom field")
        draft.circles = snapshot.directory.circles.first.map { [$0] } ?? []
        try await edit(id, draft, "leaving the test circle for \(draft.circles.first ?? "none")")

        if snapshot.fieldSettings.release == .v2 {
            draft.note = "Made by live-check\nTwo lines"
            draft.pronouns = "they/them"
            draft.gender = "Male presenting"
            try await edit(id, draft, "a note, pronouns and a gender in the user's own words")
            (draft.note, draft.pronouns, draft.gender) = ("", "", "male")
            try await edit(id, draft, "clearing the note and the pronouns and choosing a built-in gender")
        }

        let first = try await uploadPhoto(client, id, "the first upload")
        let second = try await uploadPhoto(client, id, "the second upload")
        guard second != first else {
            throw WriteCheckFailed(description: "the second upload kept the name \(first.serverName)")
        }
        if snapshot.fieldSettings.release == .v2 { try await removePhoto(client, id) }

        try await checkArchive(client, id)
        try await checkContactDelete(client, snapshot, id, made: made)
    }

    /// Puts a test reminder on the test contact, archives it and unarchives it through the app's write
    /// layer (#124). After each step a GET of the contact must equal what `Directory.settingArchived`
    /// predicts from the contact before it, and `GET /contacts/:id/reminders` must be empty.
    private static func checkArchive(_ client: MeerkatClient, _ id: ContactID) async throws {
        let draft = ReminderDraft(message: "Moor Cat live-check archive", day: CalendarDay(.now, in: .current),
                                  recurrence: .once, byMail: false, countsFromCompletion: true)
        try? await Task.sleep(for: pause)
        _ = try await client.create(ReminderResource.self, draft, in: id, knownKeys: [])
        try? await Task.sleep(for: pause)
        var before = try await client.fetch(ContactResource.self, id).value
        guard before.details.reminders.reminders.count == 1, !before.isArchived else {
            throw WriteCheckFailed(description: "before archiving, contacts/\(id.rawValue) is \(before), "
                + "expected one reminder and not archived")
        }
        for archived in [true, false] {
            let step = archived ? "archiving" : "unarchiving"
            try? await Task.sleep(for: pause)
            try await client.setArchived(archived, of: id)
            try? await Task.sleep(for: pause)
            let after = try await client.fetch(ContactResource.self, id).value
            let predicted = Directory(people: [before], rows: []).settingArchived(id, archived)?.person(id)
            guard after == predicted, after.isArchived == archived else {
                throw WriteCheckFailed(description: "after \(step), GET contacts/\(id.rawValue) holds \(after), "
                    + "the app's patch predicts \(predicted.map { "\($0)" } ?? "nothing")")
            }
            try? await Task.sleep(for: pause)
            let reminders = try await client.copies(ReminderResource.self, in: ReminderResource.list(for: draft, in: id))
            guard reminders.isEmpty else {
                throw WriteCheckFailed(description: "after \(step), GET contacts/\(id.rawValue)/reminders holds "
                    + "\(reminders.map(\.value))")
            }
            before = after
        }
    }

    /// Points a new relationship of the first unarchived contact and a new activity with both at the
    /// test contact, deletes the test contact through the write layer, and checks the server against
    /// `ContactResource.patch(.deleted)`. On Meerkat 2.0 it then runs `checkTrash`. Then deletes the
    /// relationship and the activity.
    private static func checkContactDelete(_ client: MeerkatClient, _ snapshot: Snapshot, _ id: ContactID,
                                           made: (TestRecord) -> Void) async throws {
        guard let other = snapshot.directory.people.first(where: { !$0.isArchived && $0.id != id }) else {
            throw WriteCheckFailed(description: "the contact delete check needs an unarchived contact")
        }
        try? await Task.sleep(for: pause)
        let test = try await client.fetch(ContactResource.self, id).value
        var rowDraft = RelationshipDraft(label: "Friend", linked: nil, name: "", gender: "other",
                                         birthday: PartialDate(meerkat: "--02-29"), period: .undated)
        rowDraft.link(to: test)
        try? await Task.sleep(for: pause)
        let row = try await client.create(RelationshipResource.self, rowDraft, in: other.id,
                                          knownKeys: RelationshipResource.knownKeys(in: other.id, of: snapshot))
        made(.relationship(row.key))
        let activityDraft = ActivityDraft(title: "Moor Cat live-check contact delete \(Date.now.formatted(.iso8601))",
                                          day: CalendarDay(.now, in: .current), endDay: nil, location: "",
                                          description: "Made by live-check", participants: [other.id, id])
        try? await Task.sleep(for: pause)
        let activity = try await client.create(ActivityResource.self, activityDraft, in: .contact(other.id),
                                               knownKeys: ActivityResource.knownKeys(in: .contact(other.id), of: snapshot))
        made(.activity(activity.key))

        var lifeEvent: ContactLifeEvent?
        if snapshot.fieldSettings.release == .v2 {
            let draft = LifeEventDraft(type: "Anniversary", date: PartialDate(meerkat: "--06-12"), note: "Made by live-check")
            try? await Task.sleep(for: pause)
            lifeEvent = try await client.create(LifeEventResource.self, draft, in: id, knownKeys: []).value
        }

        // As the app's editor does: a fresh GET, then the write layer's check and DELETE.
        try? await Task.sleep(for: pause)
        let opened = try await client.fetch(ContactResource.self, id)
        try? await Task.sleep(for: pause)
        try await client.delete(opened)

        let held = Snapshot(directory: Directory(people: [other, opened.value], rows: [row.value],
                                                 activities: [activity.value]),
                            journal: Journal([]), fieldSettings: .default, fetchedAt: .now)
        guard let predicted = ContactResource.patch(held, .deleted(opened.value)) else {
            throw WriteCheckFailed(description: "the contact delete patch placed nothing")
        }
        try await checkGone(client, id, after: "the delete")
        if predicted.directory.person(id) != nil {
            throw WriteCheckFailed(description: "the delete patch kept contacts/\(id.rawValue)")
        }
        try? await Task.sleep(for: pause)
        let rowAfter = try await client.fetch(RelationshipResource.self, row.key).value
        guard predicted.directory.rows == [rowAfter] else {
            throw WriteCheckFailed(description: "after the delete, relationship \(row.key.id) of contacts/"
                + "\(other.id.rawValue) is \(rowAfter), the patch predicts \(predicted.directory.rows)")
        }
        try? await Task.sleep(for: pause)
        let activityAfter = try await client.fetch(ActivityResource.self, activity.key).value
        let predictedActivity = predicted.directory.activities.map(ActivityResource.draft(of:))
        guard predictedActivity == [ActivityResource.draft(of: activityAfter)] else {
            throw WriteCheckFailed(description: "after the delete, activities/\(activity.key) holds \(activityAfter), "
                + "the patch predicts \(predicted.directory.activities)")
        }

        if let lifeEvent {
            try await checkTrash(client, deleted: opened.value, unlinked: rowAfter, activity: activity.value,
                                 lifeEvent: lifeEvent)
        }

        try? await Task.sleep(for: pause)
        try await client.delete(try await client.fetch(RelationshipResource.self, row.key))
        try? await Task.sleep(for: pause)
        try await client.delete(try await client.fetch(ActivityResource.self, activity.key))
    }

    /// Finds the deleted test contact in the trash and restores it through the app's client. GETs must
    /// then show the contact's fields and life event as they were before the delete, the other contact's
    /// relationship still unlinked, and the activity with the participants it was made with. Then deletes the contact
    /// again through the write layer and deletes it for good (#152).
    private static func checkTrash(_ client: MeerkatClient, deleted: Person, unlinked row: RelationshipRow,
                                   activity: Activity, lifeEvent: ContactLifeEvent) async throws {
        let id = deleted.id
        func trashed() async throws -> TrashedContact? {
            try? await Task.sleep(for: pause)
            return try await client.trash().contacts.first { $0.id == id }
        }
        guard let listed = try await trashed(), listed.displayName == deleted.displayName else {
            throw WriteCheckFailed(description: "after the delete, the trash does not list contacts/\(id.rawValue) "
                + "as \(deleted.displayName)")
        }

        try? await Task.sleep(for: pause)
        try await client.restoreContact(id)
        try? await Task.sleep(for: pause)
        let restored = try await client.fetch(ContactResource.self, id)
        guard ContactResource.draft(of: restored.value) == ContactResource.draft(of: deleted) else {
            throw WriteCheckFailed(description: "after the restore, GET contacts/\(id.rawValue) holds \(restored.value), "
                + "expected \(deleted)")
        }
        try? await Task.sleep(for: pause)
        let eventAfter = try await client.fetch(LifeEventResource.self, LifeEventResource.key(of: lifeEvent)).value
        guard eventAfter == lifeEvent else {
            throw WriteCheckFailed(description: "after the restore, the contact's life event is \(eventAfter), "
                + "expected \(lifeEvent)")
        }
        try? await Task.sleep(for: pause)
        let rowAfter = try await client.fetch(RelationshipResource.self, RelationshipResource.key(of: row)).value
        guard rowAfter == row else {
            throw WriteCheckFailed(description: "after the restore, the other contact's relationship is \(rowAfter), "
                + "expected \(row)")
        }
        try? await Task.sleep(for: pause)
        let activityAfter = try await client.fetch(ActivityResource.self, activity.id).value
        guard ActivityResource.draft(of: activityAfter) == ActivityResource.draft(of: activity) else {
            throw WriteCheckFailed(description: "after the restore, activities/\(activity.id) holds \(activityAfter), "
                + "expected \(activity)")
        }

        try? await Task.sleep(for: pause)
        try await client.delete(restored)
        try? await Task.sleep(for: pause)
        try await client.purgeContact(id)
        guard try await trashed() == nil else {
            throw WriteCheckFailed(description: "the trash still lists contacts/\(id.rawValue) after the permanent delete")
        }
        try await checkGone(client, id, after: "the permanent delete")
    }

    private static func checkGone(_ client: MeerkatClient, _ id: ContactID, after step: String) async throws {
        try? await Task.sleep(for: pause)
        do throws(MeerkatError) {
            _ = try await client.fetch(ContactResource.self, id)
        } catch .notFound {
            return
        }
        throw WriteCheckFailed(description: "GET contacts/\(id.rawValue) still answers after \(step)")
    }

    /// Uploads a made-up wide picture through the app's write layer, then checks that
    /// `GET /contacts/:id` names it and that the photo and thumbnail endpoints serve square JPEGs.
    private static func uploadPhoto(_ client: MeerkatClient, _ id: ContactID, _ step: String) async throws -> PhotoRef {
        guard let upload = PickedPhoto(data: widePicture()).flatMap({
            PhotoUpload(imageData: $0.data, crop: PhotoCrop(width: $0.width, height: $0.height))
        }) else {
            throw WriteCheckFailed(description: "\(step): the made-up picture didn't prepare")
        }
        try? await Task.sleep(for: pause)
        let ref = try await client.uploadPhoto(upload, of: id)
        try? await Task.sleep(for: pause)
        let record = try await client.get("contacts/\(id.rawValue)", query: [], as: JSONObject.self)
        guard record["photo"] == .string(ref.serverName) else {
            throw WriteCheckFailed(description: "after \(step), GET contacts/\(id.rawValue) has photo "
                + "\(record["photo"] ?? .null), the upload replied \(ref.serverName)")
        }
        try? await Task.sleep(for: pause)
        let photo = try await client.photo(.contact(id, ref))
        try? await Task.sleep(for: pause)
        let (thumbnail, _) = try await client.send("contacts/\(id.rawValue)/profile_picture",
                                                   query: [URLQueryItem(name: "thumbnail", value: "true")],
                                                   accept: "image/jpeg")
        for (name, data, side) in [("photo", photo.data, PhotoUpload.maxSide),
                                   ("thumbnail", thumbnail, PhotoUpload.thumbnailSide)] {
            let size = jpegSize(data)
            guard size?.width == side, size?.height == side else {
                throw WriteCheckFailed(description: "after \(step), the \(name) is \(size.map { "\($0)" } ?? "not a JPEG"), "
                    + "expected a \(side)x\(side) JPEG")
            }
        }
        return ref
    }

    /// Removes the test contact's photo twice through the app's write layer (#114), checking each time
    /// that `GET /contacts/:id` names no photo, then that no photo is served.
    private static func removePhoto(_ client: MeerkatClient, _ id: ContactID) async throws {
        for step in ["removing the photo", "removing the photo again"] {
            try? await Task.sleep(for: pause)
            try await client.removePhoto(of: id)
            try? await Task.sleep(for: pause)
            let record = try await client.get("contacts/\(id.rawValue)", query: [], as: JSONObject.self)
            guard record["photo"] == .string("") else {
                throw WriteCheckFailed(description: "after \(step), GET contacts/\(id.rawValue) has photo "
                    + "\(record["photo"] ?? .null)")
            }
        }
        try? await Task.sleep(for: pause)
        do throws(MeerkatError) {
            _ = try await client.send("contacts/\(id.rawValue)/profile_picture", query: [], accept: "image/jpeg")
        } catch .notFound {
            return
        } catch {
            throw WriteCheckFailed(description: "GET contacts/\(id.rawValue)/profile_picture after the removal: \(error)")
        }
        throw WriteCheckFailed(description: "GET contacts/\(id.rawValue)/profile_picture still answers after the removal")
    }

    /// A PNG of three vertical stripes.
    private static func widePicture(width: Int = 900, height: Int = 600) -> Data {
        let data = NSMutableData()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return Data() }
        for (index, (r, g, b)) in [(0.9, 0.3, 0.2), (0.2, 0.7, 0.3), (0.2, 0.4, 0.9)].enumerated() {
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
            context.fill(CGRect(x: index * width / 3, y: 0, width: width / 3, height: height))
        }
        guard let image = context.makeImage() else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : Data()
    }

    /// Nil unless `data` is a JPEG.
    private static func jpegSize(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return (image.width, image.height)
    }

    private static let photoSteps = "added a photo, replaced it, edited the text (photo kept), removed the photo twice, "

    /// Adds, replaces and removes the photo of a test note or activity through the app's write layer.
    /// `edit` changes the text; this puts the text back. `created` is the reply to the record's POST.
    private static func photoRoundTrip<R: EditableResource>(_ client: MeerkatClient, _ created: ServerCopy<R>,
                                                            edit: (inout R.Draft) -> Void) async throws {
        guard let slot = R.imageSlot else { throw WriteCheckFailed(description: "\(R.self) has no photo") }
        let item = slot.item(created.value)
        let original = R.draft(of: created.value)
        var edited = original
        edit(&edited)
        func update(_ base: ServerCopy<R>, to draft: R.Draft) async throws -> ServerCopy<R> {
            try? await Task.sleep(for: pause)
            return try await client.update(base, to: draft)
        }
        func check(_ ref: PhotoRef?, _ draft: R.Draft, _ step: String) async throws -> ServerCopy<R> {
            try? await Task.sleep(for: pause)
            let read = try await client.fetch(R.self, created.key)
            guard read.value[keyPath: slot.ref] == ref, R.draft(of: read.value) == draft else {
                throw WriteCheckFailed(description: "after \(step), a GET holds \(read.value), expected the photo "
                    + "\(ref?.serverName ?? "none") and \(draft)")
            }
            return read
        }
        func upload(_ picture: Data, longSide: Int, _ step: String) async throws -> PhotoRef {
            guard let jpeg = PhotoJPEG(itemImage: picture), let sent = jpegSize(jpeg.data), sent.width == longSide else {
                throw WriteCheckFailed(description: "\(step): the made-up picture didn't prepare")
            }
            try? await Task.sleep(for: pause)
            let ref = try await client.uploadImage(jpeg, of: item)
            _ = try await check(ref, original, step)
            try? await Task.sleep(for: pause)
            let served = jpegSize(try await client.photo(.item(item, ref)).data)
            guard let served, served == sent else {
                throw WriteCheckFailed(description: "after \(step), the photo is \(served.map { "\($0)" } ?? "not a JPEG"), "
                    + "expected a \(sent) JPEG")
            }
            return ref
        }

        // After a photo that failed, the editor's next text change starts from the reply to the POST or
        // PUT, not from a GET. A reply that differs from the next GET would look like a conflict.
        _ = try await update(try await update(created, to: edited), to: original)

        let first = try await upload(widePicture(width: 2400, height: 1600), longSide: PhotoJPEG.maxItemImageSide, "adding a photo")
        let second = try await upload(widePicture(), longSide: 900, "replacing the photo")
        guard second != first else {
            throw WriteCheckFailed(description: "the new photo has the old one's name, \(first.serverName)")
        }
        let withPhoto = try await check(second, original, "replacing the photo")
        _ = try await update(withPhoto, to: edited)
        let keptPhoto = try await check(second, edited, "a text edit, which keeps the photo")
        _ = try await update(keptPhoto, to: original)

        for step in ["removing the photo", "removing the photo again"] {
            try? await Task.sleep(for: pause)
            try await client.removeImage(of: item)
            _ = try await check(nil, original, step)
        }
        try? await Task.sleep(for: pause)
        let gone: Bool
        do throws(MeerkatError) {
            _ = try await client.photo(.item(item, second))
            gone = false
        } catch .notFound {
            gone = true
        }
        if !gone { throw WriteCheckFailed(description: "GET \(item.imagePath) still answers after the photo was removed") }
    }

    private static func noteRoundTrip(_ client: MeerkatClient, _ release: MeerkatRelease, home: NoteHome, content: String, known: Set<UInt>,
                                      made: (UInt) -> Void) async throws {
        func check(_ id: UInt, _ draft: NoteDraft, _ step: String) async throws {
            try? await Task.sleep(for: pause)
            let read = try await client.fetch(NoteResource.self, id)
            guard NoteResource.draft(of: read.value) == draft, read.value.home == home else {
                throw WriteCheckFailed(description: "after \(step), GET notes/\(id) holds \(read.value), expected \(draft) in \(home)")
            }
        }
        let today = CalendarDay(.now, in: .current)
        var draft = NoteDraft(content: content, day: today)
        try? await Task.sleep(for: pause)
        let created = try await client.create(NoteResource.self, draft, in: home, knownKeys: known)
        made(created.key)
        try await check(created.key, draft, "create")
        if release == .v2 {
            try await photoRoundTrip(client, created) { $0.content += " (with a photo)" }
            try await check(created.key, draft, "adding, replacing and removing a photo")
        }

        try? await Task.sleep(for: pause)
        let opened = try await client.fetch(NoteResource.self, created.key)
        draft.content += " (edited)"
        try? await Task.sleep(for: pause)
        _ = try await client.update(opened, to: draft)
        try await check(created.key, draft, "editing the content")

        try? await Task.sleep(for: pause)
        let reopened = try await client.fetch(NoteResource.self, created.key)
        draft.day = CalendarDay(Date.now.addingTimeInterval(-86_400), in: .current)
        try? await Task.sleep(for: pause)
        _ = try await client.update(reopened, to: draft)
        try await check(created.key, draft, "moving the day")

        try? await Task.sleep(for: pause)
        try await client.delete(try await client.fetch(NoteResource.self, created.key))
        try? await Task.sleep(for: pause)
        let gone: Bool
        do throws(MeerkatError) {
            _ = try await client.fetch(NoteResource.self, created.key)
            gone = false
        } catch .notFound {
            gone = true
        }
        if !gone { throw WriteCheckFailed(description: "GET notes/\(created.key) still answers after the delete") }
    }

    static func exit(_ message: String, _ code: Int32) -> Never {
        FileHandle.standardError.write(Data("live-check: \(message)\n".utf8))
        Foundation.exit(code)
    }

    static func sorted(_ ids: Set<UInt>) -> [UInt] { ids.sorted() }
}

private struct EndpointRow: Decodable {
    let ID: UInt
    let contact_id: UInt
    let related_contact_id: UInt?
    let gender: String
    /// Absent before Meerkat 2.0, as `end_date` is.
    let start_date: String?
    let end_date: String?
}

private struct ContactIDsReply: Decodable {
    struct Contact: Decodable { let ID: UInt }
    let contacts: [Contact]?
    let total: Int
}

private struct EndpointJob: Decodable { let ID: UInt }
private struct EndpointCompletions: Decodable {
    struct Completion: Decodable { let reminder_id: UInt? }
    let completions: [Completion]
}

private struct OutgoingReply: Decodable { let relationships: [EndpointRow]? }
private struct IncomingReply: Decodable { let incoming_relationships: [EndpointRow]? }
private struct EndpointNote: Decodable {
    let ID: UInt
    let date: String
    let content: String
    let contact_id: UInt?
    /// Absent before Meerkat 2.0.
    let image: String?
}

private struct EndpointActivity: Decodable {
    struct Participant: Decodable { let ID: UInt }
    let ID: UInt
    let title: String
    let description: String
    let location: String
    let date: String
    /// Absent before Meerkat 2.0, as `image` is.
    let end_date: String?
    let contacts: [Participant]?
    let image: String?
}

private struct ActivitiesReply: Decodable {
    let activities: [EndpointActivity]?
    let total: Int
}

private struct EndpointReminder: Decodable {
    let ID: UInt
    let message: String
    let remind_at: String
    let recurrence: String
    let by_mail: Bool?
    let reoccur_from_completion: Bool?
    let completed: Bool
    let contact_id: UInt
}

private struct RemindersReply: Decodable { let reminders: [EndpointReminder]? }
private struct NotesReply: Decodable { let notes: [EndpointNote]? }

private struct LifeEventsReply: Decodable {
    struct Event: Decodable {
        let ID: UInt
        let type: String
        let date: String
        let note: String
    }
    let life_events: [Event]
}

private struct GiftsReply: Decodable {
    struct Gift: Decodable {
        struct Contact: Decodable { let ID: UInt }
        let ID: UInt
        let title: String
        let description: String
        let url: String
        let status: String
        let date: String
        let contacts: [Contact]
    }
    let gifts: [Gift]
}

private struct BirthdaysReply: Decodable {
    struct Birthday: Decodable {
        /// "contact", or "relationship" for an unlinked relative of `contact_id`.
        let type: String
        let name: String
        let birthday: String
        let contact_id: UInt
    }
    let birthdays: [Birthday]
}

private struct JournalReply: Decodable {
    let notes: [EndpointNote]?
    let total: Int
}
private struct EmploymentReply: Decodable { let employment_history: [EndpointJob]? }
