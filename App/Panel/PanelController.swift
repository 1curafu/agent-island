import AppKit
import IslandCore
import Observation
import SwiftUI

/// Everything the panel draws.
@Observable
final class PanelModel {
    struct Item: Identifiable {
        enum Content {
            case request(PermissionRequest)
            /// Only shown: the answer is given in the agent's window.
            case notice(Notice)
        }

        let content: Content
        let app: AgentApp?

        init(_ content: Content) {
            self.content = content
            app = AgentApp(content.origin)
        }

        var id: UUID { content.id }
        var request: PermissionRequest? { if case .request(let request) = content { request } else { nil } }
    }

    /// What you have just answered, and how. Never set for a request that ended in another way.
    struct Outcome {
        let request: UUID
        let isAllowed: Bool
    }

    struct Caller {
        let id: UUID
        let app: AgentApp
    }

    var form = PanelForm.hidden
    var item: Item?
    var outcome: Outcome?
    var gaze = Eyes.Gaze.ahead
    /// Counts up for every blink that asks you to look.
    var calls = 0
    /// The request that is fading out while the panel closes.
    var leaving: UUID?
    /// Others in the queue.
    var othersWaiting = 0
    /// How many wait without the panel being open.
    var behindEyes = 0
    /// The app of the one that waits, or of several the one that calls. Otherwise their number says more.
    var caller: Caller?
    /// What has been picked of the questions in the queue. Stays while a permission request goes first.
    var drafts: [UUID: ChoiceDraft] = [:]
    /// Whether the choices of the question on the panel are in sight.
    var isUnfolded = false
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
    @ObservationIgnored var unfold: (UUID) -> Void = { _ in }
    @ObservationIgnored var pick: (UUID, Int) -> Void = { _, _ in }
    @ObservationIgnored var goOn: (UUID) -> Void = { _ in }
    @ObservationIgnored var goBack: (UUID) -> Void = { _ in }
    @ObservationIgnored var putAway: (UUID) -> Void = { _ in }
    @ObservationIgnored var goThere: (UUID) -> Void = { _ in }

    /// The keys that would do something now. Also while the answer is shown: a second press right after the first must not
    /// reach the app in front.
    var usefulKeys: [Shortcut] {
        guard ![.hidden, .resting].contains(form), let item else { return [] }
        guard let draft = drafts[item.id], isUnfolded else { return [.allow, .deny] + (item.request?.lastingRule != nil ? [.always] : []) }
        return draft.question.options.indices.map { .option($0 + 1) } + (draft.sendsAtOnce ? [] : [.allow]) + [.deny]
    }

    init(geometry: PanelGeometry, holdTime: Duration) {
        self.geometry = geometry
        self.holdTime = holdTime
        animator = PanelAnimator(at: geometry.hidden)
    }
}

extension PanelModel.Item.Content {
    var id: UUID {
        switch self {
        case .request(let request): request.id
        case .notice(let notice): notice.id
        }
    }

    var origin: Origin {
        switch self {
        case .request(let request): request.origin
        case .notice(let notice): notice.origin
        }
    }
}

/// Shows the current request at the top of the screen and takes it away again.
final class PanelController: NSObject {
    private let queue: RequestQueue
    private let notices: Notices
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
    private var staying: Task<Void, Never>?
    /// The eyes look out for a moment, also where they may not stay.
    private var peeking: Task<Void, Never>?
    /// Those you have been told of, by the panel or by the eyes.
    private var told: Set<UUID> = []
    /// The fade that takes the panel away. A new request makes it meaningless.
    private var leaving: UUID?

