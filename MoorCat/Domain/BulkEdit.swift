import Foundation

/// A text field that Meerkat can set on many contacts at once. Raw values are Meerkat's keys, in the
/// order of its web app.
enum BulkTextField: String, CaseIterable, Sendable {
    case city, organization, department, jobTitle = "job_title", role
    case workInformation = "work_information", howWeMet = "how_we_met", foodPreference = "food_preference"

    /// The account setting that shows the field.
    var setting: ContactField {
        switch self {
        case .city: .addresses
        case .organization: .organization
        case .department: .department
        case .jobTitle: .jobTitle
        case .role: .role
        case .workInformation: .workInformation
        case .howWeMet: .howWeMet
        case .foodPreference: .foodPreference
        }
    }

    var label: String { self == .city ? "City" : setting.label }

    /// Meerkat counts code points.
    var maxLength: Int {
        switch self {
        case .city, .organization, .department, .jobTitle, .role: 200
        case .foodPreference: 500
        case .workInformation, .howWeMet: 1000
        }
    }

    /// Meerkat copies these to the contact's current job, and makes that job when there is none.
    var changesJob: Bool { [.organization, .department, .jobTitle, .role].contains(self) }

    static func shown(by enabled: Set<ContactField>) -> [BulkTextField] {
        allCases.filter { enabled.contains($0.setting) }
    }
}

/// One change to many contacts that Meerkat 2.0 accepts. Only `BulkEditDraft.edit` makes one.
struct BulkEdit: Hashable, Sendable {
    static let maxContacts = 1000
    /// For the added circles, and again for the removed ones.
    static let maxCircles = 50
    /// In code points.
    static let maxCircleLength = 100

    /// Ascending, 1 to `maxContacts` of them.
    let contacts: [ContactID]
    /// No circle is in both lists, whatever its letter case.
    let addedCircles: [String]
    let removedCircles: [String]
    /// Trimmed, never blank: Meerkat can't clear a field with this call.
    let text: [BulkTextField: String]
    /// False: a contact that has a value in a field keeps it. Always false with no `text`.
    let replacesValues: Bool
    let archived: Bool?

    /// The question before the edit is sent. Nil when it takes nothing away that can't be put back.
    var confirmation: (title: String, message: String)? {
        let people = contactCount(contacts.count)
        let archive = "Meerkat deletes all their reminders. You can unarchive later, but the reminders won't be restored."
        let fields = BulkTextField.allCases.filter { text[$0] != nil }.map(\.label).formatted(.list(type: .and))
        let replace = "What they have now in \(fields) is lost."
        return switch (archived == true, replacesValues) {
        case (true, true): ("Archive \(people) and Replace Values?", "\(archive)\n\n\(replace)")
        case (true, false): ("Archive \(people)?", archive)
        case (false, true): ("Replace Values of \(people)?", replace)
        case (false, false): nil
        }
    }
}

/// What Meerkat says after a `BulkEdit`.
struct BulkEditResult: Hashable, Sendable {
    /// Contacts that changed. One that already held every value does not count.
    let updated: Int
    /// Contacts that kept their own value in a field that was to be set.
    let kept: Int
    /// The reply to an earlier try was lost, and that try can have made the change.
    var followsLostReply = false

    var title: String {
        if updated > 0 { return "\(contactCount(updated)) Changed" }
        return followsLostReply ? "Nothing Left to Change" : "Nothing Changed"
    }

    var message: String {
        let reason: String? = switch (updated, followsLostReply) {
        case (0, true): "An earlier try may have made the change."
        case (0, false) where kept == 0: "No contact needed this change."
        default: nil
        }
        let own = kept == 0 ? nil : kept == 1 ? "1 contact kept a value of its own."
            : "\(kept.formatted()) contacts kept a value of their own."
        return [reason, own].compactMap(\.self).joined(separator: " ")
    }
}

/// What the bulk edit form holds, checked only when it becomes a `BulkEdit`.
struct BulkEditDraft: Equatable, Sendable {
    enum CircleChange: Hashable, Sendable { case add, remove }

    enum Problem: Error, Equatable {
        case noContacts, tooManyContacts, noChange, tooManyCircles
        case circleTooLong(String)
        case textTooLong(BulkTextField)
    }

