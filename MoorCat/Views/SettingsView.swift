import SwiftUI

extension AppStorage where Value == MapsApp {
    /// The one place that names the maps preference's key and default. A stored value that no case
    /// matches reads as Apple Maps. Write `@AppStorage()` with the parentheses: bare `@AppStorage`
    /// makes the view's memberwise init demand the value.
    init() { self.init(wrappedValue: .apple, "maps-app") }
}

extension AppStorage where Value == ContactHistoryLayout {
    /// The one place that names the contact page layout's key and default. A stored value that no
    /// case matches reads as `.separate`.
    init() { self.init(wrappedValue: .separate, "contact-history-layout") }
}

extension AppStorage where Value == ContactSort {
    /// The one place that names the contact list order's key and default. A stored value that no
    /// case matches reads as name A–Z.
    init() { self.init(wrappedValue: .nameAscending, "contact-sort") }
}

extension EnvironmentValues {
    @Entry var installedMaps: InstalledMaps = .appleOnly
    /// Opens the one Settings sheet, which the root presents above the tabs, so a Tabs switch
    /// that hides the current tab does not close it (#97).
    @Entry var showSettings = ShowSettingsAction {}
}

struct ShowSettingsAction: Sendable {
    let action: @MainActor @Sendable () -> Void
    init(_ action: @escaping @MainActor @Sendable () -> Void) { self.action = action }
    @MainActor func callAsFunction() { action() }
}

/// The gear on each tab's root screen.
struct SettingsButton: View {
    @Environment(\.showSettings) private var showSettings

    var body: some View {
        Button("Settings", systemImage: "gearshape") { showSettings() }
            .accessibilityIdentifier("settings-button")
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.installedMaps) private var installed
    @AppStorage() private var mapsChoice: MapsApp
    @AppStorage() private var historyLayout: ContactHistoryLayout
    @AppStorage(shown: .reminders) private var showReminders: Bool
    @AppStorage(shown: .birthdays) private var showBirthdays: Bool
    @AppStorage(shown: .activities) private var showActivities: Bool
    @AppStorage(shown: .journal) private var showJournal: Bool
    @State private var changingPassword = false
    let server: ServerURL

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    LabeledContent("Server") { HostNameText(server.url.host() ?? server.url.absoluteString) }
                    if !server.isEncrypted {
                        Label("Not encrypted", systemImage: "lock.open")
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("server-not-encrypted")
                    }
                    LabeledContent("Last updated", value: model.snapshot?.fetchedAt
                        .formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
                    Button("Change Password") { changingPassword = true }
                        .accessibilityIdentifier("change-password-button")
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
                Section {
                    Toggle("Timeline", isOn: Binding(get: { historyLayout == .timeline },
                                                     set: { historyLayout = $0 ? .timeline : .separate }))
                        .accessibilityIdentifier("timeline-toggle")
                } header: {
                    Text("Contact Page")
                } footer: {
                    Text("Shows notes, activities\(model.fieldSettings.release == .v2 ? ", life events" : "") and completed "
                        + "reminders in one list, newest first, as Meerkat's web page does.")
                }
                if model.canEdit { FieldSettingsSection() }
                if model.canEdit && model.fieldSettings.release == .v2 {
                    SelfContactSection()
                    BirthdayFilterSection()
                }
                if model.hasTrash {
                    Section {
                        NavigationLink("Trash") { TrashView() }
                            .accessibilityIdentifier("settings-trash")
                    } footer: {
                        Text("Contacts that you deleted. You can restore them.")
                    }
                }
                Section {
                    Toggle("Reminders", isOn: $showReminders)
                        .accessibilityIdentifier("show-reminders-tab")
                    Toggle("Birthdays", isOn: $showBirthdays)
                        .accessibilityIdentifier("show-birthdays-tab")
                    Toggle("Activities", isOn: $showActivities)
                        .accessibilityIdentifier("show-activities-tab")
                    Toggle("Journal", isOn: $showJournal)
                        .accessibilityIdentifier("show-journal-tab")
                } header: {
                    Text("Tabs")
                } footer: {
                    if !model.fieldSettings.enabled.contains(.birthday) {
                        Text("Birthdays stays hidden while the birthday field is off in Meerkat.")
                    }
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
        .fieldSettingsAlert(model.fieldSettingsEditor)
        .sheet(isPresented: $changingPassword) { ChangePasswordSheet(server: server) }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let marketing = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(marketing) (\(build))"
    }
}

/// A host name that wraps at large text sizes without hyphens that are not in it (#84). It breaks
/// after a dot first. A label too long for one line breaks between letters: the `zxx` language
/// ("no linguistic content") has no hyphenation dictionary. A hyphen in the name never ends a line,
/// so every hyphen on screen is part of the name. VoiceOver reads the name as it is.
struct HostNameText: View {
    let host: String

    init(_ host: String) { self.host = host }

    var body: some View {
        Text(Self.wrappable(host))
            .typesettingLanguage(Locale.Language(identifier: "zxx"))
            .accessibilityLabel(host)
    }

    /// Adds a zero-width space after each dot and makes each hyphen non-breaking (U+2011).
    nonisolated static func wrappable(_ host: String) -> String {
        host.replacingOccurrences(of: ".", with: ".\u{200B}")
            .replacingOccurrences(of: "-", with: "\u{2011}")
    }
}
