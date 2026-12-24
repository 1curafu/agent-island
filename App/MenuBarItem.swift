import AppKit
import IslandCore

/// The icon on the right of the menu bar. For now it opens a plain menu.
final class MenuBarItem {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var filled: CGFloat = 0
    private var filling: Task<Void, Never>?

    init(queue: RequestQueue) {
        let menu = NSMenu()
        menu.addItem(status)
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit Agent Island"), action: #selector(NSApplication.terminate), keyEquivalent: "q")
        item.menu = menu
        item.button?.wantsLayer = true
        item.button?.image = MenuBarGlyph.image(filled: 0)
        item.button?.setAccessibilityTitle("Agent Island")

        track { queue.items.count } apply: { [weak self] in self?.show(waiting: $0) }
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
