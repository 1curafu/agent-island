import AppKit
import IslandCore
import Observation

/// Runs the panel's movement on the clock of the display it is on. At rest nothing runs.
@Observable
final class PanelAnimator: NSObject {
    private(set) var motion: PanelMotion
    /// Called for every frame that is about to be drawn.
    @ObservationIgnored var onFrame: (PanelMotion) -> Void = { _ in }
    /// Called when a movement has ended, but not after a jump.
    @ObservationIgnored var onRest: () -> Void = {}

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: CFTimeInterval?

    init(at target: PanelMotion.Target) {
        motion = PanelMotion(at: target)
    }

    /// Goes there from wherever the panel is now, at the speed it has now.
    func move(to target: PanelMotion.Target, on screen: NSScreen?) {
        guard target != motion.target else { return }
        guard let screen else {
            jump(to: target)
            return onRest()
        }
        motion.target = target
        guard link == nil else { return }
        // The clock of the screen and not of the view: that one stands still while the system believes that
        // the window cannot be seen.
        let link = screen.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Is there at once.
    func jump(to target: PanelMotion.Target) {
        stop()
        motion = PanelMotion(at: target)
        onFrame(motion)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let time = link.targetTimestamp - (lastFrame ?? link.timestamp)
        lastFrame = link.targetTimestamp
        motion.advance(by: time)
        onFrame(motion)
        guard motion.isSettled else { return }
        stop()
        onRest()
    }

    private func stop() {
        link?.invalidate()
        link = nil
        lastFrame = nil
    }
}
