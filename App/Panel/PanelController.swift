import AppKit
import IslandCore
import Observation
import SwiftUI

/// Everything the panel draws.
@Observable
final class PanelModel {
    struct Item: Identifiable {
        let request: PermissionRequest
        let app: AgentApp?
        var id: UUID { request.id }
    }

    var item: Item?
    /// Others in the queue.
    var othersWaiting = 0
    var isOpen = false
    /// Whether Allow and Deny react yet.
    var isArmed = false
    var geometry: PanelGeometry
    @ObservationIgnored let answer: (UUID, HookDecision) -> Bool

    init(geometry: PanelGeometry, answer: @escaping (UUID, HookDecision) -> Bool) {
        self.geometry = geometry
        self.answer = answer
    }
}

/// Shows the current request at the top of the screen and takes it away again.
final class PanelController: NSObject {
    private let queue: RequestQueue
    private let model: PanelModel
    private let window: NotchPanel
    private var topSpace: TopSpace?
    private var arming: Task<Void, Never>?
    private var isShown = false

    init(queue: RequestQueue) {
        self.queue = queue
        model = PanelModel(geometry: PanelGeometry(screen: Self.screen)) { id, decision in
            // The notification about the lock may still be on its way.
            guard decision == .deferToAgent || !ScreenLock.isLocked else { return false }
            return queue.answer(id, decision)
        }
        window = NotchPanel(content: PanelView(model: model))
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        track { (queue.isPaused ? nil : queue.current, queue.items.count, queue.isPaused) } apply: { [weak self] request, count, isPaused in
            self?.update(request, count: count, isPaused: isPaused)
        }
        track { queue.armsAt } apply: { [weak self] in self?.arm(at: $0) }
    }

    private func update(_ request: PermissionRequest?, count: Int, isPaused: Bool) {
        guard let request else { return isPaused ? takeAway() : close() }
        guard !ScreenLock.isLocked else { return queue.isPaused = true }
        defer { startLookingTime(of: request.id) }
        let item = model.item?.id == request.id ? model.item : .init(request: request, app: AgentApp(request.origin))
        guard !isShown else {
            return withAnimation(.panelOpens) {
                model.item = item
                model.othersWaiting = count - 1
            }
        }

        isShown = true
        model.item = item
        model.othersWaiting = count - 1
        if !window.isVisible {
            place()
            riseAboveAlcove()
            window.orderFrontRegardless()
        }
        // One turn later, so that the panel grows from the notch and not from nothing.
        Task {
            guard isShown else { return }
            withAnimation(.panelOpens) { model.isOpen = true }
        }
    }

    /// Laying out a long text can take a while. The half second in which the buttons ignore clicks starts
    /// only when the request has been handed to the screen.
    private func startLookingTime(of id: UUID) {
        Task {
            window.contentView?.layoutSubtreeIfNeeded()
            CATransaction.flush()
            queue.didShow(id)
        }
    }

    private func close() {
        guard isShown else { return }
        isShown = false
        withAnimation(.panelCloses) {
            model.isOpen = false
        } completion: { [self] in
            guard !isShown else { return }
            window.orderOut(nil)
            model.item = nil
        }
    }

    /// At once: a locked screen must not show what an agent wants to do.
    private func takeAway() {
        isShown = false
        window.orderOut(nil)
        model.isOpen = false
        model.item = nil
    }

    private func arm(at instant: ContinuousClock.Instant?) {
        arming?.cancel()
        model.isArmed = false
        guard let instant else { return }
        arming = Task {
            try? await Task.sleep(until: instant, clock: .continuous)
            guard !Task.isCancelled else { return }
            window.ignoresPressesBefore = ProcessInfo.processInfo.systemUptime
            model.isArmed = true
        }
    }

    // MARK: Place

    /// The screen with a notch, otherwise the one you are working on.
    private static var screen: NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    @objc private func place() {
        guard !NSScreen.screens.isEmpty else { return }
        let geometry = PanelGeometry(screen: Self.screen)
        model.geometry = geometry
        // Room for the spring to overshoot.
        let size = CGSize(width: geometry.width + 48, height: min(geometry.maxHeight, 640))
        window.setFrame(
            CGRect(x: geometry.anchor.x - size.width / 2, y: geometry.anchor.y - size.height, width: size.width, height: size.height),
            display: true
        )
    }

    private func riseAboveAlcove() {
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.henrikruscon.Alcove").isEmpty {
            topSpace?.remove(windowNumber: window.windowNumber)
            topSpace = nil
        } else {
            topSpace = topSpace ?? TopSpace()
            topSpace?.add(windowNumber: window.windowNumber)
        }
    }
}

extension Animation {
    static let panelOpens = spring(duration: 0.4, bounce: 0.16)
    static let panelCloses = spring(duration: 0.32, bounce: 0)
}
