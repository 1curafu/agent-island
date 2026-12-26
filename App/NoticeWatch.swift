import AppKit
import IslandCore

/// Tells the notices which app you are in: with the agent already they need not open, and after a while they are over.
final class NoticeWatch {
    private let notices: Notices
    private var watching: Task<Void, Never>?
    /// Notices whose app has been found. Inside tmux and the like there is none.
    private var withApp: Set<UUID> = []

    init(notices: Notices, quiet: QuietMode) {
        self.notices = notices
        notices.isQuiet = { [weak quiet] in quiet?.decide() ?? false }
        notices.appOf = { AgentApp.running($0)?.processIdentifier }
        notices.appInFront = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        track { !notices.items.isEmpty } apply: { [weak self] in self?.keepWatching($0) }
    }

    private func keepWatching(_ isWaiting: Bool) {
        watching?.cancel()
        guard isWaiting else { return withApp = [] }
        watching = Task {
            while true {
                let hasApp = Set(notices.items.filter { AgentApp.running($0.origin) != nil }.map(\.id))
                // Its app has ended, and the agent with it.
                notices.removeAll { withApp.contains($0.id) && !hasApp.contains($0.id) }
                withApp = hasApp
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if Self.isSomebodyThere { notices.wasSeen(for: .seconds(2)) }
            }
        }
    }

    /// The app in front may stay there while you are away from the Mac.
    private static var isSomebodyThere: Bool {
        guard let anything = CGEventType(rawValue: ~0) else { return true }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anything) < 10
    }
}
