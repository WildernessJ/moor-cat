import SwiftUI

extension AppStorage where Value == MapsApp {
    /// The one place that names the maps preference's key and default. A stored value that no case
    /// matches reads as Apple Maps. Write `@AppStorage()` with the parentheses: bare `@AppStorage`
    /// makes the view's memberwise init demand the value.
    init() { self.init(wrappedValue: .apple, "maps-app") }
}

extension EnvironmentValues {
    @Entry var installedMaps: InstalledMaps = .appleOnly
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.installedMaps) private var installed
    @AppStorage() private var mapsChoice: MapsApp
    let server: ServerURL

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    LabeledContent("Server", value: server.url.host() ?? server.url.absoluteString)
                    LabeledContent("Last updated", value: model.snapshot?.fetchedAt
                        .formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
                    if let notice = model.snapshot?.missingFeatures.notice {
                        Text(notice)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("missing-features")
                    }
                    // No dismiss: signing out removes the tab view that presents this sheet.
                    Button("Sign Out", role: .destructive) { model.signOut() }
                        .accessibilityIdentifier("sign-out-button")
                }
                Section {
                    Picker("Open in", selection: Binding(get: { installed.effective(mapsChoice) },
                                                         set: { mapsChoice = $0 })) {
                        ForEach(installed.choices, id: \.self) { Text($0.name).tag($0) }
                    }
                    .accessibilityIdentifier("maps-app-picker")
                } header: {
                    Text("Addresses")
                } footer: {
                    Text(installed.footer)
                }
                Section("About") {
                    LabeledContent("Version", value: Self.version)
                    Text("Not an official Meerkat app. MIT license.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("settings-done")
                }
            }
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let marketing = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(marketing) (\(build))"
    }
}
