import SwiftUI

enum RootTab: String {
    case contacts, reminders, birthdays

    /// Reminders has no field in Meerkat, so its tab always shows.
    static func visible(for settings: FieldSettings) -> [RootTab] {
        settings.enabled.contains(.birthday) ? [.contacts, .reminders, .birthdays] : [.contacts, .reminders]
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("root-tab") private var tab = RootTab.contacts

    var body: some View {
        switch model.phase {
        case .signedOut(let server, let notice):
            SignInView(prefill: server, notice: notice)
        case .signedIn(let server):
            signedIn(server: server)
                .task { await model.refresh() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await model.refresh() } }
                }
        }
    }

    private func signedIn(server: ServerURL) -> some View {
        let tabs = RootTab.visible(for: model.snapshot?.fieldSettings ?? .default)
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
        }
        // The restored or selected tab can disappear when a refresh turns its field off.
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
