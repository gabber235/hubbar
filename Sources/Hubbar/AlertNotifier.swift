import HubbarCore
import UserNotifications

/// Tells the person something with a macOS notification. It asks for permission the first
/// time there is something to tell, not at launch.
@MainActor
enum AlertNotifier {
    static func tell(_ alert: StudioAlert) { tell(alert.id, title: alert.title, body: alert.detail) }

    /// One with the same id takes the place of the one before.
    static func tell(_ id: String, title: String, body: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}
