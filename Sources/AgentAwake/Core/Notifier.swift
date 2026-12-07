import UserNotifications

/// Posts user notifications. A value type with closures so tests can record posts instead of touching
/// `UNUserNotificationCenter` (which needs a real app bundle).
struct Notifier: Sendable {
    var requestPermission: @Sendable () -> Void
    var post: @Sendable (String) -> Void

    static let live = Notifier(
        requestPermission: {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        },
        post: { body in
            let content = UNMutableNotificationContent()
            content.title = "AgentAwake"
            content.body = body
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    )
}
