import AppKit
import IslandCore

/// Tells whether the screen is locked. While it is, nobody can see what they would be allowing.
final class ScreenLock: NSObject {
    private let watch: LockWatch

    /// `onChange` is called right away with the current state.
    init(grace: Duration = .seconds(10), onChange: @escaping (Bool) -> Void) {
        watch = LockWatch(grace: grace, isLocked: { Self.isLocked }, onChange: onChange)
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
    }

    @objc private func locked() { watch.reportedLocked() }
    @objc private func unlocked() { watch.reportedUnlocked() }

    /// The key is only there while the screen is locked. Without a session there is nobody to look.
    static var isLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
