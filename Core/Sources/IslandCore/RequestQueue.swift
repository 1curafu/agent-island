import Foundation
import Observation

/// Requests waiting for an answer, one on screen at a time.
@MainActor
@Observable
public final class RequestQueue {
    public private(set) var items: [PermissionRequest] = []
    public var current: PermissionRequest? { items.first }

    /// When the current request can be allowed or denied; `nil` until it is on screen. A click meant for
    /// another window must not answer a request that has just slid in under the pointer.
    public private(set) var armsAt: ContinuousClock.Instant? {
        didSet {
            // Whatever began before this request was on screen, or before the screen was locked, counts for nothing.
            hold = nil
            firstPress = nil
        }
    }

    /// How long Allow has to be held for a dangerous request.
    public let holdTime: Duration

    /// The screen is locked, for example: nobody can see what they would be allowing.
    public var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            armsAt = nil
            isDeserted = false
            leaving?.cancel()
            guard isPaused else { return }
            leaving = Task { [weak self, patience] in
                try? await Task.sleep(for: patience)
                guard !Task.isCancelled else { return }
                self?.isDeserted = true
            }
        }
    }

    /// Nobody has been at the screen for a while, but may steer an agent from a phone. One that shows nothing while our hook
    /// waits would seem to hang there, so it asks itself.
    private var isDeserted = false {
        didSet {
            guard isDeserted else { return }
            for request in items where !request.agent.asksMeanwhile { answer(request.id, .deferToAgent) }
        }
    }
    @ObservationIgnored private var leaving: Task<Void, Never>?

    /// Requests wait without coming on screen by themselves. One that is there leaves it.
    public var isQuiet = false {
        didSet {
            guard isQuiet != oldValue else { return }
            // One that has been opened stays when it ends, and somebody may be answering it.
            if isQuiet { armsAt = nil }
            isOpened = false
        }
    }

    /// You have asked to see what waits.
    private var isOpened = false

    public var isHeldBack: Bool { isQuiet && !isOpened }

    /// The one to show.
    public var onScreen: PermissionRequest? { isPaused || isHeldBack ? nil : items.first { !putAway.contains($0.id) } }

    /// Those that wait without being shown.
    public var behindEyes: [PermissionRequest] { isHeldBack ? items : items.filter { putAway.contains($0.id) } }

    /// Those you need not see here, or not now. The agent's own window asks them as well.
    private var putAway: Set<UUID> = []

    /// Questions with their choices in sight. They come without them, because all of it takes much of the screen.
    private var unfolded: Set<UUID> = []

    public func isUnfolded(_ id: UUID) -> Bool { unfolded.contains(id) }

    /// The choices come under the pointer now, so `didShow` has to be called again.
    public func unfold(_ id: UUID) {
        guard onScreen?.id == id, onScreen?.choice != nil else { return }
        change { unfolded.insert(id) }
    }

    /// Asked when a request comes. Where it says no, only the eyes tell of it, if the agent's own window asks as well.
    @ObservationIgnored public var mayOpen: (PermissionRequest) -> Bool = { _ in true }

    /// Whether you look at the very session that asks. An agent that shows nothing while our hook waits then asks there at once.
    @ObservationIgnored public var isInSight: (PermissionRequest) -> Bool = { _ in false }

    /// Without one nobody can answer here, and Codex shows nothing in its terminal while our hook waits. So every request
    /// goes back to its agent at once.
    public var hasDisplay = true {
        didSet { if !hasDisplay { deferAll() } }
    }

    /// Allowed here, and not seen to start or end yet.
    @ObservationIgnored private var allowed: [PermissionRequest] = []
    /// Calls whose request has been found. What else is heard of them concerns no other request.
    @ObservationIgnored private var known: [CallID] = []
    @ObservationIgnored private var replies: [UUID: (HookDecision) -> Void] = [:]
    @ObservationIgnored private var arrivals: [UUID: ContinuousClock.Instant] = [:]
    /// Told of a request whose bridge has waited for as long as it may, while the agent goes on asking in its own window.
    @ObservationIgnored public var onExpiry: (PermissionRequest) -> Void = { _ in }
    /// Since when Allow is held for the current request, and when that was last seen to be so.
    @ObservationIgnored private var hold: (start: ContinuousClock.Instant, seen: ContinuousClock.Instant)?
    /// The press that asked for a second one.
    @ObservationIgnored private var firstPress: ContinuousClock.Instant?
    @ObservationIgnored private let armDelay: Duration
    /// How long the screen may be locked before nobody is expected to come back soon.
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private let now: () -> ContinuousClock.Instant

    public init(
        armDelay: Duration = .milliseconds(500), holdTime: Duration = .milliseconds(900), patience: Duration = .seconds(60),
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.armDelay = armDelay
        self.holdTime = holdTime
        self.patience = patience
        self.now = now
    }

    public func enqueue(_ request: PermissionRequest, reply: @escaping (HookDecision) -> Void) {
        guard hasDisplay, request.agent.asksMeanwhile || !isDeserted && !isInSight(request) else { return reply(.deferToAgent) }
        replies[request.id] = reply
        arrivals[request.id] = now()
        // An agent that may not go on is worse off than one that asks something, also when that is on screen already.
        let place = request.choice == nil ? items.firstIndex { $0.choice != nil } ?? items.endIndex : items.endIndex
        change {
            if request.agent.asksMeanwhile, !mayOpen(request) { putAway.insert(request.id) }
            items.insert(request, at: place)
        }
    }

    /// Another request on screen, or the same one with its choices, has to be looked at first.
    private func change(_ change: () -> Void) {
        let (request, wasUnfolded) = (onScreen?.id, onScreen.map { isUnfolded($0.id) })
        change()
        if onScreen?.id != request || onScreen.map({ isUnfolded($0.id) }) != wasUnfolded { armsAt = nil }
    }

    /// Back behind the eyes, until you ask for it. Only what the agent's own window asks at the same time.
    public func putAway(where isMeant: (PermissionRequest) -> Bool) {
        change {
            let ids = items.filter { $0.agent.asksMeanwhile && isMeant($0) }.map(\.id)
            putAway.formUnion(ids)
            unfolded.subtract(ids)
        }
    }

    public func putAway(_ id: UUID) { putAway { $0.id == id } }

    /// The panel has drawn this request. Only now does the time to look at it start.
    public func didShow(_ id: UUID) {
        guard id == onScreen?.id, armsAt == nil else { return }
        armsAt = now() + armDelay
    }

    /// - Returns: `false` when the answer was not taken: too early, not on screen, already gone, no answer to this request, or
    ///   dangerous and not held for long enough.
    @discardableResult
    public func answer(_ id: UUID, _ decision: HookDecision) -> Bool {
        if decision != .deferToAgent {
            guard takesAnswer(id) else { return false }
        }
        let request = items.first { $0.id == id }
        guard request?.takes(decision) ?? true else { return false }
        if case .answer = decision, !unfolded.contains(id) { return false }
        if decision == .allow, request?.danger != nil {
            guard keepHold(), let hold, hold.seen >= hold.start + holdTime else { return false }
        }
        guard let reply = remove(id) else { return false }
        // Not every agent reports the end of a tool, so the oldest are dropped at some point.
        if decision.allows, let request { allowed = allowed.suffix(19) + [request] }
        reply(decision)
        return true
    }

    private func takesAnswer(_ id: UUID) -> Bool {
        guard id == onScreen?.id, let armsAt else { return false }
        return now() >= armsAt
    }

    /// Allow has been pressed and is being held. After `holdTime` it can be answered, if `keepHold` has been called all along.
    /// - Returns: `false` when this request cannot be answered yet.
    public func startHold(_ id: UUID) -> Bool {
        guard takesAnswer(id) else { return false }
        let start = now()
        hold = (start, start)
        return true
    }

    /// Allow is still held. To be called several times a second: when the app was busy, letting go would only be heard of
    /// after the answer, so a hold with a gap in it is over.
    /// - Returns: `false` when there is no hold anymore.
    @discardableResult
    public func keepHold() -> Bool {
        let time = now()
        guard let seen = hold?.seen, time <= seen + .milliseconds(200) else {
            hold = nil
            return false
        }
        hold?.seen = time
        return true
    }

    public func endHold() { hold = nil }

    /// For VoiceOver and the like, which press but cannot hold: the second press allows, unless it comes so soon that
    /// it could be part of the first, or so late that the first is forgotten.
    /// - Returns: whether the request has been allowed.
    public func confirm(_ id: UUID) -> Bool {
        guard takesAnswer(id) else { return false }
        let press = now()
        guard let first = firstPress, press >= first + holdTime, press <= first + .seconds(10) else {
            firstPress = press
            return false
        }
        hold = (first, press)
        return answer(id, .allow)
    }

    /// Shows what quiet mode holds back, until nothing waits any more, and what has been put away.
    public func open() {
        change {
            if isQuiet, !items.isEmpty { isOpened = true }
            putAway = []
            unfolded = Set(items.filter { $0.choice != nil }.map(\.id))
        }
    }

    /// The panel stands somewhere else now, where a click may have been on its way to another window.
    /// `didShow` has to be called again.
    public func didMove() { armsAt = nil }

    /// You have gone to the agent's own window, so what quiet mode holds back is asked there. Not by those that do so
    /// anyway: their requests leave when they are answered.
    public func handBack(where isInFront: (PermissionRequest) -> Bool) {
        guard isHeldBack else { return }
        for request in items where !request.agent.asksMeanwhile && isInFront(request) { answer(request.id, .deferToAgent) }
    }

    /// The request ended elsewhere; there is nobody left to answer.
    public func withdraw(_ id: UUID) {
        _ = remove(id)
    }

    /// Lets go of requests that were answered in the agent's own window. Claude Code asks there at the
    /// same time and leaves our hook waiting when it is answered; only its later events give it away.
    public func settle(by event: BridgeMessage) {
        if event.isAboutOneTool {
            settleOne(CallID(event)) { $0.isSettled(by: event) }
        } else {
            allowed.removeAll { $0.isSettled(by: event) || $0.isGivenUp(by: event) }
            for request in items.filter({ $0.isSettled(by: event) }) { answer(request.id, .deferToAgent) }
        }
    }

    /// The same, but as soon as the tool starts and not when it has ended.
    public func started(_ call: StartedCall) {
        settleOne(CallID(call)) { $0.isStarted(by: call) }
    }

    /// The same command may be waiting a second time. The one allowed here is the one that runs first.
    private func settleOne(_ call: CallID?, where matches: (PermissionRequest) -> Bool) {
        // The start comes from a file and the end from a hook, in any order.
        if let call, known.contains(call) { return }
        if let own = allowed.firstIndex(where: matches) {
            allowed.remove(at: own)
        } else if let request = items.first(where: matches) {
            answer(request.id, .deferToAgent)
        } else {
            return
        }
        if let call { known = known.suffix(199) + [call] }
    }

    /// Keeps the queue in step with what the bridges send.
    public func handle(_ event: ServerEvent) {
        switch event {
        case .message(let message, let connection):
            guard message.needsReply else { return settle(by: message) }
            guard let request = PermissionRequest(message: message, connectionID: connection.id) else {
                return connection.reply(.deferToAgent)
            }
            enqueue(request) { connection.reply($0) }
            connection.accept()
        case .closed(let id):
            // Esc and the end of the agent close it as well, but hardly ever at this very time.
            let expired = items.first { $0.id == id && $0.agent.asksMeanwhile }.flatMap { request in
                arrivals[id].map { now() >= $0 + BridgeRunner.defaultDeadline - .seconds(10) } == true ? request : nil
            }
            withdraw(id)
            if let expired { onExpiry(expired) }
        }
    }

    public func deferAll() {
        for request in items { answer(request.id, .deferToAgent) }
    }

    private func remove(_ id: UUID) -> ((HookDecision) -> Void)? {
        change {
            items.removeAll { $0.id == id }
            putAway.remove(id)
            unfolded.remove(id)
        }
        if items.isEmpty { isOpened = false }
        arrivals[id] = nil
        return replies.removeValue(forKey: id)
    }
}
