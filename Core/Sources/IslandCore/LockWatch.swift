import Foundation

/// Decides whether requests may be shown: not while the screen is locked, the screen saver runs or another user is in
/// front. Any program can report that this has begun or ended, so the system is asked as well.
@MainActor
public final class LockWatch {
    private let grace: Duration
    private let interval: Duration
    private let isAway: () -> Bool
    private let onChange: (Bool) -> Void
    private var believed: Bool
    private var checking: Task<Void, Never>?

    /// `onChange` is called right away with the current state.
    /// - Parameters:
    ///   - grace: how long the system may take to say itself that nobody can see the screen.
    ///   - interval: how often it is asked again when it may take longer.
    public init(
        grace: Duration = .seconds(10), interval: Duration = .seconds(1),
        isAway: @escaping () -> Bool, onChange: @escaping (Bool) -> Void
    ) {
        self.grace = grace
        self.interval = interval
        self.isAway = isAway
        self.onChange = onChange
        believed = isAway()
        onChange(believed)
        if believed { reportedBack() }
    }

    /// Believed at once. A false report must not keep requests away until the next real unlock, though.
    public func reportedAway() {
        believe(true)
        check { [self] in
            // Time in which the Mac sleeps does not count.
            try await Task.sleep(for: grace, clock: .suspending)
            if !isAway() {
                believe(false)
                // Unless the system was just slow: then the request would stay on a locked screen.
                try await ask(every: interval) { !isAway() }
                believe(true)
            }
            // The report of the end may get lost.
            try await ask(every: interval) { isAway() }
            believe(false)
        }
    }

    /// The panel has asked the system itself, before any report. To be called as often as it likes.
    public func sawAway() {
        if !believed { reportedAway() }
    }

    public func reportedBack() {
        check { [self] in
            // The system is a moment behind. Longer than that only when the report was wrong, or the saver has ended
            // and the screen is still locked.
            try await ask(every: .milliseconds(100), atMost: 50) { isAway() }
            try await ask(every: interval) { isAway() }
            believe(false)
        }
    }

    private func believe(_ away: Bool) {
        guard away != believed else { return }
        believed = away
        onChange(away)
    }

    private func ask(every interval: Duration, atMost times: Int = .max, while holds: () -> Bool) async throws {
        var left = times
        while left > 0, holds() {
            left -= 1
            try await Task.sleep(for: interval, clock: .suspending)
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
