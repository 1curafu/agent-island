import AppKit
import IslandCore

/// The icon on the right of the menu bar. For now it opens a plain menu.
final class MenuBarItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let request = NSMenuItem(title: String(localized: "Show request"), action: #selector(showRequest), keyEquivalent: "")
    private let quietMode = NSMenuItem(title: String(localized: "Quiet mode"), action: #selector(switchQuietMode), keyEquivalent: "")
    private let notifications = NSMenuItem(
        title: String(localized: "Allow notifications…"), action: #selector(openNotificationSettings), keyEquivalent: ""
    )
    private var filled: CGFloat = 0
    private var filling: Task<Void, Never>?
    private let queue: RequestQueue
    private let notices: Notices
    private let quiet: QuietMode

    init(queue: RequestQueue, notices: Notices, quiet: QuietMode) {
        self.queue = queue
        self.notices = notices
        self.quiet = quiet
        super.init()
        let menu = NSMenu()
        menu.addItem(status)
        menu.addItem(request)
        menu.addItem(.separator())
        menu.addItem(quietMode)
        notifications.isHidden = true
        menu.addItem(notifications)
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit Agent Island"), action: #selector(NSApplication.terminate), keyEquivalent: "q")
        for own in [request, quietMode, notifications] { own.target = self }
        menu.delegate = self
        item.menu = menu
        item.button?.wantsLayer = true
        item.button?.image = MenuBarGlyph.image(filled: 0)
        item.button?.setAccessibilityTitle("Agent Island")

        track { queue.items.count + notices.items(besides: queue.items).count } apply: { [weak self] in self?.show(waiting: $0) }
    }

    @objc private func showRequest() {
        queue.open()
        notices.open()
    }

    @objc private func switchQuietMode() { quiet.isSwitchedOn.toggle() }

    @objc private func openNotificationSettings() {
        let page = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + (Bundle.main.bundleIdentifier ?? "")
        if let url = URL(string: page) { NSWorkspace.shared.open(url) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let isHeldBack = queue.current != nil && queue.isHeldBack
        // Behind an open request it comes by itself.
        request.isHidden = queue.onScreen != nil || notices.onScreen != nil || queue.behindEyes.isEmpty && notices.items.isEmpty
        request.title = isHeldBack ? String(localized: "Show request") : String(localized: "Show question")
        quietMode.state = quiet.isSwitchedOn ? .on : .off
        // Once refused, macOS never asks again, and a request held back would be silent without a word. That happens behind a
        // film as well, with quiet mode switched off, but then the menu is no reason to ask.
        Task { [quiet] in
            notifications.isHidden = quiet.isSwitchedOn ? await quiet.reminder.askForPermission() : await !quiet.reminder.isRefused()
        }
    }

    private func show(waiting count: Int) {
        let title = count == 0 ? String(localized: "Nothing waiting") : String(localized: "\(count) waiting")
        status.title = title
        item.button?.toolTip = title
        fill(to: count == 0 ? 0 : 1)
    }

    /// The outline fills up from below, or empties again.
    private func fill(to level: CGFloat) {
        filling?.cancel()
        guard filled != level else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.duration = 0.16
            item.button?.layer?.add(fade, forKey: "state")
            return draw(level)
        }
        let start = ContinuousClock.now, before = filled
        filling = Task {
            while filled != level {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                let progress = min((ContinuousClock.now - start) / .milliseconds(200), 1)
                draw(before + (level - before) * progress)
            }
        }
    }

    private func draw(_ level: CGFloat) {
        filled = level
        item.button?.image = MenuBarGlyph.image(filled: level)
    }
}
