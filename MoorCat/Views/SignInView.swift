import SwiftUI

struct SignInView: View {
    private enum Method { case password, token }
    private enum Field { case username, password }
    private enum Way { case form, browser }

    @Environment(AppModel.self) private var model
    let notice: String?
    @State private var server: String
    @State private var method = Method.password
    @State private var username = ""
    @State private var password = ""
    @State private var token = ""
    @State private var error: String?
    @State private var busy: Way?
    /// The way that Sign In Anyway goes on with.
    @State private var requested = Way.form
    @State private var confirmingUnencrypted = false
    @State private var authorization: DeviceAuthorization?
    @FocusState private var focus: Field?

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
                            .accessibilityIdentifier("sign-in-notice")
                    }
                }
                Section {
                    TextField("Server address", text: $server, prompt: Text("meerkat.example.org"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("server-field")
                    switch method {
                    case .password:
                        TextField("Username or email", text: $username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .focused($focus, equals: .username)
                            .accessibilityIdentifier("username-field")
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .focused($focus, equals: .password)
                            .accessibilityIdentifier("password-field")
                    case .token:
                        SecureField("API token", text: $token, prompt: Text("meerkat_…"))
                            .accessibilityIdentifier("token-field")
                    }
                } footer: {
                    switch method {
                    case .password:
                        Text("Moor Cat keeps only an API token it creates for this iPhone, never your password.")
                    case .token:
                        Text("Create an API token in your Meerkat server's settings. It stays in this iPhone's Keychain.")
                    }
                }
                Section {
                    Button { submit(.form) } label: {
                        if busy == .form {
                            ProgressView()
                        } else {
                            Text("Sign In")
                        }
                    }
                    .disabled(busy != nil || server.isEmpty || !hasSecret)
                    .accessibilityIdentifier("sign-in-button")
                } footer: {
                    if let error {
                        Text(error)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("sign-in-error")
                    }
                }
                Section {
                    Button { submit(.browser) } label: {
                        if busy == .browser {
                            ProgressView()
                        } else {
                            Text("Sign In with Your Browser")
                        }
                    }
                    .disabled(busy != nil || server.isEmpty)
                    .accessibilityIdentifier("browser-sign-in-button")
                } footer: {
                    Text("Also for single sign-on. Needs Meerkat 2.0 or later.")
                }
                Section {
                    Button(method == .password ? "Use an API token instead" : "Sign in with a password") {
                        switchMethod()
                    }
                    .disabled(busy != nil)
                    .accessibilityIdentifier("sign-in-method-button")
                }
            }
            .navigationTitle("Moor Cat")
            .alert(unencryptedConfirmation.title, isPresented: $confirmingUnencrypted) {
                Button("Cancel", role: .cancel) {}
                Button("Sign In Anyway") { signIn(requested) }
            } message: {
                Text(unencryptedConfirmation.message)
            }
            .onSubmit {
                if focus == .username {
                    focus = .password
                } else {
                    submit(.form)
                }
            }
            .sheet(item: $authorization) { DeviceSignInSheet(authorization: $0) }
        }
    }

    private var hasSecret: Bool {
        switch method {
        case .password: !username.isEmpty && !password.isEmpty
        case .token: !token.isEmpty
        }
    }

    private func switchMethod() {
        error = nil
        switch method {
        case .password:
            password = ""
            method = .token
        case .token:
            token = ""
            method = .password
        }
    }

    static func unencryptedConfirmation(secret: String) -> (title: String, message: String) {
        ("Sign in without encryption?",
         "This address starts with http://, so Moor Cat sends your \(secret) and your contacts "
             + "without encryption. A device on a network between this iPhone and the server can read them, "
             + "unless a VPN such as Tailscale encrypts the connection. "
             + "Use an https:// address if your server has one.")
    }

    private var unencryptedConfirmation: (title: String, message: String) {
        Self.unencryptedConfirmation(secret: requested == .form && method == .password ? "password" : "API token")
    }

    private func submit(_ way: Way) {
        guard busy == nil else { return }
        if ServerURL(userInput: server)?.isEncrypted == false {
            requested = way
            confirmingUnencrypted = true
        } else {
            signIn(way)
        }
    }

    private func signIn(_ way: Way) {
        guard busy == nil else { return }
        busy = way
        error = nil
        switch way {
        case .form: signInWithForm()
        case .browser: startBrowserSignIn()
        }
    }

    private func startBrowserSignIn() {
        Task {
            switch await model.startDeviceSignIn(serverInput: server) {
            case .started(let started):
                // As in `signInWithForm`: AutoFill must not offer to save what the form no longer needs.
                password = ""
                token = ""
                authorization = started
            case .failed(let message):
                error = message
            }
            busy = nil
        }
    }

    private func signInWithForm() {
        switch method {
        case .password:
            Task {
                error = await model.signIn(serverInput: server, identifier: username, password: password)
                busy = nil
            }
        case .token:
            let entered = token
            // Empty the secure field before the form goes away: otherwise AutoFill offers to save
            // the token in Passwords. The token belongs only in Moor Cat's Keychain item.
            token = ""
            Task {
                error = await model.signIn(serverInput: server, tokenInput: entered)
                if error != nil { token = entered }
                busy = nil
            }
        }
    }
}
