import Foundation

/// Decides whether requests may be shown. Any program can report that the screen has been locked or unlocked,
/// so the system is asked as well.
@MainActor
public final class LockWatch {
    private let grace: Duration
    private let interval: Duration
    private let isLocked: () -> Bool
    private let onChange: (Bool) -> Void
    private var checking: Task<Void, Never>?

    /// `onChange` is called right away with the current state.
    /// - Parameters:
    ///   - grace: how long the system may take to say itself that the screen is locked.
    ///   - interval: how often it is asked again after a report it did not confirm.
    public init(
        grace: Duration = .seconds(10), interval: Duration = .seconds(1),
        isLocked: @escaping () -> Bool, onChange: @escaping (Bool) -> Void
    ) {
        self.grace = grace
        self.interval = interval
        self.isLocked = isLocked
        self.onChange = onChange
        onChange(isLocked())
    }

    /// Believed at once. A false report must not keep requests away until the next real unlock, though.
    public func reportedLocked() {
        onChange(true)
        check { [grace, interval, isLocked, onChange] in
            // Time in which the Mac sleeps does not count.
            try await Task.sleep(for: grace, clock: .suspending)
            guard !isLocked() else { return }
            onChange(false)
            // Unless the system was just slow: then the request would stay on a locked screen.
            while !isLocked() { try await Task.sleep(for: interval, clock: .suspending) }
            onChange(true)
        }
    }

    public func reportedUnlocked() {
        check { [isLocked, onChange] in
            while isLocked() { try await Task.sleep(for: .milliseconds(100), clock: .suspending) }
            onChange(false)
        }
    }

    /// A new report ends the check of the one before: its next sleep throws.
    private func check(_ report: @escaping () async throws -> Void) {
        checking?.cancel()
        checking = Task {
            guard !Task.isCancelled else { return }
            try? await report()
        }
    }
}
