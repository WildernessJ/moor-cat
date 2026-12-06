import SwiftUI

enum RootTab: String {
    case contacts, birthdays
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
            TabView(selection: $tab) {
                Tab("Contacts", systemImage: "person.2", value: RootTab.contacts) {
                    NavigationStack { ContactListView(server: server).contactDestinations() }
                }
                Tab("Birthdays", systemImage: "gift", value: RootTab.birthdays) {
                    NavigationStack { BirthdaysView().contactDestinations() }
                }
            }
            .task { await model.refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.refresh() } }
            }
        }
    }
}

extension View {
    /// Every tab's stack opens contacts the same way.
    func contactDestinations() -> some View {
        navigationDestination(for: ContactID.self) { ContactView(id: $0) }
    }
}
