import AppKit

/// Tells whether the screen is locked. While it is, nobody can see what they would be allowing.
final class ScreenLock: NSObject {
    private let onChange: (Bool) -> Void
    private let grace: Duration
    private var checking: Task<Void, Never>?

    /// `onChange` is called right away with the current state.
    /// - Parameter grace: how long the system may take to say itself that the screen is locked.
    init(grace: Duration = .seconds(10), onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        self.grace = grace
        super.init()
        let center = DistributedNotificationCenter.default()
        // Never active, this app would otherwise get these only when it is too late.
        center.addObserver(
            self, selector: #selector(locked), name: .init("com.apple.screenIsLocked"), object: nil,
            suspensionBehavior: .deliverImmediately
        )
        center.addObserver(
            self, selector: #selector(unlocked), name: .init("com.apple.screenIsUnlocked"), object: nil,
            suspensionBehavior: .deliverImmediately
        )
        onChange(Self.isLocked)
    }

    // Any program can post these notifications, so the system is asked as well.

    /// Believed at once. A false report must not keep requests away until the next real unlock, though.
    @objc private func locked() {
        onChange(true)
        check { [grace] in
            try? await Task.sleep(for: grace)
            return !Self.isLocked
        }
    }

    @objc private func unlocked() {
        check {
            while !Task.isCancelled, Self.isLocked {
                try? await Task.sleep(for: .milliseconds(100))
            }
            return true
        }
    }

    private func check(_ isUnlocked: @escaping () async -> Bool) {
        checking?.cancel()
        checking = Task {
            // Cancelled: locked or unlocked again in the meantime.
            guard await isUnlocked(), !Task.isCancelled else { return }
            onChange(false)
        }
    }

    /// The key is only there while the screen is locked. Without a session there is nobody to look.
    static var isLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
