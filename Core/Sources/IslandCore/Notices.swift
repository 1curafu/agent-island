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
    /// How many come after it.
    public var behindOnScreen: Int { max(unopened.count - 1, 0) }

    /// Without those about something a request asks for as well.
    public func items(besides requests: [PermissionRequest]) -> [Notice] {
        items.filter { notice in !requests.contains(where: notice.isAbout) }
    }

    /// Then nothing opens by itself.
    @ObservationIgnored public var isQuiet: () -> Bool = { false }
    /// The app something came from, and the one you are in, both by process.
    @ObservationIgnored public var appOf: (Origin) -> Int32? = { _ in nil }
    @ObservationIgnored public var appInFront: () -> Int32? = { nil }

    /// Not there yet: many end in the moment in which they begin.
    @ObservationIgnored private var coming: [(notice: Notice, task: Task<Void, Never>)] = []
    @ObservationIgnored private var seen: [UUID: Duration] = [:]
    /// The session you were in last, for each app. One app can have many, in tabs and windows nobody tells us about.
    @ObservationIgnored private var sessions: [Int32: String] = [:]
    @ObservationIgnored private let delay: (Notice.Kind) -> Duration
    /// With the agent for this long you have seen that it waits, and in another session of its app it takes longer.
    private static let timeToSee = Duration.seconds(20), slower = 15

    public init(delay: @escaping (Notice.Kind) -> Duration = { $0 == .access ? .milliseconds(1500) : .milliseconds(700) }) {
        self.delay = delay
    }

    /// Keeps the notices in step with what the bridges send.
    public func handle(_ message: BridgeMessage) {
        if message.event == "UserPromptSubmit", let session = Turn(message).mainSession, let app = appOf(message.origin) {
            sessions[app] = session
        }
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

    /// Our hook could not wait any longer, but the agent's own window still does.
    public func wentOn(_ request: PermissionRequest) {
        guard let notice = Notice(after: request) else { return }
        removeAll { $0.isReplaced(by: notice) }
        add(notice)
    }

    private func add(_ notice: Notice) {
        items.append(notice)
        if !isQuiet(), !isInFront(notice) { unopened.append(notice.id) }
    }

    /// Whether you are with this agent already, as far as anybody can tell.
    private func isInFront(_ notice: Notice) -> Bool { isWith(notice.origin, notice.session) }

    /// The same for a request.
    public func isWith(_ request: PermissionRequest) -> Bool { isWith(request.origin, request.turn.session) }

    private func isWith(_ origin: Origin, _ session: String?) -> Bool {
        guard let app = appOf(origin), app == appInFront() else { return false }
        return sessions[app].map { $0 == session } ?? true
    }

    /// Shows all of them once more, one after the other.
    public func open() { unopened = items.map(\.id) }

    /// Back behind the eyes.
    public func putAway(_ id: UUID) { unopened.removeAll { $0 == id } }

    public func putAwayAll() { unopened = [] }

    /// You have gone to another app, and need not be told of what is in front of you there.
    public func appCameToFront() {
        for notice in items where unopened.contains(notice.id) && isInFront(notice) { putAway(notice.id) }
    }

    /// You go to answer it.
    public func goTo(_ id: UUID) {
        if let notice = items.first(where: { $0.id == id }), let app = appOf(notice.origin) { sessions[app] = notice.session }
        removeAll { $0.id == id }
    }

    /// You go to its window, where the same thing is asked. That need not be told once more.
    public func goTo(_ request: PermissionRequest) {
        if let session = request.turn.session, let app = appOf(request.origin) { sessions[app] = session }
        for notice in items where notice.isAbout(request) { putAway(notice.id) }
    }

    public func removeAll(where isOver: (Notice) -> Bool) {
        for (notice, task) in coming where isOver(notice) { task.cancel() }
        coming.removeAll { isOver($0.notice) }
        let ended = Set(items.filter(isOver).map(\.id))
        guard !ended.isEmpty else { return }
        items.removeAll { ended.contains($0.id) }
        unopened.removeAll(where: ended.contains)
        for id in ended { seen[id] = nil }
    }

    /// Somebody has been at the Mac for this long, in the app that is in front.
    public func wasSeen(for time: Duration) {
        let front = appInFront()
        for notice in items where front != nil && appOf(notice.origin) == front {
            seen[notice.id, default: .zero] += isInFront(notice) ? time : time / Self.slower
        }
        removeAll { seen[$0.id, default: .zero] >= Self.timeToSee }
    }
}
