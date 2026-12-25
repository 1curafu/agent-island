import AppKit
import IslandCore

/// The shadow under the open panel, in a window of its own. Drawn in the panel's window it would take the
/// clicks meant for what is behind it: the system asks only whether a window has drawn something there.
final class PanelShadow: NSPanel {
    /// How far the shadow reaches beyond the panel.
    private static let margin: CGFloat = 60
    private static let strength: Float = 0.34

    private let shape = CALayer()
    private var marginAbove: CGFloat = 0

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ignoresMouseEvents = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Agent Island"
        // For VoiceOver there is only the panel.
        setAccessibilityElement(false)
        setAccessibilityHidden(true)

        shape.shadowColor = .black
        shape.shadowOpacity = Self.strength
        shape.shadowRadius = 22
        shape.shadowOffset = CGSize(width: 0, height: 10)
        shape.opacity = 0
        let view = FlippedView()
        view.wantsLayer = true
        view.layer?.addSublayer(shape)
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }

    /// - Parameter isAtEdge: whether the panel hangs from the edge of the screen. Nothing must be drawn above that:
    ///   there may be another display.
    func place(under frame: CGRect, isAtEdge: Bool) {
        let margin = Self.margin
        marginAbove = isAtEdge ? 0 : margin
        setFrame(
            CGRect(x: frame.minX - margin, y: frame.minY - margin, width: frame.width + 2 * margin, height: frame.height + margin + marginAbove),
            display: true
        )
    }

    /// A panel that does not grow has to come and go together with its shadow.
    func fade(to alpha: CGFloat, over duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = alpha
        }
    }

    func follow(_ motion: PanelMotion) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.position = CGPoint(x: frame.width / 2, y: marginAbove)
        shape.shadowPath = motion.outline(flared: false)
        // A strip is part of the menu bar and lies on nothing.
        shape.opacity = Float(motion.openness)
        CATransaction.commit()
    }
}

/// Measures from the upper edge, like the panel. A layer of our own would be turned back by the system.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
