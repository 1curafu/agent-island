import IslandCore
import UserNotifications

/// Tells of requests that quiet mode holds back: who waits and where, never what for. A notification is no place to
/// decide, and it may be seen on a locked screen.
class Reminder: NSObject, UNUserNotificationCenterDelegate {
    var onClick: () -> Void = {}
    private var waiting: Set<UUID> = []
    /// A film that is paused and goes on holds the same request back again.
    private var told: [UUID] = []

    /// One for each request, once. Those that are not held back any more disappear.
    func show(_ requests: [PermissionRequest]) {
        let before = waiting
        waiting = Set(requests.map(\.id))
        withdraw(before.subtracting(waiting))
        for request in requests where !told.contains(request.id) {
            told = told.suffix(99) + [request.id]
            post(request)
        }
    }

    func post(_ request: PermissionRequest) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(request.agent.name) is waiting")
        content.body = request.project
        content.threadIdentifier = "waiting"
        Task {
            // Asks you only the first time. Without a permission the icon and the strip remain.
            guard (try? await center.requestAuthorization(options: .alert)) == true, waiting.contains(request.id) else { return }
            try? await center.add(UNNotificationRequest(identifier: request.id.uuidString, content: content, trigger: nil))
        }
    }

    func withdraw(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids.map(\.uuidString))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await clicked()
    }

    private func clicked() { onClick() }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }
}
