import SwiftUI

extension View {
    /// Every editor sheet's alert, one modifier so the sheets cannot drift. `dismiss` is the sheet's.
    func editorAlert<R: EditableResource>(_ editor: RecordEditor<R>, noun: String, dismiss: DismissAction) -> some View {
        modifier(EditorAlertModifier(editor: editor, noun: noun, dismiss: dismiss))
    }

    /// The alert after a photo change that didn't land.
    func photoAlert(_ uploader: PhotoUploader?) -> some View {
        modifier(PhotoAlertModifier(uploader: uploader))
    }

    /// The alert after an archive or unarchive that didn't land. `closed` runs when it goes away.
    func archiveAlert(_ archiver: ContactArchiver?, closed: @escaping () -> Void) -> some View {
        modifier(ArchiveAlertModifier(archiver: archiver, closed: closed))
    }

    /// The alert after a delete of a deceased contact's reminders that didn't land. `closed` runs when
    /// it goes away.
    func reminderDeletionAlert(_ deleter: ReminderDeleter?, closed: @escaping () -> Void) -> some View {
        modifier(ReminderDeletionAlertModifier(deleter: deleter, closed: closed))
    }

    /// The alert after a field settings change that didn't land.
    func fieldSettingsAlert(_ editor: FieldSettingsEditor?) -> some View {
        modifier(FieldSettingsAlertModifier(editor: editor))
    }

    /// The alert after a delete of a completed reminder that didn't land.
    func reminderHistoryAlert(_ history: ReminderHistory?) -> some View {
        modifier(ReminderHistoryAlertModifier(history: history))
    }

    /// The alert after a restore or a permanent delete that didn't land.
    func trashAlert(_ trash: ContactTrash?) -> some View {
        modifier(TrashAlertModifier(trash: trash))
    }

    /// The alert after a bulk edit that didn't land.
    func bulkEditAlert(_ editor: BulkEditor) -> some View {
        modifier(BulkEditAlertModifier(editor: editor))
    }

    /// The alert after a birthday reminder change that didn't land.
    func birthdayReminderAlert(_ writer: BirthdayReminderWriter?) -> some View {
        modifier(BirthdayReminderAlertModifier(writer: writer))
    }

    /// The alert after a completion or skip from a list. The row already shows the outcome it can.
    func completionAlert<R: CompletableResource>(_ completion: Binding<RecordCompleter<R>?>, noun: String) -> some View {
        modifier(CompletionAlertModifier(completion: completion, noun: noun))
    }
}

private struct EditorAlertModifier<R: EditableResource>: ViewModifier {
    @Bindable var editor: RecordEditor<R>
    let noun: String
    let dismiss: DismissAction

    func body(content: Content) -> some View {
        content.alert(editor.alert?.title(noun: noun) ?? "", isPresented: shown, presenting: editor.alert) { alert in
            buttons(for: alert)
        } message: { alert in
            Text(alert.message(noun: noun, isNew: editor.isNew))
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { editor.alert != nil }, set: { if !$0 { editor.alert = nil } })
    }

