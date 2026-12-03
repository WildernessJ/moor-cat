import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        switch model.phase {
        case .signedOut(let server, let notice):
            SignInView(prefill: server, notice: notice)
        case .signedIn(let server):
            NavigationStack {
                ContactListView(server: server)
            }
            .task { await model.refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.refresh() } }
            }
        }
    }
}
