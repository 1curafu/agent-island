import Foundation
import IslandCore
import Observation

/// Takes what the bridges send and keeps the queue in step with them.
final class AppModel {
    let queue: RequestQueue
    let quiet: QuietMode
    let notchApps = NotchApps()
    let server = IslandServer(socketPath: Wire.socketPath)
    /// By path, one for every session with a request waiting.
    private var transcripts: [String: TranscriptWatch] = [:]
    private var isRunning = false

    init() {
        queue = RequestQueue()
        quiet = QuietMode(queue: queue, mayRest: { [notchApps] in PanelController.mode(beside: notchApps).mayRest })
    }

    func start() throws(ServerError) {
        let events = try server.start()
        isRunning = true
        quiet.reminder.withdrawAll()
        Task {
            for await event in events {
                queue.handle(event)
                quiet.look()
            }
        }
        track { [queue] in Set(queue.items.compactMap(\.transcriptPath)) } apply: { [weak self] in self?.watch($0) }
    }

    /// Notices requests that are allowed in the terminal while they are on the panel.
    private func watch(_ paths: Set<String>) {
        for (path, transcript) in transcripts where !paths.contains(path) {
            transcript.stop()
            transcripts[path] = nil
        }
        for path in paths where transcripts[path] == nil {
            transcripts[path] = TranscriptWatch(path: path) { [weak queue] call in
                Task { @MainActor in queue?.started(call) }
            }
        }
    }

    func stop() {
        // A second copy ends at once, and the notifications belong to the first.
        guard isRunning else { return }
        queue.deferAll()
        quiet.reminder.withdrawAll()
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
