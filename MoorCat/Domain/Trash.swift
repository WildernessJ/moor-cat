import Foundation

/// A contact that Meerkat 2.0 keeps after a delete, until a restore or a purge.
struct TrashedContact: Identifiable, Hashable, Sendable {
    let id: ContactID
    let firstName: String
    let lastName: String
    let nickname: String
    let deletedAt: Date
    /// When Meerkat deletes it for good; nil when it stays until the user does.
    let purgeAt: Date?

    var displayName: String { Person.displayName(first: firstName, nickname: nickname, last: lastName) }

    var purgeConfirmation: (title: String, message: String) {
        ("Delete \(displayName) for good?",
         "Meerkat deletes the notes, reminders, jobs, relationships, life events and photo of \(displayName) too. "
             + "This can't be undone.")
    }
}

/// The account's deleted contacts, from Meerkat 2.0.
struct Trash: Hashable, Sendable {
    /// In Meerkat's order: the newest deletion first.
    var contacts: [TrashedContact]
    /// A server setting. Below 1, a contact stays until the user deletes it for good.
    let retentionDays: Int

    var retentionNote: String {
        switch retentionDays {
        case ...0: "Meerkat keeps deleted contacts here until you delete them for good."
        case 1: "Meerkat keeps deleted contacts here for 1 day, then deletes them for good."
        default: "Meerkat keeps deleted contacts here for \(retentionDays) days, then deletes them for good."
        }
    }

    /// No count: another client can have added contacts since the load.
    static let emptyConfirmation = (title: "Empty the trash?",
                                    message: "Meerkat deletes every contact in the trash for good. This can't be undone.")
}
