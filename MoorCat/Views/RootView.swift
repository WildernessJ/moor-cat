import SwiftUI

enum RootTab: String {
    case contacts, reminders, birthdays, journal

    /// Reminders has no field in Meerkat, so its tab always shows. An empty journal gets no tab
    /// (ADR-0007).
    static func visible(for snapshot: Snapshot?) -> [RootTab] {
        var tabs: [RootTab] = [.contacts, .reminders]
        if (snapshot?.fieldSettings ?? .default).enabled.contains(.birthday) { tabs.append(.birthdays) }
        if snapshot?.journal.notes.isEmpty == false { tabs.append(.journal) }
        return tabs
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("root-tab") private var tab = RootTab.contacts
    @State private var installedMaps = InstalledMaps.appleOnly

    var body: some View {
        switch model.phase {
        case .signedOut(let server, let notice):
            SignInView(prefill: server, notice: notice)
        case .signedIn(let server):
            signedIn(server: server)
                .environment(\.installedMaps, installedMaps)
                .task { await model.refreshIfDue() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await model.refreshIfDue() } }
                }
                // Each return to the app, since a maps app may have been deleted or installed meanwhile.
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { installedMaps = InstalledMaps(canOpen: UIApplication.shared.canOpenURL) }
                }
        }
    }

    private func signedIn(server: ServerURL) -> some View {
        let tabs = RootTab.visible(for: model.snapshot)
        return TabView(selection: $tab) {
            Tab("Contacts", systemImage: "person.2", value: RootTab.contacts) {
                NavigationStack { ContactListView(server: server).contactDestinations() }
            }
            Tab("Reminders", systemImage: "bell", value: RootTab.reminders) {
                NavigationStack { RemindersView().contactDestinations() }
            }
            if tabs.contains(.birthdays) {
                Tab("Birthdays", systemImage: "gift", value: RootTab.birthdays) {
                    NavigationStack { BirthdaysView().contactDestinations() }
                }
            }
            if tabs.contains(.journal) {
                Tab("Journal", systemImage: "book", value: RootTab.journal) {
                    NavigationStack { JournalView().contactDestinations() }
                }
            }
        }
        // The restored or selected tab can disappear when a refresh turns its field off or empties
        // the journal.
        .onChange(of: tabs, initial: true) { _, tabs in
            if !tabs.contains(tab) { tab = .contacts }
        }
    }
}

extension View {
    func contactDestinations() -> some View {
        navigationDestination(for: ContactID.self) { ContactView(id: $0) }
    }
}
