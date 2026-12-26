import Foundation
import IslandCore
import Observation

/// Takes what the bridges send and keeps the queue in step with them.
final class AppModel {
    let queue: RequestQueue
    let notices = Notices()
    let quiet: QuietMode
    let notchApps = NotchApps()
    let server = IslandServer(socketPath: Wire.socketPath)
    private let noticeWatch: NoticeWatch
    /// By path, one for every session with a request waiting.
    private var transcripts: [String: TranscriptWatch] = [:]
    private var isRunning = false

    init() {
        queue = RequestQueue()
        quiet = QuietMode(queue: queue, notices: notices, mayRest: { [notchApps] in PanelController.mode(beside: notchApps).mayRest })
        queue.mayOpen = { [notices] in !notices.isInApp($0) }
        queue.isInSight = { [notices] in notices.isInSight($0) }
        queue.onExpiry = { [notices] in notices.wentOn($0) }
        noticeWatch = NoticeWatch(notices: notices, quiet: quiet)
    }

    func start() throws(ServerError) {
        let events = try server.start()
        isRunning = true
        quiet.reminder.withdrawAll()
        Task {
            for await event in events {
                queue.handle(event)
                if case .message(let message, _) = event { notices.handle(message) }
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
