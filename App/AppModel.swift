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
            for await event in events { queue.handle(event) }
        }
    }

    func stop() {
        queue.deferAll()
        server.stop()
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
