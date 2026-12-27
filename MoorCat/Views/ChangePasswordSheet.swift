import SwiftUI

/// Changes the account's password on the server. The three fields live only here, and they keep
/// what the user typed after a failure, so Save sends it again.
struct ChangePasswordSheet: View {
    private enum Field { case current, new, confirmation }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let server: ServerURL
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var isBusy = false
    @State private var isChanged = false
    @FocusState private var focus: Field?

    var body: some View {
        let change = change
        NavigationStack {
            Form {
                if !server.isEncrypted {
                    Section {
                        Label("This server's address starts with http://, so both passwords go to it without encryption.",
                              systemImage: "lock.open")
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("change-password-not-encrypted")
                    }
                }
                Section {
                    SecureField("Current password", text: $current)
                        .textContentType(.password)
                        .submitLabel(.next)
                        .focused($focus, equals: .current)
                        .accessibilityIdentifier("current-password-field")
                    SecureField("New password", text: $new)
                        .textContentType(.newPassword)
                        .submitLabel(.next)
                        .focused($focus, equals: .new)
                        .accessibilityIdentifier("new-password-field")
                    SecureField("New password again", text: $confirmation)
                        .textContentType(.newPassword)
                        .submitLabel(.done)
                        .focused($focus, equals: .confirmation)
                        .accessibilityIdentifier("confirm-password-field")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if case .failure(let problem) = change, let message = AppModel.message(for: problem) {
                            Text(message)
                                .accessibilityIdentifier("change-password-problem")
                        }
                        if let error {
                            Text(error)
                                .foregroundStyle(.red)
                                .accessibilityIdentifier("change-password-error")
                        }
                        Text("An account that signs in only with single sign-on has no password, so you can't change it here.")
                    }
                }
                .disabled(isBusy)
            }
            .navigationTitle("Change Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isBusy)
                        .accessibilityIdentifier("change-password-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy {
                        ProgressView()
                    } else {
                        Button("Save", action: save)
                            .disabled((try? change.get()) == nil)
                            .accessibilityIdentifier("change-password-save")
                    }
                }
            }
            .onSubmit {
                switch focus {
                case .current: focus = .new
                case .new: focus = .confirmation
                case .confirmation, nil: save()
                }
            }
            .alert("Password Changed", isPresented: $isChanged) {
                Button("OK") { dismiss() }
            } message: {
                Text("This iPhone stays signed in.")
            }
        }
        .interactiveDismissDisabled(isBusy)
        .onAppear { focus = .current }
    }

    /// What Save sends, or why it can't yet.
    private var change: Result<PasswordChange, PasswordChange.Problem> {
        Result { () throws(PasswordChange.Problem) in
            try PasswordChange(current: current, new: new, confirmation: confirmation)
        }
    }

    private func save() {
        guard !isBusy, case .success(let change) = change else { return }
        isBusy = true
        error = nil
        focus = nil
        Task {
            error = await model.changePassword(change)
            isBusy = false
            isChanged = error == nil
        }
    }
}
