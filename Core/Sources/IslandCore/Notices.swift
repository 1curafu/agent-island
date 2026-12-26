import Foundation
import Observation

/// Agents that wait for you in their own windows. Each is shown once, and stays behind the eyes until it is over.
@MainActor
@Observable
public final class Notices {
    public private(set) var items: [Notice] = []
    /// Those to be shown, in this order.
    private var unopened: [UUID] = []

    /// The one to show, when nothing more important is on the panel.
    public var onScreen: Notice? { unopened.first.flatMap { id in items.first { $0.id == id } } }

    /// Asked when a notice comes. Where it says no, only the eyes tell of it.
    @ObservationIgnored public var mayOpen: (Notice) -> Bool = { _ in true }

    /// Not there yet: many end in the moment in which they begin.
    @ObservationIgnored private var coming: [(notice: Notice, task: Task<Void, Never>)] = []
    @ObservationIgnored private var seen: [UUID: Duration] = [:]
    @ObservationIgnored private let delay: (Notice.Kind) -> Duration
    /// In front of the agent's app for this long you have seen that it waits.
    private static let timeToSee = Duration.seconds(20)

    public init(delay: @escaping (Notice.Kind) -> Duration = { $0 == .access ? .milliseconds(1500) : .milliseconds(700) }) {
        self.delay = delay
    }

    /// Keeps the notices in step with what the bridges send.
    public func handle(_ message: BridgeMessage) {
        removeAll { $0.ends(with: message) }
        guard let notice = Notice(message: message) else { return }
        removeAll { $0.isReplaced(by: notice) }
        let delay = delay(notice.kind)
        guard delay > .zero else { return add(notice) }
        coming.append((notice, Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            coming.removeAll { $0.notice.id == notice.id }
            add(notice)
        }))
    }

    private func add(_ notice: Notice) {
        items.append(notice)
        if mayOpen(notice) { unopened.append(notice.id) }
    }

    /// Shows all of them once more, one after the other.
    public func open() { unopened = items.map(\.id) }

    /// Back behind the eyes.
    public func putAway(_ id: UUID) { unopened.removeAll { $0 == id } }

    public func putAwayAll() { unopened = [] }

    /// You have gone to answer it.
    public func remove(_ id: UUID) { removeAll { $0.id == id } }

    public func removeAll(where isOver: (Notice) -> Bool) {
        for (notice, task) in coming where isOver(notice) { task.cancel() }
        coming.removeAll { isOver($0.notice) }
        let ended = Set(items.filter(isOver).map(\.id))
        guard !ended.isEmpty else { return }
        items.removeAll { ended.contains($0.id) }
        unopened.removeAll(where: ended.contains)
        for id in ended { seen[id] = nil }
    }

    /// Somebody has been at the Mac for this long, with the app of these agents in front.
    public func wasSeen(for time: Duration, where isInFront: (Notice) -> Bool) {
        for notice in items where isInFront(notice) { seen[notice.id, default: .zero] += time }
        removeAll { seen[$0.id, default: .zero] >= Self.timeToSee }
    }
}
