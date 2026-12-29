/// How the contact page shows notes, activities, life events and completed reminders. The raw values
/// are stored in UserDefaults: never rename one.
enum ContactHistoryLayout: String, Sendable {
    case separate, timeline
}
