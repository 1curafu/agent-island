import AppKit

/// Where the eyes look while a request is open: a glance at the command, then at you, then after the pointer.
final class PanelGaze: NSObject {
    /// How far away the pointer is when the eyes are turned as far as they go.
    private static let reach = 70.0
    private static let furthest = CGVector(dx: 3.2, dy: 3.4)

    private let model: PanelModel
    private weak var view: NSView?
    private var glance: Task<Void, Never>?
    private var monitor: Any?
    private var area: NSTrackingArea?

    init(model: PanelModel, view: NSView?) {
        self.model = model
        self.view = view
    }

    /// For every request that comes to the front.
    func start() {
        stop()
        glance = Task {
            do {
                try await Task.sleep(for: .milliseconds(260))
                // A pause that has just ended does not notice that the request is gone.
                try Task.checkCancellation()
                model.gaze = .command
                try await Task.sleep(for: .milliseconds(640))
                try Task.checkCancellation()
            } catch { return }
            model.gaze = .ahead
            followPointer()
        }
    }

    func stop() {
        glance?.cancel()
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        area.map { view?.removeTrackingArea($0) }
        area = nil
        model.gaze = .ahead
    }

    private func followPointer() {
        // The one sees the pointer everywhere but over our own window, the other only there.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            self?.look(at: NSEvent.mouseLocation)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        view?.addTrackingArea(area)
        self.area = area
    }

    @objc(mouseMoved:) private func mouseMoved(_ event: NSEvent) {
        look(at: NSEvent.mouseLocation)
    }

    /// - Parameter point: on the screens, y up.
    func look(at point: CGPoint) {
        let motion = model.animator.motion, anchor = model.geometry.anchor
        let x = point.x - (anchor.x - motion.size.width / 2 + motion.eyes.x + Eyes.width(for: motion.eyes.height) / 2)
        let y = anchor.y - motion.eyes.y - motion.eyes.height / 2 - point.y
        let distance = max(hypot(x, y), 1)
        let turn = min(distance / Self.reach, 1) / distance
        // In steps too small to see, so that a pointer far away does not draw the eyes anew all the time.
        func step(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        let gaze = Eyes.Gaze.toward(CGVector(dx: step(x * turn * Self.furthest.dx), dy: step(y * turn * Self.furthest.dy)))
        if gaze != model.gaze { model.gaze = gaze }
    }
}
