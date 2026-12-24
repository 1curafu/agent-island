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
    private var screenLock: ScreenLock?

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
        screenLock = ScreenLock { queue.isPaused = $0 }
        menuBarItem = MenuBarItem(queue: queue)
        panel = PanelController(queue: queue)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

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