    @ViewBuilder private func buttons(for alert: EditorAlert) -> some View {
        switch alert {
        case .changed:
            Button("Reload") { editor.reload() }
            Button("Keep Editing", role: .cancel) {}
        case .gone:
            Button("Close") { dismiss() }
            // A new record's form holds what the user typed, and an activity can drop the participant.
            if editor.isNew { Button("Keep Editing", role: .cancel) {} }
        case .rejected, .unreadableImage:
            Button("OK", role: .cancel) {}
        case .failed(_, .open):
            Button("Try Again") { Task { await editor.retry(.open) } }
            Button("Close", role: .cancel) { dismiss() }
        case .failed(_, let action), .outcomeUnknown(_, let action):
            Button("Try Again") { Task { await editor.retry(action) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

@MainActor extension EditorAlert {
    func title(noun: String) -> String {
        switch self {
        case .changed: "Changed on the Server"
        case .gone: "Not Found"
        case .unreadableImage: PhotoAlert.unreadable.title
        case .rejected(_, .sendImage), .failed(_, .sendImage): "Photo Not Saved"
        case .rejected(_, .removeImage), .failed(_, .removeImage): "Photo Not Removed"
        case .outcomeUnknown(_, .sendImage): "Photo Maybe Not Saved"
        case .outcomeUnknown(_, .removeImage): "Photo Maybe Not Removed"
        case .rejected: "Not Saved"
        case .failed(_, .open): "Can't Open the \(noun.capitalized)"
        case .failed(_, .save): "Not Saved"
        case .failed(_, .delete): "Not Deleted"
        case .outcomeUnknown(_, .delete): "Maybe Not Deleted"
        case .outcomeUnknown: "Maybe Not Saved"
        }
    }

    func message(noun: String, isNew: Bool) -> String {
        switch self {
        case .changed:
            "This \(noun) changed on the server. Reload shows the server's version and discards your changes."
        case .gone:
            isNew ? "A contact for this \(noun) is no longer on the server." : "This \(noun) was deleted on the server."
        case .unreadableImage:
            PhotoAlert.unreadable.message
        case .rejected(let reason, .sendImage), .rejected(let reason, .removeImage):
            "The \(noun) was saved, but the server refused the change of its photo: \(reason)"
        case .rejected(let reason, _):
            "The server refused the \(noun): \(reason)"
        case .failed(let error, .sendImage):
            "The \(noun) was saved, but not its photo. \(AppModel.message(for: error))"
        case .failed(let error, .removeImage):
            "The \(noun) was saved, but its photo was not removed. \(AppModel.message(for: error))"
        case .failed(let error, _):
            AppModel.message(for: error)
        case .outcomeUnknown(let error, .sendImage):
            "The \(noun) was saved. Moor Cat can't tell whether the server saved its photo. "
                + "Try Again sends it again. \(AppModel.message(for: error))"
        case .outcomeUnknown(let error, .removeImage):
            "The \(noun) was saved. Moor Cat can't tell whether the server removed its photo. "
                + "Try Again asks again. \(AppModel.message(for: error))"
        case .outcomeUnknown(let error, let action):
            "Moor Cat can't tell whether the server \(action == .delete ? "deleted" : "saved") the \(noun). "
                + "Try Again checks first. \(AppModel.message(for: error))"
        }
    }
}

private struct CompletionAlertModifier<R: CompletableResource>: ViewModifier {
    @Binding var completion: RecordCompleter<R>?
    let noun: String

    func body(content: Content) -> some View {
        let alert = completion?.alert
        let action = completion?.action ?? .complete
        content.alert(alert?.title(action) ?? "", isPresented: shown, presenting: alert) { alert in
            switch alert {
            case .failed, .outcomeUnknown:
                Button("Try Again") {
                    if let completion { Task { await completion.complete() } }
                }
                Button("Cancel", role: .cancel) { completion = nil }
            case .changed, .gone, .rejected:
                Button("OK", role: .cancel) { completion = nil }
            }
        } message: { alert in
            Text(alert.message(noun: noun, action))
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { completion?.alert != nil }, set: { if !$0 { completion?.alert = nil } })
    }
}

@MainActor extension CompletionAlert {
    func title(_ action: CompletionAction) -> String {
        switch self {
        case .changed: "Changed on the Server"
        case .gone: "Not Found"
        case .rejected, .failed: "Not \(action.done.capitalized)"
        case .outcomeUnknown: "Maybe Not \(action.done.capitalized)"
        }
    }

    func message(noun: String, _ action: CompletionAction) -> String {
        switch self {
        case .changed:
            "This \(noun) changed on the server, so nothing was \(action.done). The list shows the server's version."
        case .gone:
            "This \(noun) was deleted on the server."
        case .rejected(let reason):
            "The \(noun) was not \(action.done): \(reason)"
        case .failed(let error):
            AppModel.message(for: error)
        case .outcomeUnknown(let error):
            "Moor Cat can't tell whether the server \(action.done) the \(noun). Try Again checks first. "
                + AppModel.message(for: error)
        }
    }
}

extension CompletionAction {
    /// What the action did, as a past participle.
    fileprivate var done: String {
        switch self {
        case .complete: "completed"
        case .skip: "skipped"
        }
    }
}

private struct PhotoAlertModifier: ViewModifier {
    let uploader: PhotoUploader?

    func body(content: Content) -> some View {
        let failure: (alert: PhotoAlert, retry: PhotoChange?)? =
            if case .failed(let alert, let retry)? = uploader?.phase { (alert, retry) } else { nil }
        content.alert(failure?.alert.title ?? "", isPresented: shown, presenting: failure) { failure in
            if let change = failure.retry, let uploader {
                Button("Try Again") { Task { await uploader.retry(change) } }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { failure in
            Text(failure.alert.message)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { if case .failed? = uploader?.phase { true } else { false } },
                set: { if !$0 { uploader?.dismiss() } })
    }
}

@MainActor extension PhotoAlert {
    var title: String {
        switch self {
        case .unreadable: "Can't Use This Picture"
        case .send(.gone): "Not Found"
        case .send(.rejected), .send(.notSaved): "Photo Not Changed"
        case .send(.outcomeUnknown): "Maybe Not Changed"
        }
    }

    var message: String {
        switch self {
        case .unreadable:
            "Moor Cat couldn't read this picture. Choose another one."
        case .send(.gone):
            "This contact was deleted on the server."
        case .send(.rejected(let reason)):
            "The server refused the change: \(reason)"
        case .send(.notSaved(let error)):
            AppModel.message(for: error)
        case .send(.outcomeUnknown(let error)):
            "Moor Cat can't tell whether the server changed the photo. Try Again sends the change again. "
                + AppModel.message(for: error)
        }
    }
}

private struct ArchiveAlertModifier: ViewModifier {
    let archiver: ContactArchiver?
    let closed: () -> Void

    func body(content: Content) -> some View {
        let failure: ArchiveFailure? = if case .failed(let failure, let archived)? = archiver?.phase {
            ArchiveFailure(failure: failure, archived: archived)
        } else {
            nil
        }
        content.alert(failure?.title ?? "", isPresented: shown, presenting: failure) { failure in
            if failure.failure.canResend, let archiver {
                Button("Try Again") { Task { await archiver.set(failure.archived) } }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { failure in
            Text(failure.message)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { if case .failed? = archiver?.phase { true } else { false } },
                set: { if !$0 { archiver?.dismiss(); closed() } })
    }
}

/// What `ArchiveAlertModifier` shows for one failure.
@MainActor private struct ArchiveFailure {
    let failure: SendFailure
    /// The value that was sent.
    let archived: Bool

    private var done: String { archived ? "Archived" : "Unarchived" }

    var title: String {
        switch failure {
        case .gone: "Not Found"
        case .rejected, .notSaved: "Not \(done)"
        case .outcomeUnknown: "Maybe Not \(done)"
        }
    }

    var message: String {
        switch failure {
        case .gone:
            "This contact was deleted on the server."
        case .rejected(let reason):
            "The server refused: \(reason)"
        case .notSaved(let error):
            AppModel.message(for: error)
        case .outcomeUnknown(let error):
            "Moor Cat can't tell whether the server \(done.lowercased()) the contact. Try Again sends it again. "
                + AppModel.message(for: error)
        }
    }
}

private struct ReminderDeletionAlertModifier: ViewModifier {
    let deleter: ReminderDeleter?
    let closed: () -> Void

    func body(content: Content) -> some View {
        let failure: ReminderDeletionFailure? = if case .failed(let failure, let left)? = deleter?.phase {
            ReminderDeletionFailure(failure: failure, left: left)
        } else {
            nil
        }
        content.alert(failure?.title ?? "", isPresented: shown, presenting: failure) { failure in
            if failure.failure.canResend, let deleter {
                Button("Try Again") { Task { await deleter.delete(failure.left) } }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { failure in
            Text(failure.message)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { if case .failed? = deleter?.phase { true } else { false } },
                set: { if !$0 { deleter?.dismiss(); closed() } })
    }
}

/// What `ReminderDeletionAlertModifier` shows for one failure.
@MainActor private struct ReminderDeletionFailure {
    let failure: SendFailure
    let left: Set<UInt>

    var title: String {
        let reminders = left.count == 1 ? "1 Reminder" : "\(left.count) Reminders"
        return switch failure {
        case .gone: "Not Found"
        case .rejected, .notSaved: "\(reminders) Not Deleted"
        case .outcomeUnknown: "\(reminders) Maybe Not Deleted"
        }
    }

    var message: String {
        switch failure {
        case .gone:
            "This contact was deleted on the server."
        case .rejected(let reason):
            "The server refused: \(reason)"
        case .notSaved(let error):
            AppModel.message(for: error)
        case .outcomeUnknown(let error):
            "Moor Cat can't tell whether the server deleted a reminder. Try Again checks first. "
                + AppModel.message(for: error)
        }
    }
}

private struct FieldSettingsAlertModifier: ViewModifier {
    let editor: FieldSettingsEditor?

    func body(content: Content) -> some View {
        let failure: FieldSettingsFailure? = if case .failed(let failure, let unsent)? = editor?.phase {
            FieldSettingsFailure(failure: failure, unsent: unsent)
        } else {
            nil
        }
        content.alert(failure?.title ?? "", isPresented: shown, presenting: failure) { failure in
            if failure.failure.canResend, let editor {
                Button("Try Again") { editor.send(failure.unsent) }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { failure in
            Text(failure.message)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { if case .failed? = editor?.phase { true } else { false } },
                set: { if !$0 { editor?.dismiss() } })
    }
}

/// What `FieldSettingsAlertModifier` shows for one failure.
@MainActor private struct FieldSettingsFailure {
    let failure: SendFailure
    /// The failed change and the later ones.
    let unsent: [FieldSettingsChange]

    var title: String {
        switch failure {
        case .gone: "Not Found"
        case .rejected, .notSaved: "Settings Not Saved"
        case .outcomeUnknown: "Settings Maybe Not Saved"
        }
    }

    var message: String {
        switch failure {
        case .gone:
            if case .selfContact(_?)? = unsent.first {
                "That contact was deleted on the server."
            } else {
                "This account was deleted on the server."
            }
        case .rejected(let reason):
            "The server refused the change: \(reason)"
        case .notSaved(let error):
            AppModel.message(for: error)
        case .outcomeUnknown(let error):
            "Moor Cat can't tell whether the server saved the change. Try Again checks first. "
                + AppModel.message(for: error)
        }
    }
}

private struct ReminderHistoryAlertModifier: ViewModifier {
    let history: ReminderHistory?

    func body(content: Content) -> some View {
        let failure: CompletionDeleteFailure? = if case .failed(let failure, let id)? = history?.deletion {
            CompletionDeleteFailure(failure: failure, id: id)
        } else {
            nil
        }
        content.alert(failure?.title ?? "", isPresented: shown, presenting: failure) { failure in
            if failure.failure.canResend, let history {
                Button("Try Again") { Task { await history.delete(failure.id) } }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { failure in
            Text(failure.message)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { if case .failed? = history?.deletion { true } else { false } },
                set: { if !$0 { history?.dismiss() } })
    }
}

/// What `ReminderHistoryAlertModifier` shows for one failure.
@MainActor private struct CompletionDeleteFailure {
    let failure: SendFailure
    /// The completion that was sent.
    let id: UInt

    var title: String {
        switch failure {
        case .gone: "Not Found"
        case .rejected, .notSaved: "Not Deleted"
        case .outcomeUnknown: "Maybe Not Deleted"
        }
    }

    var message: String {
        switch failure {
        case .gone:
            "This completed reminder was already deleted on the server."
        case .rejected(let reason):
            "The server refused: \(reason)"
        case .notSaved(let error):
            AppModel.message(for: error)
        case .outcomeUnknown(let error):
            "Moor Cat can't tell whether the server deleted the completed reminder. Try Again sends it again. "
                + AppModel.message(for: error)
        }
    }
}

private struct TrashAlertModifier: ViewModifier {
    let trash: ContactTrash?

    func body(content: Content) -> some View {
        let failure: TrashFailure? = if case .failed(let failure, let action)? = trash?.phase {
            TrashFailure(failure: failure, action: action)
        } else {
            nil
        }
        content.alert(failure?.title ?? "", isPresented: shown, presenting: failure) { failure in
            if failure.failure.canResend, let trash {
                Button("Try Again") { Task { await trash.perform(failure.action) } }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { failure in
            Text(failure.message)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { if case .failed? = trash?.phase { true } else { false } },
                set: { if !$0 { trash?.dismiss() } })
    }
}

/// What `TrashAlertModifier` shows for one failure.
@MainActor private struct TrashFailure {
    let failure: SendFailure
    /// The action that was sent.
    let action: ContactTrash.Action

    private var done: String {
        switch action {
        case .restore: "Restored"
        case .purge: "Deleted"
        case .empty: "Emptied"
        }
    }

    private var target: String { action == .empty ? "trash" : "contact" }

    var title: String {
        switch failure {
        case .gone: "Not Found"
        case .rejected, .notSaved: "Not \(done)"
        case .outcomeUnknown: "Maybe Not \(done)"
        }
    }

    var message: String {
        switch failure {
        case .gone:
            // Empty gets a 404 only when the server has no trash route.
            action == .empty ? AppModel.message(for: .notFound) : "This contact was already deleted for good."
        case .rejected(let reason):
            "The server refused: \(reason)"
        case .notSaved(let error):
            AppModel.message(for: error)
        case .outcomeUnknown(let error):
            "Moor Cat can't tell whether the server \(done.lowercased()) the \(target). Try Again sends it again. "
                + AppModel.message(for: error)
        }
    }
}

private struct BulkEditAlertModifier: ViewModifier {
    let editor: BulkEditor

    func body(content: Content) -> some View {
        let failure: BulkEditFailure? = if case .failed(let failure, let edit) = editor.phase {
            BulkEditFailure(failure: failure, edit: edit)
        } else {
            nil
        }
        content.alert(failure?.title ?? "", isPresented: shown, presenting: failure) { failure in
            if failure.failure.canResend {
                Button("Try Again") { Task { await editor.apply(failure.edit) } }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { failure in
            Text(failure.message)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { if case .failed = editor.phase { true } else { false } }, set: { if !$0 { editor.dismiss() } })
    }
}

/// What `BulkEditAlertModifier` shows for one failure.
@MainActor private struct BulkEditFailure {
    let failure: SendFailure
    /// The change that was sent.
    let edit: BulkEdit

    var title: String {
        switch failure {
        case .gone: "Contact Not Found"
        case .rejected, .notSaved: "Contacts Not Changed"
        case .outcomeUnknown: "Contacts Maybe Not Changed"
        }
    }

    var message: String {
        switch failure {
        case .gone:
            "A selected contact is no longer on the server, so Meerkat changed none of them. "
                + "Check who is still selected, then tap Apply again."
        case .rejected(let reason):
            "The server refused the change: \(reason)"
        case .notSaved(let error):
            AppModel.message(for: error)
        case .outcomeUnknown(let error):
            "Moor Cat can't tell whether the server changed the contacts. Try Again sends the change again. "
                + AppModel.message(for: error)
        }
    }
}

private struct BirthdayReminderAlertModifier: ViewModifier {
    let writer: BirthdayReminderWriter?

    func body(content: Content) -> some View {
        let alert = writer?.alert
        content.alert(alert?.title ?? "", isPresented: shown, presenting: alert) { alert in
            switch alert {
            case .failed, .outcomeUnknown:
                Button("Try Again") { writer?.retry(alert.action) }
                Button("Cancel", role: .cancel) {}
            case .changed, .rejected:
                Button("OK", role: .cancel) {}
            }
        } message: { alert in
            Text(alert.message)
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { writer?.alert != nil }, set: { if !$0 { writer?.alert = nil } })
    }
}

@MainActor extension BirthdayReminderAlert {
    var title: String {
        switch self {
        case .changed: "Changed on the Server"
        case .rejected, .failed: "Birthday Reminder Not \(action.done.capitalized)"
        case .outcomeUnknown: "Birthday Reminder Maybe Not \(action.done.capitalized)"
        }
    }

    /// After a save that landed, the message says so first.
    var message: String {
        let saved: (what: String, reminder: String)
        switch action {
        case .follow: saved = ("The birthday was saved", "its reminder")
        case .addAfterCreate: saved = ("The contact was created", "its birthday reminder")
        case .add, .remove: return problem
        }
        if case .outcomeUnknown = self { return "\(saved.what). " + problem }
        return "\(saved.what), but \(saved.reminder) was not \(action.done). " + problem
    }

    private var problem: String {
        switch self {
        case .changed:
            "The birthday reminder changed on the server, so Moor Cat left it alone. The page shows the server's version."
        case .rejected(let reason, _):
            "The server refused the birthday reminder: \(reason)"
        case .failed(let error, _):
            AppModel.message(for: error)
        case .outcomeUnknown(let error, _):
            "Moor Cat can't tell whether the server \(action.done) the birthday reminder. Try Again checks first. "
                + AppModel.message(for: error)
        }
    }
}

extension BirthdayReminderAction {
    /// What the action does to the reminder, as a past participle.
    fileprivate var done: String {
        switch self {
        case .follow(let change): change.new == nil ? "deleted" : "moved"
        case .add, .addAfterCreate: "added"
        case .remove: "removed"
        }
    }
}
