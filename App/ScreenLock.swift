import AppKit
import IslandCore

/// Tells whether anybody can see the screen. Not while it is locked or dark, the screen saver runs or another user is in front:
/// then nobody would know what they are allowing.
final class ScreenLock: NSObject {
    private let watch: LockWatch

    /// `onChange` is called right away with the current state.
    init(grace: Duration = .seconds(10), onChange: @escaping (Bool) -> Void) {
        watch = LockWatch(grace: grace, isAway: { Self.isAway }, onChange: onChange)
        super.init()
        let reports = DistributedNotificationCenter.default(), session = NSWorkspace.shared.notificationCenter
        for name in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] {
            // Never active, this app would otherwise get these only when it is too late.
            reports.addObserver(self, selector: #selector(leave), name: .init(name), object: nil, suspensionBehavior: .deliverImmediately)
        }
        for name in ["com.apple.screenIsUnlocked", "com.apple.screensaver.didstop"] {
            reports.addObserver(self, selector: #selector(comeBack), name: .init(name), object: nil, suspensionBehavior: .deliverImmediately)
        }
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            session.addObserver(self, selector: #selector(leave), name: name, object: nil)
        }
        for name in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            session.addObserver(self, selector: #selector(comeBack), name: name, object: nil)
        }
    }

    @objc private func leave() { watch.reportedAway() }
    @objc private func comeBack() { watch.reportedBack() }

    /// Asks the system. The reports come up to a fifth of a second later, so the answer is passed on as well.
    func isAway() -> Bool {
        guard Self.isAway else { return false }
        watch.sawAway()
        return true
    }

    /// The same for asking often. In the background, because the system sometimes takes longer than a frame and the panel
    /// may be moving. Without the screen saver, which would fill the system's log; its report comes soon enough.
    func isLocked() async -> Bool {
        guard await Self.askWithoutSaver() else { return false }
        watch.sawAway()
        return true
    }

    @concurrent private static func askWithoutSaver() async -> Bool {
        SessionState.isAway(session: session, displayIsAsleep: displayIsAsleep, saverIsRunning: false)
    }

    private static var isAway: Bool {
        SessionState.isAway(
            session: session, displayIsAsleep: displayIsAsleep, saverIsRunning: saverIsRunning.map { $0() != 0 } ?? false
        )
    }

    private nonisolated static var session: [String: Any]? { CGSessionCopyCurrentDictionary() as? [String: Any] }
    private nonisolated static var displayIsAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    /// Private, so it may be missing. Then a report of the saver counts for ten seconds, and after that only a lock does.
    private static let saverIsRunning: (@convention(c) () -> UInt8)? = {
        let login = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY)
        return dlsym(login, "SACScreenSaverIsRunning").map { unsafeBitCast($0, to: (@convention(c) () -> UInt8).self) }
    }()
}
