import Foundation
import IslandCore
import Observation

/// Takes what the bridges send and keeps the queue in step with them.
final class AppModel {
    let queue = RequestQueue()
    let server = IslandServer(socketPath: Wire.socketPath)

    func start() throws(ServerError) {
        let events = try server.start()
        Task {
            for await event in events { handle(event) }
        }
    }

    func stop() {
        queue.deferAll()
        server.stop()
    }

    private func handle(_ event: ServerEvent) {
        switch event {
        case .message(let message, let connection):
            guard message.needsReply else { return queue.settle(by: message) }
            guard let request = PermissionRequest(message: message, connectionID: connection.id) else {
                return connection.reply(.deferToAgent)
            }
            queue.enqueue(request) { connection.reply($0) }
            connection.accept()
        case .closed(let id):
            queue.withdraw(id)
        }
    }
}

/// Calls `apply` with what `read` returns, now and whenever something `read` looked at has changed.
func track<Value>(_ read: @escaping @MainActor @Sendable () -> Value, apply: @escaping @MainActor @Sendable (Value) -> Void) {
    let value = withObservationTracking(read) {
        // Called just before the change; by the next turn of the main actor it has happened.
        Task { @MainActor in track(read, apply: apply) }
    }
    apply(value)
}
