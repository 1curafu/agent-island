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
    /// The request that is fading out while the panel closes.
    var leaving: UUID?
    /// Others in the queue.
    var othersWaiting = 0
    /// How high the current request is, once it has been laid out.
    var contentHeight: CGFloat = 0
    /// Only for the pill, and for people who want less motion. The notch is as black as the panel.
    var isVisible = false
    /// Whether Allow and Deny react yet.
    var isArmed = false
    var geometry: PanelGeometry
    @ObservationIgnored let animator: PanelAnimator
    @ObservationIgnored let answer: (UUID, HookDecision) -> Bool

    init(geometry: PanelGeometry, answer: @escaping (UUID, HookDecision) -> Bool) {
        self.geometry = geometry
        self.answer = answer
        animator = PanelAnimator(at: geometry.hidden)
    }
}

/// Shows the current request at the top of the screen and takes it away again.
final class PanelController: NSObject {
    private let queue: RequestQueue
    private let model: PanelModel
    private let window: NotchPanel
    private let shadow = PanelShadow()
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
        shadow.level = window.level
        shadow.collectionBehavior = window.collectionBehavior
        model.animator.onFrame = { [shadow] in shadow.follow($0) }
        model.animator.onRest = { [weak self] in self?.leaveIfClosed() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        track { (queue.isPaused ? nil : queue.current, queue.items.count, queue.isPaused) } apply: { [weak self] request, count, isPaused in
            self?.update(request, count: count, isPaused: isPaused)
        }
        track { queue.armsAt } apply: { [weak self] in self?.arm(at: $0) }
        track { [model] in model.contentHeight } apply: { [weak self] _ in self?.fit() }
    }

    private func update(_ request: PermissionRequest?, count: Int, isPaused: Bool) {
        guard let request else { return isPaused ? takeAway() : close() }
        guard !ScreenLock.isLocked else { return queue.isPaused = true }
        defer { startLookingTime(of: request.id) }
        model.othersWaiting = count - 1
        model.leaving = nil
        if model.item?.id != request.id { model.item = .init(request: request, app: AgentApp(request.origin)) }
        guard !isShown else { return }

        // Before it counts as shown: placing the window lays out the request, and an open panel would not grow.
        if !window.isVisible {
            place()
            riseAboveAlcove()
            window.addChildWindow(shadow, ordered: .below)
            shadow.alphaValue = Self.reducesMotion ? 0 : 1
            window.orderFrontRegardless()
        }
        isShown = true
        withAnimation(fade(in: true)) { model.isVisible = true }
        shadow.fade(to: 1, over: Self.crossFade)
        fit()
    }

    /// Opens around the request, or follows it to another height.
    private func fit() {
        // Right after a request has come, it has not been laid out yet.
        guard isShown, model.contentHeight > 0 else { return }
        let target = model.geometry.open(height: model.contentHeight)
        if Self.reducesMotion { model.animator.jump(to: target) } else { model.animator.move(to: target, on: Self.screen) }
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
        model.leaving = model.item?.id
        withAnimation(fade(in: false)) {
            model.isVisible = model.geometry.notch != nil && !Self.reducesMotion
        } completion: { [self] in
            if Self.reducesMotion { leaveIfClosed() }
        }
        if Self.reducesMotion {
            shadow.fade(to: 0, over: Self.crossFade)
        } else {
            model.animator.move(to: model.geometry.hidden, on: Self.screen)
            // It had not begun to open, so there is no movement to wait for.
            if model.animator.motion.isSettled { takeAway() }
        }
    }

    private func leaveIfClosed() {
        if !isShown { takeAway() }
    }

    /// At once: a locked screen must not show what an agent wants to do.
    private func takeAway() {
        isShown = false
        window.orderOut(nil)
        model.isVisible = false
        model.item = nil
        model.leaving = nil
        model.contentHeight = 0
        model.animator.jump(to: model.geometry.hidden)
    }

    /// Instead of any movement, for people who want less of it.
    private static let crossFade = 0.16
    private static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func fade(in isComing: Bool) -> Animation? {
        if Self.reducesMotion { return .easeOut(duration: Self.crossFade) }
        guard model.geometry.notch == nil else { return nil }
        return isComing ? .easeOut(duration: 0.12) : .easeOut(duration: 0.18).delay(0.14)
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
        let frame = CGRect(x: geometry.anchor.x - size.width / 2, y: geometry.anchor.y - size.height, width: size.width, height: size.height)
        window.setFrame(frame, display: true)
        shadow.place(under: frame, isAtEdge: geometry.notch != nil)
        model.animator.jump(to: isShown && model.contentHeight > 0 ? geometry.open(height: model.contentHeight) : geometry.hidden)
        // The displays have changed while it was closing.
        if !isShown, window.isVisible { takeAway() }
    }

    private func riseAboveAlcove() {
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.henrikruscon.Alcove").isEmpty {
            for window in [window, shadow] { topSpace?.remove(windowNumber: window.windowNumber) }
            topSpace = nil
        } else {
            topSpace = topSpace ?? TopSpace()
            for window in [window, shadow] { topSpace?.add(windowNumber: window.windowNumber) }
        }
    }
}
