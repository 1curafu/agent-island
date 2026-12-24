import AppKit
import IOKit.pwr_mgt
import IslandCore
import Observation

/// Decides whether requests may come on screen by themselves, and gives back those whose agent you have gone to.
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
    @ObservationIgnored let reminder: Reminder
    @ObservationIgnored private let holders: () -> [[Int32]]
    @ObservationIgnored private let fullScreenApp: (String) -> Int32?
    @ObservationIgnored private var looking: Task<Void, Never>?

    init(
        queue: RequestQueue, reminder: Reminder = Reminder(),
        fullScreenApp: @escaping (String) -> Int32? = { ScreenUse.fullScreenApp(on: $0) },
        holders: @escaping () -> [[Int32]] = { ScreenUse.holders }
    ) {
        self.queue = queue
        self.reminder = reminder
        self.fullScreenApp = fullScreenApp
        self.holders = holders
        super.init()
        reminder.onClick = { [queue] in queue.open() }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(self, selector: #selector(look), name: name, object: nil)
        }
        track { queue.isHeldBack ? queue.items : [] } apply: { [weak self] in self?.remind(of: $0) }
    }

    /// To be called right after a request has come, before the panel hears of it.
    @objc func look() {
        guard queue.current != nil else { return }
        // Who keeps the display awake matters only behind an app in full screen.
        let app = isSwitchedOn ? nil : NSScreen.forPanel?.uuid.flatMap(fullScreenApp)
        queue.isQuiet = Quiet.reason(isSwitchedOn: isSwitchedOn, fullScreenApp: app, holders: app == nil ? [] : holders()) != nil
        guard queue.isHeldBack, let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        queue.handBack { AgentApp.running($0.origin)?.processIdentifier == front }
    }

    private func remind(of requests: [PermissionRequest]) {
        reminder.show(requests)
        looking?.cancel()
        guard !requests.isEmpty else { return }
        // Nothing tells when a film is over or paused.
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
        return Quiet.holders(in: assertions, parent: Origin.parent)
    }
}
