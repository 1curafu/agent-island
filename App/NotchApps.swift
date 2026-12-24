import AppKit
import IslandCore
import Observation

/// Which apps that draw at the notch are running at the moment.
@Observable
final class NotchApps {
    var running: Set<String> = []
    @ObservationIgnored private var list: NSKeyValueObservation?

    init() {
        read()
        // The notifications about apps starting and ending leave out those without a Dock icon, like Alcove.
        list = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in self?.read() }
        }
    }

    private func read() {
        let now = DisplayMode.notchApps.intersection(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if now != running { running = now }
    }
}
