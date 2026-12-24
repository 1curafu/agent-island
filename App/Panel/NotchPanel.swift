import AppKit
import SwiftUI

/// The transparent window the panel is drawn in. It never takes the keyboard from the app you are in.
final class NotchPanel: NSPanel {
    /// Presses made earlier (in seconds since the Mac started) but delivered late, because the app was busy.
    var ignoresPressesBefore: TimeInterval = 0

    init(content: some View) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(Int(CGWindowLevelForKey(.maximumWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Agent Island"

        let view = FirstClickView(rootView: AnyView(content))
        // The camera is handled by our own layout, and the window keeps the size it is given.
        view.safeAreaRegions = []
        view.sizingOptions = []
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.timestamp < ignoresPressesBefore { return }
        super.sendEvent(event)
    }

    /// The system would push the window below the menu bar.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// Buttons react to the first click although another app is active.
private final class FirstClickView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
