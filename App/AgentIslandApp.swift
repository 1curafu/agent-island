import AppKit
import IslandCore

@main
enum AgentIslandApp {
    static func main() {
        let delegate = AppDelegate()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var menuBarItem: MenuBarItem?
    private var panel: PanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try model.start()
        } catch .alreadyRunning {
            // Another copy is already doing the job.
            return NSApp.terminate(nil)
        } catch {
            explain(error)
            return NSApp.terminate(nil)
        }
        let queue = model.queue
        menuBarItem = MenuBarItem(queue: queue, notices: model.notices, quiet: model.quiet)
        panel = PanelController(
            queue: queue, notices: model.notices, lock: ScreenLock { queue.isPaused = $0 }, notchApps: model.notchApps
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opened once more, in Finder or Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        model.quiet.open()
        return false
    }

    /// Whatever is still waiting goes back to the agents' own windows.
    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    private func explain(_ error: ServerError) {
        let reason = switch error {
        case .alreadyRunning: ""
        case .pathTooLong: String(localized: "The path to your home folder is too long.")
        case .system(let code): String(cString: strerror(code))
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Agent Island cannot receive requests")
        alert.informativeText = reason + "\n" + String(localized: "Your agents keep asking in their own windows.")
        NSApp.activate()
        alert.runModal()
    }
}
