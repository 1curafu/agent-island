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

    /// What you have just answered, and how. Never set for a request that ended in another way.
    struct Outcome {
        let request: UUID
        let isAllowed: Bool
    }

    var form = PanelForm.hidden
    var item: Item?
    var outcome: Outcome?
    var gaze = Eyes.Gaze.ahead
    /// The request that is fading out while the panel closes.
    var leaving: UUID?
    /// Others in the queue.
    var othersWaiting = 0
    /// How many requests quiet mode holds back.
    var heldBack = 0
    /// How high the current request is, once it has been laid out.
    var contentHeight: CGFloat = 0
    /// Only for the pill, and for people who want less motion. The notch is as black as the panel.
    var isVisible = false
    /// Whether Allow and Deny react yet.
    var isArmed = false
    /// The dangerous request whose Allow is being held, or has been held to the end.
    var held: UUID?
    /// The request for which "Don't ask again" is ticked. Never beforehand.
    var ticked: UUID?
    /// The keys that work, and whether the buttons show them.
    var keys: Set<Shortcut> = []
    var showsKeys = false
    var geometry: PanelGeometry
    @ObservationIgnored let holdTime: Duration
    @ObservationIgnored let animator: PanelAnimator
    @ObservationIgnored var answer: (UUID, HookDecision) -> Bool = { _, _ in false }
    @ObservationIgnored var hold: (UUID, Bool) -> Void = { _, _ in }
    @ObservationIgnored var confirm: (UUID) -> Void = { _ in }
    @ObservationIgnored var open: () -> Void = {}

    init(geometry: PanelGeometry, holdTime: Duration) {
        self.geometry = geometry
        self.holdTime = holdTime
        animator = PanelAnimator(at: geometry.hidden)
    }
}

/// Shows the current request at the top of the screen and takes it away again.
final class PanelController: NSObject {
    private let queue: RequestQueue
    private let lock: ScreenLock
    private let notchApps: NotchApps
    private let model: PanelModel
    private let window: NotchPanel
    private let shadow = PanelShadow()
    private var topSpace: TopSpace?
    private let gaze: PanelGaze
    private var hotkeys: Hotkeys!
    private var arming: Task<Void, Never>?
    private var holding: Task<Void, Never>?
    private var reaction: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    /// The fade that takes the panel away. A new request makes it meaningless.
    private var leaving: UUID?

