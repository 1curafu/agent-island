import IslandCore
import UserNotifications

/// Tells of requests that quiet mode holds back: who waits and where, never what for. A notification is no place to
/// decide, and it may be seen on a locked screen.
class Reminder: NSObject, UNUserNotificationCenterDelegate {
    /// What may be told of somebody who waits.
    struct Waiting: Equatable {
        let id: UUID
        let title: String
        let project: String

        init(_ request: PermissionRequest) {
            id = request.id
            title = request.choice == nil ? String(localized: "\(request.agent.name) is waiting") : Self.isAsking(request.agent)
            project = request.project
        }

        init(_ notice: Notice) {
            id = notice.id
            title = Self.isAsking(notice.agent)
            project = notice.project
        }

        private static func isAsking(_ agent: AgentKind) -> String { String(localized: "\(agent.name) is asking") }
    }

    var onClick: () -> Void = {}
    /// There is no permission for the requests that wait now.
    var onRefusal: () -> Void = {}
    private var waiting: [Waiting] = []
    /// A film that is paused and goes on holds the same request back again.
    private var told: [UUID] = []
    private var asking: Task<Bool, Never>?

    /// macOS asks you the first time. It refuses every further question while that one is open, so all wait for
    /// the same answer. Without a permission the icon and the strip remain.
    @discardableResult
    func askForPermission() async -> Bool {
        if let asking { return await asking.value }
        let asking = Task { await ask() }
        self.asking = asking
        // You may change your mind in System Settings.
        defer { self.asking = nil }
        return await asking.value
    }

    /// One for each request, once. Those that are not held back any more disappear.
    func show(_ requests: [Waiting]) {
        withdraw(Set(waiting.map(\.id)).subtracting(requests.map(\.id)))
        waiting = requests
        guard requests.contains(where: { !told.contains($0.id) }) else { return }
        Task {
            guard await askForPermission() else { return onRefusal() }
            for request in waiting where !told.contains(request.id) {
                told = told.suffix(99) + [request.id]
                post(request)
            }
        }
    }

    func ask() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: .alert)) == true
    }

    /// Whether you have said no, without asking.
    func isRefused() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    func post(_ request: Waiting) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.project
        content.threadIdentifier = "waiting"
        center.add(UNNotificationRequest(identifier: request.id.uuidString, content: content, trigger: nil))
    }

    func withdraw(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids.map(\.uuidString))
    }

    /// Nobody waits any more when the app ends, and after a crash they would stay.
    func withdrawAll() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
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
