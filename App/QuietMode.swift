import AppKit
import IOKit.pwr_mgt
import IslandCore
import Observation

/// Decides whether requests may come on screen by themselves, and gives back those whose agent you go to.
@Observable
final class QuietMode: NSObject {
    var isSwitchedOn = UserDefaults.standard.bool(forKey: "quietMode") {
        didSet {
            UserDefaults.standard.set(isSwitchedOn, forKey: "quietMode")
            look()
            // Now you know what for, and no film is in the way of the question.
            if isSwitchedOn { Task { await reminder.askForPermission() } }
        }
    }

    @ObservationIgnored private let queue: RequestQueue
    @ObservationIgnored private let notices: Notices
    @ObservationIgnored let reminder: Reminder
    /// Whether a strip can stay at the notch and show that somebody waits.
    @ObservationIgnored private let mayRest: () -> Bool
    @ObservationIgnored private let holders: () -> [[Int32]]
    @ObservationIgnored private let fullScreenApp: (String) -> Int32?
    @ObservationIgnored private var looking: Task<Void, Never>?
    /// The app you are in.
    @ObservationIgnored private var appInFront = NSWorkspace.shared.frontmostApplication
    @ObservationIgnored private var hasTakenKeyboard = false

    init(
        queue: RequestQueue, notices: Notices = Notices(), reminder: Reminder = Reminder(), mayRest: @escaping () -> Bool,
        fullScreenApp: @escaping (String) -> Int32? = { ScreenUse.fullScreenApp(on: $0) },
        holders: @escaping () -> [[Int32]] = { ScreenUse.holders }
    ) {
        self.queue = queue
        self.notices = notices
        self.reminder = reminder
        self.mayRest = mayRest
        self.fullScreenApp = fullScreenApp
        self.holders = holders
        super.init()
        reminder.onClick = { [weak self] in self?.open() }
        // Nobody would hear of an agent that shows nothing while it waits for us.
        reminder.onRefusal = { [weak self] in
            if self?.mayRest() == false { queue.handBack { _ in true } }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(look), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(didGoToApp), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(giveKeyboardBack), name: NSApplication.didBecomeActiveNotification, object: nil
        )
        track {
            (queue.isHeldBack ? queue.items.map(Reminder.Waiting.init) : []) + (queue.isQuiet ? notices.items(besides: queue.items).map(Reminder.Waiting.init) : [])
        } apply: { reminder.show($0) }
        track { queue.current != nil || !notices.items.isEmpty } apply: { [weak self] in self?.keepLooking($0) }
    }

    /// To be called right after a request has come, before the panel hears of it.
    @objc func look() {
        if queue.current != nil || !notices.items.isEmpty { decide() }
    }

    /// - Returns: whether nothing may come on screen by itself now.
    @discardableResult
    func decide() -> Bool {
        // Who keeps the display awake matters only behind an app in full screen.
        let app = isSwitchedOn ? nil : NSScreen.forPanel?.uuid.flatMap(fullScreenApp)
        let isQuiet = Quiet.reason(isSwitchedOn: isSwitchedOn, fullScreenApp: app, holders: app == nil ? [] : holders()) != nil
        // One that has been opened since stays.
        if isQuiet, !queue.isQuiet { notices.putAwayAll() }
        queue.isQuiet = isQuiet
        return isQuiet
    }

    @objc private func didGoToApp(_ notification: Notification) {
        look()
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard let app, app != .current else { return }
        // Only now, and not for a request that comes while you are there: the agent may be in another tab or window.
        queue.handBack { AgentApp.running($0.origin)?.processIdentifier == app.processIdentifier }
        appInFront = app
        notices.appCameToFront()
        queue.putAway { [notices] in notices.isInApp($0) }
        hasTakenKeyboard = false
    }

    /// Shows what is held back, after a click on a notification or on the app itself.
    func open() {
        queue.open()
        notices.open()
        hasTakenKeyboard = true
        giveKeyboardBack()
    }

    /// macOS brings the app you have clicked to the front, before or after it tells of the click. The panel needs no
    /// keyboard, and what you type next is not meant for it.
    @objc private func giveKeyboardBack() {
        guard hasTakenKeyboard, NSApp.isActive else { return }
        hasTakenKeyboard = false
        guard let appInFront else { return }
        NSApp.yieldActivation(to: appInFront)
        appInFront.activate(from: .current)
    }

    private func keepLooking(_ isWaiting: Bool) {
        looking?.cancel()
        guard isWaiting else { return }
        // Nothing tells when a film starts, is paused or goes on.
        looking = Task {
            while true {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                look()
            }
        }
    }
}

/// What the screen is used for. Only reads.
private enum ScreenUse {
    /// The current space of each display. Private, so it may be missing: then no app is ever in full screen.
    private static let copySpaces: (() -> [[String: Any]])? = {
        let handle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let connection = dlsym(handle, "CGSMainConnectionID"), let copy = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        let mainConnection = unsafeBitCast(connection, to: (@convention(c) () -> Int32).self)
        let copySpaces = unsafeBitCast(copy, to: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self)
        return { copySpaces(mainConnection())?.takeRetainedValue() as? [[String: Any]] ?? [] }
    }()

    static func fullScreenApp(on display: String) -> Int32? {
        Quiet.fullScreenApp(in: copySpaces?() ?? [], on: display)
    }

    static var holders: [[Int32]] {
        var assertions: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertions) == kIOReturnSuccess,
              let assertions = assertions?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return Quiet.holders(in: assertions, parent: Origin.parent, path: Origin.program)
    }
}
