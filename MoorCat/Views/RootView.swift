import SwiftUI

/// In tab bar order. An iPhone tab bar shows five tabs; a sixth puts the last ones under "More".
enum RootTab: String {
    case contacts, reminders, birthdays, activities, journal

    /// The tabs a Settings switch can hide. Contacts always shows.
    static let optional: [RootTab] = [.reminders, .birthdays, .activities, .journal]

    /// Every tab shows unless its Settings switch hides it. Birthdays also needs Meerkat's
    /// birthday field, whatever its switch says (ADR-0007).
    /// No tab bar when Contacts is the only tab (ADR-0007 addendum 2026-12-10).
    static func showsTabBar(_ tabs: [RootTab]) -> Bool { tabs.count > 1 }

    static func visible(for snapshot: Snapshot?, hidden: Set<RootTab> = []) -> [RootTab] {
        let birthdays = (snapshot?.fieldSettings ?? .default).enabled.contains(.birthday)
        return [.contacts, .reminders, .birthdays, .activities, .journal].filter { tab in
            tab == .contacts || (!hidden.contains(tab) && (tab != .birthdays || birthdays))
        }
    }
}

extension WidgetLink {
    /// The tab to select. A contact's page opens on Contacts, and so does the link to a hidden tab.
    func tab(among visible: [RootTab]) -> RootTab {
        let wanted: RootTab = switch self {
        case .reminders: .reminders
        case .birthdays: .birthdays
        case .contact: .contacts
        }
        return visible.contains(wanted) ? wanted : .contacts
    }
}

extension AppStorage where Value == Bool {
    /// The one place that names a tab switch's key and default: shown. Write the label
    /// (`@AppStorage(shown: .journal)`) so the call can't reach another Bool preference.
    init(shown tab: RootTab) { self.init(wrappedValue: true, "show-\(tab.rawValue)-tab") }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("root-tab") private var tab = RootTab.contacts
    @State private var installedMaps = InstalledMaps.appleOnly
    @State private var showsSettings = false
    /// The pages open on the Contacts tab.
    @State private var contactsPath = NavigationPath()
    /// The one day clock: the Reminders badge and the Reminders and Birthdays tabs read it.
    @State private var today = CalendarDay(.now, in: .current)
    @AppStorage(shown: .reminders) private var showReminders: Bool
    @AppStorage(shown: .birthdays) private var showBirthdays: Bool
    @AppStorage(shown: .activities) private var showActivities: Bool
    @AppStorage(shown: .journal) private var showJournal: Bool

    private var hiddenTabs: Set<RootTab> {
        Set(zip(RootTab.optional, [showReminders, showBirthdays, showActivities, showJournal]).filter { !$0.1 }.map(\.0))
    }

    var body: some View {
        switch model.phase {
        case .signedOut(let server, let notice):
            SignInView(prefill: server, notice: notice)
                // Sign Out in Settings removes the sheet with the tabs. The next account starts with
                // Settings closed and no page open.
                .onAppear {
                    showsSettings = false
                    contactsPath = NavigationPath()
                }
        case .signedIn(let server):
            signedIn(server: server)
                .environment(\.showSettings, ShowSettingsAction { showsSettings = true })
                .sheet(isPresented: $showsSettings) { SettingsView(server: server) }
                // A change can fail after Settings closed. While it is open, it shows the alert itself.
                .fieldSettingsAlert(showsSettings ? nil : model.fieldSettingsEditor)
                .onOpenURL { url in
                    if let link = WidgetLink(url) { open(link) }
                }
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

    private var visibleTabs: [RootTab] { RootTab.visible(for: model.snapshot, hidden: hiddenTabs) }

    /// Works before the first snapshot of a launch too: the contact's page fills in when it loads.
    private func open(_ link: WidgetLink) {
        showsSettings = false
        tab = link.tab(among: visibleTabs)
        // Added to the path, never replacing it: an editor open on a page below keeps its draft.
        if case .contact(let id) = link { contactsPath.open(id) }
    }

    private func signedIn(server: ServerURL) -> some View {
        let tabs = visibleTabs
        return Group {
            if RootTab.showsTabBar(tabs) {
                tabView(tabs)
            } else {
                // A tab bar with one tab only takes space (ADR-0007 addendum 2026-12-10).
                NavigationStack(path: $contactsPath) { ContactListView(path: $contactsPath) }
            }
        }
        // The restored or selected tab can disappear when a refresh turns its field off or a
        // Settings switch hides it.
        .onChange(of: tabs, initial: true) { _, tabs in
            if !tabs.contains(tab) { tab = .contacts }
        }
        .tracksToday($today)
    }

    private func tabView(_ tabs: [RootTab]) -> some View {
        TabView(selection: $tab) {
            Tab("Contacts", systemImage: "person.2", value: RootTab.contacts) {
                NavigationStack(path: $contactsPath) { ContactListView(path: $contactsPath) }
            }
            if tabs.contains(.reminders) {
                Tab("Reminders", systemImage: "bell", value: RootTab.reminders) {
                    NavigationStack { RemindersView(today: today).contactDestinations() }
                }
                .badge(model.snapshot?.dueReminderCount(today: today) ?? 0)
            }
            if tabs.contains(.birthdays) {
                Tab("Birthdays", systemImage: "gift", value: RootTab.birthdays) {
                    NavigationStack { BirthdaysView(today: today).contactDestinations() }
                }
            }
            if tabs.contains(.activities) {
                Tab("Activities", systemImage: "calendar", value: RootTab.activities) {
                    NavigationStack { ActivitiesView().contactDestinations() }
                }
            }
            if tabs.contains(.journal) {
                Tab("Journal", systemImage: "book", value: RootTab.journal) {
                    NavigationStack { JournalView().contactDestinations() }
                }
            }
        }
    }
}

extension NavigationPath {
    /// Appends the contact, unless its page is already on top. A path doesn't say what it holds, so
    /// this compares it with the same path with the contact on top.
    mutating func open(_ id: ContactID) {
        var onTop = self
        if !isEmpty { onTop.removeLast() }
        onTop.append(id)
        if self != onTop { append(id) }
    }
}

extension View {
    func contactDestinations() -> some View {
        navigationDestination(for: ContactID.self) { ContactView(id: $0) }
    }
}
