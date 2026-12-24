import AppKit
import IslandCore

/// The icon on the right of the menu bar. For now it opens a plain menu.
final class MenuBarItem {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    init(queue: RequestQueue) {
        let menu = NSMenu()
        menu.addItem(status)
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit Agent Island"), action: #selector(NSApplication.terminate), keyEquivalent: "q")
        item.menu = menu
        item.button?.wantsLayer = true
        item.button?.setAccessibilityTitle("Agent Island")

        track { queue.items.count } apply: { [weak self] in self?.show(waiting: $0) }
    }

    private func show(waiting count: Int) {
        let title = count == 0 ? String(localized: "Nothing waiting") : String(localized: "\(count) waiting")
        status.title = title
        item.button?.toolTip = title

        let image = count == 0 ? MenuBarGlyph.idle : MenuBarGlyph.waiting
        guard item.button?.image !== image else { return }
        if item.button?.image != nil {
            let fade = CATransition()
            fade.duration = 0.2
            item.button?.layer?.add(fade, forKey: "state")
        }
        item.button?.image = image
    }
}
