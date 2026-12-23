import Foundation
import Observation

/// Requests waiting for an answer, one on screen at a time.
@MainActor
@Observable
public final class RequestQueue {
    public private(set) var items: [PermissionRequest] = []
    public var current: PermissionRequest? { items.first }

    /// When the current request can be allowed or denied. A click meant for another window must not
    /// answer a request that has just slid in under the pointer.
    public private(set) var armsAt: ContinuousClock.Instant?

    /// The screen is locked: nobody can see what they would be allowing.
    public var isPaused = false {
        didSet { if isPaused != oldValue { arm() } }
    }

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
        if items.count == 1 { arm() }
    }

    /// - Returns: `false` when the answer was not taken: too early, not on screen or already gone.
    @discardableResult
    public func answer(_ id: UUID, _ decision: HookDecision) -> Bool {
        if decision != .deferToAgent {
            guard id == current?.id, let armsAt, now() >= armsAt else { return false }
        }
        guard let reply = remove(id) else { return false }
        reply(decision)
        return true
    }

    /// The request ended elsewhere; there is nobody left to answer.
    public func withdraw(_ id: UUID) {
        _ = remove(id)
    }

    public func deferAll() {
        for request in items { answer(request.id, .deferToAgent) }
    }

    private func remove(_ id: UUID) -> ((HookDecision) -> Void)? {
        let wasCurrent = id == current?.id
        items.removeAll { $0.id == id }
        if wasCurrent { arm() }
        return replies.removeValue(forKey: id)
    }

    private func arm() {
        armsAt = current == nil || isPaused ? nil : now() + armDelay
    }
}
