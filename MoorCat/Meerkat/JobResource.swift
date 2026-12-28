import Foundation

/// A job's id with its contact, whose list is the job's only GET.
struct JobKey: Hashable, Sendable {
    let contact: ContactID
    let id: UInt
}

/// `Job` has no contact id, and the snapshot places a job by its contact.
struct ContactJob: Hashable, Sendable {
    let contact: ContactID
    let job: Job
}

/// Every field a user sets on a Meerkat job, as flat as Meerkat's `EmploymentHistoryInput`.
struct JobDraft: Equatable, Sendable {
    var organization: String
    var department: String
    var jobTitle: String
    var role: String
    /// Nil is no start, and also a stored start that is no date: `edits` sends neither unless the
    /// user picks a date.
    var start: PeriodDate?
    /// `.ended(nil)` only when the opened job's end is no date. It is never sent, and Save waits
    /// for a date or Current Job.
    var end: PeriodEnd
    var notes: String

    var isCurrent: Bool { end == .current }

    /// Current Job: on makes the job current; off ends it today on this phone's calendar, a day
    /// Meerkat accepts, for the user to change.
    mutating func setCurrent(_ current: Bool, today: CalendarDay) {
        end = current ? .current : .ended(.day(year: today.year, month: today.month, day: today.day))
    }
}

enum JobResource: EditableResource {
    /// Meerkat's validator limits, counted in runes (Unicode scalars).
    static let textLimit = 200
    static let notesLimit = 1000

    static let replyKey = "employment_history"
    static let expansionKeys: Set<String> = []

    static func locate(_ key: JobKey) -> Locator {
        .listed("contacts/\(key.contact.rawValue)/employment-history/\(key.id)", in: contactsList(key.contact))
    }

    static func key(of value: ContactJob) -> JobKey { JobKey(contact: value.contact, id: value.job.id) }

    static func createPath(in contact: ContactID) -> String { "contacts/\(contact.rawValue)/employment-history" }

    static func list(for _: JobDraft, in contact: ContactID) -> Locator.List { contactsList(contact) }

    static func knownKeys(in contact: ContactID, of snapshot: Snapshot) -> Set<JobKey> {
        Set(snapshot.directory.person(contact)?.details.employment.jobs.map { JobKey(contact: contact, id: $0.id) } ?? [])
    }

    static func parse(_ record: JSONObject) -> ContactJob? {
        guard case .integer(let id)? = record["ID"], id > 0,
              case .integer(let contact)? = record["contact_id"], contact > 0,
              case .string(let organization)? = record["organization"],
              case .string(let department)? = record["department"],
              case .string(let jobTitle)? = record["job_title"],
              case .string(let role)? = record["role"],
              case .string(let start)? = record["start_date"],
              case .string(let end)? = record["end_date"],
              case .string(let notes)? = record["notes"]
        else { return nil }
        let job = Job(id: UInt(id), organization: organization, department: department, jobTitle: jobTitle, role: role,
                      start: PeriodDate(meerkat: start), end: PeriodEnd(meerkat: end), notes: notes)
        return ContactJob(contact: ContactID(rawValue: UInt(contact)), job: job)
    }

    static func draft(of value: ContactJob) -> JobDraft {
        let job = value.job
        return JobDraft(organization: job.organization, department: job.department, jobTitle: job.jobTitle,
                        role: job.role, start: job.start, end: job.end, notes: job.notes)
    }

    static func newDraft(today _: Date) -> JobDraft {
        JobDraft(organization: "", department: "", jobTitle: "", role: "", start: nil, end: .current, notes: "")
    }

    static func edits(_ draft: JobDraft, from base: JobDraft) -> JSONObject {
        let old = wire(base)
        return wire(draft).filter { old[$0.key] != $0.value }
    }

    static func newRecord(_ draft: JobDraft, in _: ContactID) -> JSONObject { wire(draft) }

    /// In form order, top to bottom. Meerkat's rule for a future end shows through its 400; the
    /// pickers don't offer one.
    static func problems(_ draft: JobDraft) -> [String] {
        var problems: [String] = []
        if [draft.organization, draft.jobTitle, draft.department, draft.role].allSatisfy(isBlank) {
            problems.append("Give the job an organization, job title, department or role.")
        }
        for (name, text) in [("An organization", draft.organization), ("A job title", draft.jobTitle),
                             ("A department", draft.department), ("A role", draft.role)]
            where text.unicodeScalars.count > textLimit {
            problems.append("\(name) can hold up to \(textLimit.formatted()) characters.")
        }
        switch draft.end {
        case .current: break
        case .ended(nil): problems.append("Choose an end date, or turn on Current Job.")
        case .ended(let end?):
            if let start = draft.start, end.lastDay < start.firstDay {
                problems.append("A job can’t end before it starts.")
            }
        }
        if draft.notes.unicodeScalars.count > notesLimit {
            problems.append("Notes can hold up to \(notesLimit.formatted()) characters.")
        }
        return problems
    }

    /// Nil only when the contact isn't in the snapshot: placing the job is then the refresh's job.
    /// Otherwise the job is upserted or removed by id, and the contact's organization, department,
    /// job title and role become those of its current job, as Meerkat sets them after every job write.
    static func patch(_ snapshot: Snapshot, _ change: RecordChange<ContactJob>) -> Snapshot? {
        let (value, kept): (ContactJob, [Job]) = switch change {
        case .saved(let value): (value, [value.job])
        case .deleted(let value): (value, [])
        }
        let directory = snapshot.directory.updatingDetails(of: value.contact) { details in
            details.employment = EmploymentHistory(details.employment.jobs.filter { $0.id != value.job.id } + kept)
            let current = details.employment.mostRecentOpen
            details.organization = current?.organization ?? ""
            details.department = current?.department ?? ""
            details.jobTitle = current?.jobTitle ?? ""
            details.role = current?.role ?? ""
        }
        return directory.map { snapshot.replacing(directory: $0) }
    }

    private static func contactsList(_ contact: ContactID) -> Locator.List {
        Locator.List(path: "contacts/\(contact.rawValue)/employment-history", itemsKey: "employment_history",
                     paged: false)
    }

    /// Every key of Meerkat's `EmploymentHistoryInput` the draft can say. An end that is no date is
    /// left out, so it never goes as "", which would make the job current.
    private static func wire(_ draft: JobDraft) -> JSONObject {
        var wire: JSONObject = [
            "organization": .string(draft.organization), "department": .string(draft.department),
            "job_title": .string(draft.jobTitle), "role": .string(draft.role),
            "start_date": .string(draft.start?.meerkatString ?? ""), "notes": .string(draft.notes),
        ]
        switch draft.end {
        case .current: wire["end_date"] = .string("")
        case .ended(let end?): wire["end_date"] = .string(end.meerkatString)
        case .ended(nil): break
        }
        return wire
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
