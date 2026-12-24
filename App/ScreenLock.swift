import AppKit

/// Tells whether the screen is locked. While it is, nobody can see what they would be allowing.
final class ScreenLock: NSObject {
    private let onChange: (Bool) -> Void
    private var unlocking: Task<Void, Never>?

    /// `onChange` is called right away with the current state.
    init(onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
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

    @objc private func locked() {
        unlocking?.cancel()
        onChange(true)
    }

    /// Any program can post this notification, so the system is asked as well.
    @objc private func unlocked() {
        unlocking?.cancel()
        unlocking = Task {
            while !Task.isCancelled, Self.isLocked {
                try? await Task.sleep(for: .milliseconds(100))
            }
            // Locked again in the meantime.
            guard !Task.isCancelled else { return }
            onChange(false)
        }
    }

    /// The key is only there while the screen is locked. Without a session there is nobody to look.
    static var isLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
