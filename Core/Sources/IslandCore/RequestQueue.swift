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
    public private(set) var armsAt: ContinuousClock.Instant?

    /// The screen is locked: nobody can see what they would be allowing.
    public var isPaused = false {
        didSet { if isPaused != oldValue { armsAt = nil } }
    }

    /// Allowed here, and not seen to start or end yet.
    @ObservationIgnored private var allowed: [PermissionRequest] = []
    /// Calls whose request has been found. What else is heard of them concerns no other request.
    @ObservationIgnored private var known: [CallID] = []
    @ObservationIgnored private var replies: [UUID: (HookDecision) -> Void] = [:]
    @ObservationIgnored private let armDelay: Duration
    @ObservationIgnored private let now: () -> ContinuousClock.Instant

    public init(armDelay: Duration = .milliseconds(500), now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.armDelay = armDelay
        self.now = now
    }

    public func enqueue(_ request: PermissionRequest, reply: @escaping (HookDecision) -> Void) {
        replies[request.id] = reply
        items.append(request)
    }

    /// The panel has drawn this request. Only now does the time to look at it start.
    public func didShow(_ id: UUID) {
        guard id == current?.id, !isPaused, armsAt == nil else { return }
        armsAt = now() + armDelay
    }

    /// - Returns: `false` when the answer was not taken: too early, not on screen or already gone.
    @discardableResult
    public func answer(_ id: UUID, _ decision: HookDecision) -> Bool {
        if decision != .deferToAgent {
            guard id == current?.id, let armsAt, now() >= armsAt else { return false }
        }
        let request = items.first { $0.id == id }
        guard let reply = remove(id) else { return false }
        // Not every agent reports the end of a tool, so the oldest are dropped at some point.
        if decision == .allow, let request { allowed = allowed.suffix(19) + [request] }
        reply(decision)
        return true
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
        if let call {
            // The start comes from a file and the end from a hook, in any order.
            guard !known.contains(call) else { return }
            known = known.suffix(199) + [call]
        }
        if let own = allowed.firstIndex(where: matches) {
            allowed.remove(at: own)
        } else if let request = items.first(where: matches) {
            answer(request.id, .deferToAgent)
        }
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
            withdraw(id)
        }
    }

    public func deferAll() {
        for request in items { answer(request.id, .deferToAgent) }
    }

    private func remove(_ id: UUID) -> ((HookDecision) -> Void)? {
        let wasCurrent = id == current?.id
        items.removeAll { $0.id == id }
        if wasCurrent { armsAt = nil }
        return replies.removeValue(forKey: id)
    }
}
