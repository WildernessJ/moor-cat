import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "Moor Cat",
                systemImage: "person.2",
                description: Text("A client for your Meerkat CRM server. Nothing here yet.")
            )
        }
    }
}

#Preview {
    ContentView()
}
