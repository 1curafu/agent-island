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
        onChange(isLocked)
    }

    @objc private func locked() {
        unlocking?.cancel()
        onChange(true)
    }

    /// Any program can post this notification, so the system is asked as well.
    @objc private func unlocked() {
        unlocking?.cancel()
        unlocking = Task {
            while isLocked {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            onChange(false)
        }
    }

    private var isLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