    init(queue: RequestQueue, lock: ScreenLock, notchApps: NotchApps) {
        self.queue = queue
        self.lock = lock
        self.notchApps = notchApps
        let mode = Self.mode(beside: notchApps)
        model = PanelModel(geometry: PanelGeometry(screen: NSScreen.forPanel, shape: mode.shape), holdTime: queue.holdTime)
        window = NotchPanel(content: PanelView(model: model))
        gaze = PanelGaze(model: model, view: window.contentView)
        super.init()
        queue.hasDisplay = NSScreen.forPanel != nil
        hotkeys = Hotkeys { [weak self] in self?.press($0) } onRelease: { [weak self] in if $0 == .allow { self?.endHold() } }
        model.answer = { [weak self] in self?.answer($0, $1) ?? false }
        model.hold = { [weak self] in $1 ? self?.startHold($0) : self?.endHold() }
        model.open = { [queue] in queue.open() }
        model.confirm = { [weak self] in self?.confirm($0) }
        shadow.level = window.level
        shadow.collectionBehavior = window.collectionBehavior
        model.animator.onFrame = { [shadow] in shadow.follow($0) }
        model.animator.onRest = { [weak self] in self?.leaveIfHidden() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        track { (queue.onScreen, queue.items.count, queue.isHeldBack, queue.isPaused, notchApps.running) } apply: { [weak self] in
            self?.update($0.0, count: $0.1, isHeldBack: $0.2, isPaused: $0.3)
        }
        track { queue.armsAt } apply: { [weak self] in self?.arm(at: $0) }
        track { [model] in model.contentHeight } apply: { [weak self] _ in self?.fit() }
        track { [model] in (model.form, model.item?.request.lastingRule != nil) } apply: { [weak self] in self?.setKeys(for: $0, hasRule: $1) }
        // Also while a request is open.
        track { notchApps.running } apply: { [weak self] _ in self?.rise() }
        track { [hotkeys] in hotkeys?.active ?? [] } apply: { [model] in model.keys = $0 }
    }

    private func update(_ request: PermissionRequest?, count: Int, isHeldBack: Bool, isPaused: Bool) {
        guard let request else {
            if isPaused { return takeAway() }
            return isHeldBack && count > 0 && Self.mode(beside: notchApps).mayRest ? rest(count) : close()
        }
        guard !lock.isAway() else { return }
        defer { startLookingTime(of: request.id) }
        model.othersWaiting = count - 1
        model.leaving = nil
        if model.item?.id != request.id {
            model.item = .init(request: request, app: AgentApp(request.origin))
            Self.reducesMotion ? gaze.stop() : gaze.start()
            tap()
            announce(request)
        }
        guard model.form != .open else { return }

        // Before it counts as open: placing the window lays out the request, and an open panel would not grow.
        comeOut()
        leaving = nil
        forgetAnswer()
        model.form = .open
        withAnimation(fadeIn) { model.isVisible = true }
        shadow.fade(to: 1, over: Self.crossFade)
        fit()
    }

    private func comeOut() {
        guard !window.isVisible else { return }
        place()
        rise()
        window.addChildWindow(shadow, ordered: .below)
        shadow.alphaValue = Self.reducesMotion ? 0 : 1
        window.orderFrontRegardless()
    }

    /// Only the eyes and a number look out beside the camera, until you ask to see what waits.
    private func rest(_ count: Int) {
        guard !lock.isAway() else { return }
        model.heldBack = count
        guard model.form != .resting else { return }
        comeOut()
        leaving = nil
        gaze.stop()
        forgetAnswer()
        // A request that was open.
        model.leaving = model.item?.id
        model.form = .resting
        withAnimation(fadeIn) { model.isVisible = true }
        if Self.reducesMotion {
            shadow.fade(to: 0, over: Self.crossFade)
            model.animator.jump(to: target)
        } else {
            model.animator.move(to: target, on: NSScreen.forPanel)
        }
    }

    /// Opens around the request, or follows it to another height.
    private func fit() {
        // Right after a request has come, it has not been laid out yet.
        guard model.form == .open, model.contentHeight > 0 else { return }
        if Self.reducesMotion { model.animator.jump(to: target) } else { model.animator.move(to: target, on: NSScreen.forPanel) }
    }

    // MARK: The answer

    private func answer(_ id: UUID, _ decision: HookDecision) -> Bool {
        // The report of a lock may still be on its way.
        guard decision == .deferToAgent || !lock.isAway() else { return false }
        var decision = decision
        if decision == .allow, model.ticked == id, let item = model.item, item.id == id, let rule = item.request.lastingRule {
            decision = .allowAlways(rule: rule.index)
        }
        guard queue.answer(id, decision) else { return false }
        didAnswer(id, decision)
        return true
    }

    private func didAnswer(_ id: UUID, _ decision: HookDecision) {
        tap()
        switch decision {
        case .allow, .allowAlways: react(to: id, isAllowed: true)
        case .deny: react(to: id, isAllowed: false)
        case .deferToAgent: break
        }
    }

    /// Allows as soon as it has been held for long enough, without waiting for the finger to leave.
    private func startHold(_ id: UUID, while isHeld: @escaping () -> Bool = { true }) {
        endHold()
        guard !lock.isAway(), queue.startHold(id) else { return }
        model.held = id
        holding = Task {
            while isHeld(), queue.keepHold() {
                // Refused until the time is over.
                if answer(id, .allow) { return }
                try? await Task.sleep(for: .milliseconds(20), tolerance: .zero)
                guard !Task.isCancelled else { return }
            }
            endHold()
        }
    }

    private func endHold() {
        holding?.cancel()
        queue.endHold()
        // Once allowed, the button stays full while the panel closes.
        if model.outcome?.request != model.held { model.held = nil }
    }

    /// The keys do what the buttons do.
    private func press(_ shortcut: Shortcut) {
        guard model.form == .open, model.isArmed, let request = model.item?.request else { return }
        switch shortcut {
        // Letting go of ⌃ or ⌥ first is letting go as well.
        case .allow where request.danger != nil: startHold(request.id) { [hotkeys] in hotkeys?.isHeld(.allow) ?? false }
        case .allow: _ = answer(request.id, .allow)
        case .deny: _ = answer(request.id, .deny(message: nil))
        case .always where request.lastingRule != nil: model.ticked = model.ticked == request.id ? nil : request.id
        default: break
        }
    }

    private func setKeys(for form: PanelForm, hasRule: Bool) {
        // Also while the answer is shown: a second press right after the first must not reach the app in front.
        hotkeys.set([.hidden, .resting].contains(form) ? [] : [.allow, .deny] + (hasRule ? [.always] : []))
        looking?.cancel()
        guard form == .open else { return }
        looking = Task {
            // The panel would otherwise lie on the lock screen until the lock has been reported.
            while !Task.isCancelled, await !lock.isLocked() {
                let areDown = Hotkeys.areModifiersDown
                if areDown != model.showsKeys { model.showsKeys = areDown }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// A press that cannot be held. The first one only asks for another.
    private func confirm(_ id: UUID) {
        guard !lock.isAway(), model.item?.id == id, model.isArmed else { return }
        if queue.confirm(id) {
            didAnswer(id, .allow)
        } else {
            say(String(localized: "Press again in a second to allow"))
        }
    }

    /// For a moment with the next request, longer when the panel has nothing else to show.
    private func react(to id: UUID, isAllowed: Bool) {
        forgetAnswer()
        model.outcome = .init(request: id, isAllowed: isAllowed)
        reaction = Task {
            do {
                try await Task.sleep(for: .milliseconds(700))
                guard model.form == .strip else { return model.outcome = nil }
                try await Task.sleep(for: .milliseconds(800))
            } catch { return }
            hide()
        }
    }

    private func forgetAnswer() {
        reaction?.cancel()
        model.outcome = nil
    }

    private func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// The panel never takes the keyboard, so VoiceOver would not notice it.
    private func announce(_ request: PermissionRequest) {
        var parts = [request.agent.name, String(request.headline.prefix(300)), request.note]
        // Never sounds like the whole command when it is not.
        let length = request.headline.count
        if length > 300 { parts[1] += "…"; parts.insert(String(localized: "\(length) characters"), at: 2) }
        // Before a command that may be long, and in place of what the agent says.
        if let danger = request.danger { parts = [parts[0], danger.reason.warning, danger.excerpt] + parts[1...].dropLast() }
        say(parts.filter { !$0.isEmpty }.joined(separator: ". "))
    }

    private func say(_ text: String) {
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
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

    // MARK: Leaving

    /// Shows the answer for a moment, if the request that was open has got one here.
    private func close() {
        // Not the strip with an answer, which goes by itself.
        if model.form == .resting { return hide() }
        guard model.form == .open else { return }
        guard let outcome = model.outcome, outcome.request == model.item?.id else { return hide() }
        gaze.stop()
        model.leaving = model.item?.id
        model.form = .strip
        guard Self.reducesMotion else { return model.animator.move(to: target, on: NSScreen.forPanel) }
        shadow.fade(to: 0, over: Self.crossFade)
        withAnimation(fadeIn) { model.isVisible = false } completion: { [self] in
            guard model.form == .strip else { return }
            model.animator.jump(to: target)
            withAnimation(fadeIn) { model.isVisible = true }
        }
    }

    private func hide() {
        guard model.form != .hidden else { return }
        let wasOpen = model.form == .open
        gaze.stop()
        forgetAnswer()
        model.leaving = model.item?.id
        model.form = .hidden

        if Self.reducesMotion {
            shadow.fade(to: 0, over: Self.crossFade)
        } else {
            model.animator.move(to: target, on: NSScreen.forPanel)
        }
        // After the movement has begun: with nothing to fade this is over at once, and the panel would be taken
        // away where it stands.
        let id = UUID()
        leaving = id
        withAnimation(Self.reducesMotion ? fadeIn : .easeOut(duration: 0.18).delay(wasOpen ? 0.14 : 0)) {
            // The notch is as black as the panel.
            model.isVisible = model.geometry.notch != nil && !Self.reducesMotion
        } completion: { [weak self] in
            guard let self, leaving == id else { return }
            leaving = nil
            leaveIfHidden()
        }
    }

    /// Once it has both faded and come to rest.
    private func leaveIfHidden() {
        if model.form == .hidden, leaving == nil, Self.reducesMotion || model.animator.motion.isSettled { takeAway() }
    }

    /// At once: a locked screen must not show what an agent wants to do.
    private func takeAway() {
        gaze.stop()
        forgetAnswer()
        leaving = nil
        model.form = .hidden
        window.orderOut(nil)
        model.isVisible = false
        model.item = nil
        model.leaving = nil
        model.contentHeight = 0
        model.held = nil
        model.ticked = nil
        model.showsKeys = false
        model.animator.jump(to: target)
    }

    /// Instead of any movement, for people who want less of it.
    private static let crossFade = 0.16
    private static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private var fadeIn: Animation? {
        if Self.reducesMotion { return .easeOut(duration: Self.crossFade) }
        return model.geometry.notch == nil ? .easeOut(duration: 0.12) : nil
    }

    private func arm(at instant: ContinuousClock.Instant?) {
        arming?.cancel()
        endHold()
        model.isArmed = false
        guard let instant else { return }
        arming = Task {
            try? await Task.sleep(until: instant, clock: .continuous)
            guard !Task.isCancelled else { return }
            window.ignoresPressesBefore = ProcessInfo.processInfo.systemUptime
            hotkeys.ignoresPressesBefore = window.ignoresPressesBefore
            model.isArmed = true
        }
    }

    // MARK: Place

    static func mode(beside apps: NotchApps) -> DisplayMode {
        .resolve(hasNotch: NSScreen.forPanel?.hasNotch ?? false, running: apps.running)
    }

    private var target: PanelMotion.Target {
        switch model.form {
        case .hidden: model.geometry.hidden
        case .strip, .resting: model.geometry.strip
        // Until the request has been laid out there is nothing to open around.
        case .open: model.contentHeight > 0 ? model.geometry.open(height: model.contentHeight) : model.geometry.hidden
        }
    }

    @objc private func place() {
        let screen = NSScreen.forPanel
        queue.hasDisplay = screen != nil
        guard let screen else { return takeAway() }
        let geometry = PanelGeometry(screen: screen, shape: Self.mode(beside: notchApps).shape)
        model.geometry = geometry
        // Room for the spring to overshoot.
        let size = CGSize(width: geometry.width + 48, height: min(geometry.maxHeight, 640))
        let frame = CGRect(x: geometry.anchor.x - size.width / 2, y: geometry.anchor.y - size.height, width: size.width, height: size.height)
        let hasMoved = window.frame.size != frame.size || window.frame.origin != frame.origin
        window.setFrame(frame, display: true)
        shadow.place(under: frame, isAtEdge: geometry.notch != nil)
        model.animator.jump(to: target)
        if hasMoved, model.form == .open, let id = queue.onScreen?.id {
            queue.didMove()
            startLookingTime(of: id)
        }
        // The displays have changed while it was leaving.
        if model.form == .hidden, window.isVisible { takeAway() }
    }

    /// Above a notch app while one is running, and down again when it has ended.
    private func rise() {
        if Self.mode(beside: notchApps).mustRise {
            topSpace = topSpace ?? TopSpace()
            for window in [window, shadow] { topSpace?.add(windowNumber: window.windowNumber) }
        } else {
            for window in [window, shadow] { topSpace?.remove(windowNumber: window.windowNumber) }
            topSpace = nil
        }
    }
}