    struct CircleChoice: Hashable {
        let name: String
        let canRemove: Bool
    }

    private struct ChangedCircle: Equatable {
        let name: String
        let change: CircleChange
    }

    /// By `key(of:)`, so a circle has one change at most.
    private var circles: [String: ChangedCircle] = [:]
    /// The new circle's name while the user types it. `edit` adds it too, so that it isn't lost when
    /// the user doesn't tap Add.
    var typedCircle = ""
    var text: [BulkTextField: String] = [:]
    var replacesValues = false
    /// Nil changes nothing.
    var archived: Bool?

    subscript(circle name: String) -> CircleChange? {
        get { circles[Self.key(of: name)]?.change }
        set { circles[Self.key(of: name)] = newValue.map { ChangedCircle(name: name, change: $0) } }
    }

    /// Adds the typed circle to the contacts: the one of `known` that it names, or a new one.
    mutating func addTypedCircle(among known: [String]) {
        guard let name = ContactResource.circle(named: typedCircle, among: known) else { return }
        self[circle: name] = .add
        typedCircle = ""
    }

    /// The circles to choose from: the known ones, those of the selected contacts, and those with a
    /// change. Names that differ only in letter case are one circle, as for Meerkat. Only a circle that
    /// a selected contact has can be removed.
    func circleChoices(known: [String], selected: [Person]) -> [CircleChoice] {
        let held = Set(selected.flatMap(\.circles).map(Self.key))
        var seen: Set<String> = []
        return (known + selected.flatMap(\.circles) + circles.values.map(\.name))
            .filter { seen.insert(Self.key(of: $0)).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { CircleChoice(name: $0, canRemove: held.contains(Self.key(of: $0)) || self[circle: $0] == .remove) }
    }

    /// The request for `contacts`. Text in a field that the account no longer shows is left out.
    func edit(of contacts: Set<ContactID>, known: [String], enabled: Set<ContactField>) throws(Problem) -> BulkEdit {
        guard !contacts.isEmpty else { throw .noContacts }
        guard contacts.count <= BulkEdit.maxContacts else { throw .tooManyContacts }
        var draft = self
        draft.addTypedCircle(among: known)
        func names(_ change: CircleChange) -> [String] {
            draft.circles.values.filter { $0.change == change }.map { Self.trimmed($0.name) }.sorted()
        }
        let (added, removed) = (names(.add), names(.remove))
        if let long = (added + removed).first(where: { $0.unicodeScalars.count > BulkEdit.maxCircleLength }) {
            throw .circleTooLong(long)
        }
        guard max(added.count, removed.count) <= BulkEdit.maxCircles else { throw .tooManyCircles }
        var text: [BulkTextField: String] = [:]
        for field in BulkTextField.shown(by: enabled) {
            let value = Self.trimmed(self.text[field] ?? "")
            guard value.unicodeScalars.count <= field.maxLength else { throw .textTooLong(field) }
            if !value.isEmpty { text[field] = value }
        }
        guard !added.isEmpty || !removed.isEmpty || !text.isEmpty || archived != nil else { throw .noChange }
        return BulkEdit(contacts: contacts.sorted(), addedCircles: added, removedCircles: removed, text: text,
                        replacesValues: replacesValues && !text.isEmpty, archived: archived)
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func key(of name: String) -> String { trimmed(name).lowercased() }
}

extension BulkEditDraft.Problem {
    /// Nil while the form still lacks a change: nothing is wrong yet.
    var message: String? {
        switch self {
        case .noChange: nil
        case .noContacts: "None of the selected contacts is left."
        case .tooManyContacts: "Meerkat changes up to \(BulkEdit.maxContacts.formatted()) contacts at a time."
        case .tooManyCircles: "Add or remove up to \(BulkEdit.maxCircles) circles at a time."
        case .circleTooLong(let name):
            "The name of a circle can hold up to \(BulkEdit.maxCircleLength) characters. This one is longer: \(name)"
        case .textTooLong(let field): "\(field.label) can hold up to \(field.maxLength.formatted()) characters."
        }
    }
}

private func contactCount(_ count: Int) -> String { count == 1 ? "1 Contact" : "\(count.formatted()) Contacts" }
