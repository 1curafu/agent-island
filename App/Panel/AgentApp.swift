import AppKit
import IslandCore

/// The app the agent runs in: a terminal, an editor or the agent's own.
struct AgentApp {
    let name: String
    let icon: NSImage
    private let url: URL?

    init?(_ origin: Origin) {
        // The closest parent with windows. Inside tmux there is none, but the terminal has left its name.
        let parent = origin.parentPIDs.lazy
            .compactMap { NSRunningApplication(processIdentifier: $0) }
            .first { $0.activationPolicy == .regular }
        let app = parent ?? origin.bundleIdentifier.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        guard let app, let name = app.localizedName, let icon = app.icon else { return nil }
        self.name = name
        self.icon = icon
        url = app.bundleURL
    }

    func bringForward() {
        guard let url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
