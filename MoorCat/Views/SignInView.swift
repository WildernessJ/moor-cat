import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    let notice: String?
    @State private var server: String
    @State private var token = ""
    @State private var error: String?
    @State private var isBusy = false

    init(prefill: ServerURL?, notice: String?) {
        _server = State(initialValue: prefill?.url.absoluteString ?? "")
        self.notice = notice
    }

    var body: some View {
        NavigationStack {
            Form {
                if let notice {
                    Section {
                        Label(notice, systemImage: "exclamationmark.triangle")
                    }
                }
                Section {
                    TextField("Server address", text: $server, prompt: Text("meerkat.example.org"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("server-field")
                    SecureField("API token", text: $token, prompt: Text("meerkat_…"))
                        .accessibilityIdentifier("token-field")
                } footer: {
                    Text("Create an API token in your Meerkat server's settings. It stays in this iPhone's Keychain.")
                }
                Section {
                    Button(action: submit) {
                        if isBusy {
                            ProgressView()
                        } else {
                            Text("Sign In")
                        }
                    }
                    .disabled(isBusy || server.isEmpty || token.isEmpty)
                    .accessibilityIdentifier("sign-in-button")
                } footer: {
                    if let error {
                        Text(error)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("sign-in-error")
                    }
                }
            }
            .navigationTitle("Moor Cat")
            .onSubmit(submit)
        }
    }

    private func submit() {
        guard !isBusy else { return }
        isBusy = true
        error = nil
        let entered = token
        // Empty the secure field before the form goes away: otherwise AutoFill offers to save
        // the token in Passwords. The token belongs only in Moor Cat's Keychain item.
        token = ""
        Task {
            error = await model.signIn(serverInput: server, tokenInput: entered)
            if error != nil { token = entered }
            isBusy = false
        }
    }
}
