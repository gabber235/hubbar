import HubbarCore
import UserNotifications

/// Tells the person about an alert with a macOS notification. It asks for permission the first
/// time there is something to tell, not at launch.
@MainActor
enum AlertNotifier {
    static func tell(_ alert: StudioAlert) {
        let (id, title, body) = (alert.id, alert.title, alert.detail)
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
