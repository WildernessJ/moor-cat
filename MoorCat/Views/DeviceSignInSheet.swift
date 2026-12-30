import AuthenticationServices
import SwiftUI

/// Shows the code of a browser sign-in and waits for the approval. Its task owns the wait, so closing
/// the sheet ends it.
struct DeviceSignInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let authorization: DeviceAuthorization
    @State private var browser = ApprovalBrowser()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Text(error)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("device-sign-in-error")
                } else {
                    waiting
                }
            }
            .navigationTitle("Browser Sign-In")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("device-sign-in-cancel")
                }
            }
        }
        .task {
            error = await model.finishDeviceSignIn(authorization)
            browser.close()
        }
    }

    @ViewBuilder private var waiting: some View {
        Section {
            Text(authorization.userCode)
                .font(.system(.largeTitle, design: .monospaced, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .typesettingLanguage(Locale.Language(identifier: "zxx"))
                .textSelection(.enabled)
                .speechSpellsOutCharacters()
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("device-user-code")
        } footer: {
            Text("In the browser, sign in to your Meerkat server and approve this iPhone. "
                + "Approve only if the browser shows this same code. "
                + "If it shows another page after you sign in, close it and open it again.")
        }
        Section {
            Button("Open Browser", systemImage: "safari") { browser.open(authorization.approvalURL) }
                .accessibilityIdentifier("open-browser-button")
        } footer: {
            HStack {
                ProgressView()
                Text("Waiting for your approval…")
                    .accessibilityIdentifier("device-sign-in-waiting")
            }
        }
        Section("Or Approve on Another Device") {
            Text("Open this address and enter the code:")
            HostNameText(authorization.approvalPage.absoluteString)
                .accessibilityIdentifier("device-approval-page")
        }
    }
}

/// The browser over the app. It shares Safari's cookies, so a user who is signed in to Meerkat there
/// only has to approve. The approval page calls nothing back: the app learns the result from its polls.
@MainActor
private final class ApprovalBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var window: UIWindow?

    func open(_ url: URL) {
        window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard window != nil else { return }
        session?.cancel()
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { @Sendable _, _ in }
        session.presentationContextProvider = self
        session.start()
        self.session = session
    }

    func close() {
        session?.cancel()
        session = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window! }
}
