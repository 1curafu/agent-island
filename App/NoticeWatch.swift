import AppKit
import IslandCore

/// Knows whether you are in the app of an agent that waits: then a notice need not open, and after a while it is over.
final class NoticeWatch {
    private let notices: Notices
    private var watching: Task<Void, Never>?
    /// Notices whose app has been found. Inside tmux and the like there is none.
    private var withApp: Set<UUID> = []

    init(notices: Notices, quiet: QuietMode) {
        self.notices = notices
        notices.mayOpen = { [weak self, weak quiet] notice in
            quiet?.decide()
            return quiet?.isQuiet == false && self?.isInFront(notice) == false
        }
        track { !notices.items.isEmpty } apply: { [weak self] in self?.keepWatching($0) }
    }

    private func isInFront(_ notice: Notice) -> Bool {
        guard let app = AgentApp.running(notice.origin) else { return false }
        return app.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier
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
                if Self.isSomebodyThere { notices.wasSeen(for: .seconds(2), where: isInFront) }
            }
        }
    }

    /// The app in front may stay there while you are away from the Mac.
    private static var isSomebodyThere: Bool {
        guard let anything = CGEventType(rawValue: ~0) else { return true }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anything) < 10
    }
}