    init(queue: RequestQueue, notices: Notices, lock: ScreenLock, notchApps: NotchApps) {
        self.queue = queue
        self.notices = notices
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
        model.open = { queue.open(); notices.open() }
        model.unfold = { [weak self] in self?.unfold($0) }
        model.pick = { [weak self] in self?.pick($1, for: $0) }
        model.goOn = { [weak self] in self?.goOn($0) }
        model.goBack = { [weak self] in self?.goBack($0) }
        model.putAway = { [weak self] in self?.putAway($0) }
        model.goThere = { [weak self] in self?.goThere($0) }
        model.confirm = { [weak self] in self?.confirm($0) }
        shadow.level = window.level
        shadow.collectionBehavior = window.collectionBehavior
        model.animator.onFrame = { [shadow] in shadow.follow($0) }
        model.animator.onRest = { [weak self] in self?.leaveIfHidden() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        track {
            Waiting(
                requests: queue.items, request: queue.onScreen, isUnfolded: queue.onScreen.map { queue.isUnfolded($0.id) } ?? false, requestsBehind: queue.behindEyes, isQuiet: queue.isQuiet, isPaused: queue.isPaused,
                notices: notices.items(besides: queue.items), inSight: Set(notices.items.filter(notices.isInSight).map(\.id)), notice: notices.onScreen, behindNotice: notices.behindOnScreen,
                hasDisplay: queue.hasDisplay, notchApps: notchApps.running
            )
        } apply: { [weak self] in self?.update($0) }
        track { queue.armsAt } apply: { [weak self, model] in
            // A notice has a half second of its own.
            if $0 != nil || model.item?.request != nil { self?.arm(at: $0) }
        }
        track { [model] in model.contentHeight } apply: { [weak self] _ in self?.fit() }
        track { [model] in model.usefulKeys } apply: { [weak self] in self?.hotkeys.set($0) }
        track { [model] in model.form } apply: { [weak self] in self?.lookForModifiers(in: $0) }
        // Also while a request is open.
        track { notchApps.running } apply: { [weak self] _ in self?.rise() }
        track { [hotkeys] in hotkeys?.active ?? [] } apply: { [model] in model.keys = $0 }
    }

    /// Everything that decides what the panel shows.
    private struct Waiting {
        let requests: [PermissionRequest], request: PermissionRequest?, isUnfolded: Bool, requestsBehind: [PermissionRequest]
        let isQuiet: Bool, isPaused: Bool
        let notices: [Notice], inSight: Set<UUID>, notice: Notice?, behindNotice: Int
        let hasDisplay: Bool
        let notchApps: Set<String>

        /// A request goes before a notice: its agent may not go on.
        var content: PanelModel.Item.Content? {
            if isPaused || !hasDisplay { nil } else if let request { .request(request) } else { notice.map { .notice($0) } }
        }

        /// How many the eyes stand for while nothing is open.
        /// The newest is the last one.
        var contentsBehind: [PanelModel.Item.Content] { requestsBehind.map { .request($0) } + notices.map { .notice($0) } }

        /// Those worth a call. A question an agent ends with is none while you look at it.
        var calling: Set<UUID> {
            Set(requestsBehind.map(\.id) + notices.filter { !inSight.contains($0.id) || ![.question, .permission].contains($0.kind) }.map(\.id))
        }
    }

    private func update(_ waiting: Waiting) {
        forgetDrafts(except: waiting.requests.map(\.id) + [model.item?.id])
        guard let content = waiting.content else {
            stopStaying()
            // The same notice may be opened again, and then its time starts anew.
            arm(at: nil)
            if waiting.isPaused || !waiting.hasDisplay { return takeAway() }
            let behind = waiting.contentsBehind, news = waiting.calling.subtracting(told)
            model.behindEyes = behind.count
            told = Set(behind.map(\.id))
            if !news.isEmpty, !waiting.isQuiet { peek() }
            let caller = behind.count == 1 ? behind.first : behind.last { news.contains($0.id) }
            // While several wait, the one that has called stays until its moment is over.
            if let caller { name(caller) } else if peeking == nil || !behind.contains(where: { $0.id == model.caller?.id }) { model.caller = nil }
            return close()
        }
        guard !lock.isAway() else { return }
        told.insert(content.id)
        peeking?.cancel()
        peeking = nil
        defer { startLookingTime(of: content) }
        model.othersWaiting = waiting.request == nil ? waiting.behindNotice : waiting.requests.count - 1
        model.leaving = nil
        // Only here: a question that has been answered must not fold while it leaves.
        if model.item?.id != content.id || waiting.isUnfolded { stopStaying() }
        if model.isUnfolded != waiting.isUnfolded { model.isUnfolded = waiting.isUnfolded }
        if model.item?.id != content.id {
            arm(at: nil)
            if case .request(let request) = content, let choice = request.choice, model.drafts[request.id] == nil {
                model.drafts[request.id] = ChoiceDraft(choice)
            }
            model.item = .init(content)
            Self.reducesMotion ? gaze.stop() : gaze.start()
            tap()
            announce(content)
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

    /// That of the question on the panel stays until it has left: its rows and its keys do as well.
    private func forgetDrafts(except ids: [UUID?]) {
        guard model.drafts.keys.contains(where: { !ids.contains($0) }) else { return }
        model.drafts = model.drafts.filter { ids.contains($0.key) }
    }

    private func comeOut() {
        guard !window.isVisible else { return }
        place()
        rise()
        window.addChildWindow(shadow, ordered: .below)
        shadow.alphaValue = Self.reducesMotion ? 0 : 1
        window.orderFrontRegardless()
    }

    /// Nothing opens, but somebody asks: the eyes look out and blink. Beside a notch app they go again after a moment.
    private func peek() {
        peeking?.cancel()
        peeking = Task {
            for pause in [600, 1700, 1700] {
                do { try await Task.sleep(for: .milliseconds(pause)) } catch { return }
                model.calls += 1
            }
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            peeking = nil
            if model.behindEyes > 1 { model.caller = nil }
            if model.form == .resting { leaveStrip() }
        }
    }

    private func name(_ content: PanelModel.Item.Content) {
        guard model.caller?.id != content.id else { return }
        model.caller = AgentApp(content.origin).map { .init(id: content.id, app: $0) }
    }

    /// Only the eyes and who or how many look out beside the camera, until you ask to see what waits.
    private func rest() {
        guard !lock.isAway(), model.form != .resting else { return }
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
        if decision == .allow, model.ticked == id, let item = model.item, item.id == id, let rule = item.request?.lastingRule {
            decision = .allowAlways(rule: rule.index)
        }
        guard queue.answer(id, decision) else { return false }
        didAnswer(id, decision)
        return true
    }

    private func didAnswer(_ id: UUID, _ decision: HookDecision) {
        tap()
        switch decision {
        case .allow, .allowAlways, .answer: react(to: id, isAllowed: true)
        case .deny: react(to: id, isAllowed: false)
        case .deferToAgent: break
        }
    }

    // MARK: Questions

    private func unfold(_ id: UUID) {
        guard model.isArmed, model.item?.id == id else { return }
        tap()
        queue.unfold(id)
    }

    private func pick(_ option: Int, for id: UUID) { change(id) { $0.pick(option) } }
    private func goOn(_ id: UUID) { change(id) { $0.goOn() } }

    private func goBack(_ id: UUID) {
        change(id) {
            $0.goBack()
            return nil
        }
    }

    /// - Parameter step: returns the answer when there is nothing more to pick.
    private func change(_ id: UUID, _ step: (inout ChoiceDraft) -> [[Int]]?) {
        guard model.isArmed, model.item?.id == id, var draft = model.drafts[id] else { return }
        let page = draft.page
        if let answer = step(&draft) {
            _ = self.answer(id, .answer(answer))
        } else {
            model.drafts[id] = draft
            guard draft.page != page, let content = model.item?.content else { return }
            // Other rows are under the pointer now.
            queue.didMove()
            say(Self.spoken(draft))
            startLookingTime(of: content)
        }
    }

    // MARK: Notices

    /// Long enough to read what an agent wants.
    private static let timeToRead = Duration.seconds(10)

    /// Goes by itself after that, unless the pointer rests on it. With VoiceOver on nothing goes away before it has been read.
    private func stay(_ id: UUID) {
        guard staying == nil else { return }
        staying = Task {
            var time = Duration.zero
            while time < Self.timeToRead {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                if !isUnderPointer, !NSWorkspace.shared.isVoiceOverEnabled { time += .milliseconds(250) }
            }
            notices.putAway(id)
            queue.putAway(id)
        }
    }

    private func stopStaying() {
        staying?.cancel()
        staying = nil
    }

    private var isUnderPointer: Bool {
        let size = CGSize(width: model.geometry.width, height: model.contentHeight), anchor = model.geometry.anchor
        return CGRect(x: anchor.x - size.width / 2, y: anchor.y - size.height, width: size.width, height: size.height + 1)
            .contains(NSEvent.mouseLocation)
    }

    private func putAway(_ id: UUID) {
        guard model.isArmed, model.item?.id == id else { return }
        tap()
        if model.item?.request == nil { notices.putAway(id) } else { queue.putAway(id) }
    }

    private func goThere(_ id: UUID) {
        guard model.isArmed, let item = model.item, item.id == id else { return }
        if let request = item.request {
            // It asks there already, and only there it can be allowed.
            guard request.goesOnInWindow, answer(id, .deferToAgent) else { return }
            notices.goTo(request)
        } else {
            tap()
            notices.goTo(id)
        }
        item.app?.bringForward()
    }

    // MARK: Holding and keys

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
        guard model.form == .open, model.isArmed, let item = model.item else { return }
        guard let request = item.request else {
            switch shortcut {
            case .allow: goThere(item.id)
            case .deny: putAway(item.id)
            default: break
            }
            return
        }
        if let draft = model.drafts[request.id] {
            guard model.isUnfolded else {
                if shortcut == .allow { unfold(request.id) } else if shortcut == .deny { putAway(request.id) }
                return
            }
            // One of the request before can still arrive while it is held down.
            if let option = draft.question.options.indices.first(where: { Shortcut.option($0 + 1) == shortcut }) {
                pick(option, for: request.id)
            } else if shortcut == .allow, !draft.sendsAtOnce {
                goOn(request.id)
            } else if shortcut == .deny {
                putAway(request.id)
            }
            return
        }
        switch shortcut {
        // Letting go of ⌃ or ⌥ first is letting go as well.
        case .allow where request.danger != nil: startHold(request.id) { [hotkeys] in hotkeys?.isHeld(.allow) ?? false }
        case .allow where request.goesOnInWindow: goThere(request.id)
        case .allow: _ = answer(request.id, .allow)
        case .deny: _ = answer(request.id, .deny(message: nil))
        case .always where request.lastingRule != nil: model.ticked = model.ticked == request.id ? nil : request.id
        default: break
        }
    }

    private func lookForModifiers(in form: PanelForm) {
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
            leaveStrip()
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
    private func announce(_ content: PanelModel.Item.Content) {
        switch content {
        case .request(let request):
            if let draft = model.drafts[request.id] { say(request.agent.name + ". " + Self.spoken(draft)) } else { announce(request) }
        case .notice(let notice): say([notice.agent.name, notice.headline, notice.note].compactMap { $0 }.joined(separator: ". "))
        }
    }

    private static func spoken(_ draft: ChoiceDraft) -> String {
        draft.question.text + ". " + String(localized: "\(draft.question.options.count) choices")
    }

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
    private func startLookingTime(of content: PanelModel.Item.Content) {
        Task {
            window.contentView?.layoutSubtreeIfNeeded()
            CATransaction.flush()
            switch content {
            case .request(let request):
                queue.didShow(request.id)
                if request.choice != nil, !model.isUnfolded, model.form == .open, model.item?.id == request.id { stay(request.id) }
            case .notice(let notice):
                guard model.form == .open, model.item?.id == notice.id, !model.isArmed, arming == nil else { return }
                arm(at: .now + .milliseconds(500))
                stay(notice.id)
            }
        }
    }

    // MARK: Leaving

    /// Back behind the eyes while somebody waits, otherwise altogether.
    private func leaveStrip() {
        if model.behindEyes > 0, peeking != nil || Self.mode(beside: notchApps).mayRest { rest() } else { hide() }
    }

    /// Shows the answer for a moment, if the request that was open has got one here.
    private func close() {
        // The strip with an answer goes by itself.
        guard model.form != .strip else { return }
        guard model.form == .open, let outcome = model.outcome, outcome.request == model.item?.id else { return leaveStrip() }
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
        stopStaying()
        peeking?.cancel()
        peeking = nil
        gaze.stop()
        forgetAnswer()
        leaving = nil
        model.form = .hidden
        window.orderOut(nil)
        model.isVisible = false
        model.item = nil
        forgetDrafts(except: queue.items.map(\.id))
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
        arming = nil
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
        let size = geometry.windowSize
        let frame = CGRect(x: geometry.anchor.x - size.width / 2, y: geometry.anchor.y - size.height, width: size.width, height: size.height)
        let hasMoved = window.frame.size != frame.size || window.frame.origin != frame.origin
        window.setFrame(frame, display: true)
        shadow.place(under: frame, isAtEdge: geometry.notch != nil)
        model.animator.jump(to: target)
        if hasMoved, model.form == .open, let content = model.item?.content {
            queue.didMove()
            arm(at: nil)
            startLookingTime(of: content)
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
