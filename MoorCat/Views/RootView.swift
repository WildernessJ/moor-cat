import SwiftUI

enum RootTab: String {
    case contacts, birthdays

    static func visible(for settings: FieldSettings) -> [RootTab] {
        settings.enabled.contains(.birthday) ? [.contacts, .birthdays] : [.contacts]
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

    @ViewBuilder private func signedIn(server: ServerURL) -> some View {
        if RootTab.visible(for: model.snapshot?.fieldSettings ?? .default) == [.contacts] {
            NavigationStack { ContactListView(server: server).contactDestinations() }
        } else {
            TabView(selection: $tab) {
                Tab("Contacts", systemImage: "person.2", value: RootTab.contacts) {
                    NavigationStack { ContactListView(server: server).contactDestinations() }
                }
                Tab("Birthdays", systemImage: "gift", value: RootTab.birthdays) {
                    NavigationStack { BirthdaysView().contactDestinations() }
                }
            }
        }
    }
}

extension View {
    func contactDestinations() -> some View {
        navigationDestination(for: ContactID.self) { ContactView(id: $0) }
    }
}
