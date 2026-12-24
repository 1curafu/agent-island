import Foundation
import IslandCore
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LockWatchTests {
    /// What the system says about the screen.
    private final class System { var isLocked = false }

    private final class Record {
        var changes: [Bool] = []
        var isPaused: Bool { changes.last ?? false }
    }

    private let system = System()
    private let record = Record()

    private func watch() -> LockWatch {
        LockWatch(
            grace: .milliseconds(100), interval: .milliseconds(20),
            isLocked: { [system] in system.isLocked }, onChange: { [record] in record.changes.append($0) }
        )
    }

    private func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { await wait(10) }
    }

    @Test func `it starts with what the system says`() {
        system.isLocked = true
        _ = watch()
        #expect(record.changes == [true])
    }

    @Test func `a real lock lasts until the system has unlocked`() async {
        let watch = watch()
        watch.reportedLocked()
        #expect(record.isPaused)
        system.isLocked = true
        await wait(300)
        #expect(record.isPaused)

        // Any program can say so.
        watch.reportedUnlocked()
        await wait(250)
        #expect(record.isPaused)
        system.isLocked = false
        await wait { !record.isPaused }
        #expect(!record.isPaused)
    }

    @Test func `a lock that is none is believed for a moment only`() async {
        let watch = watch()
        watch.reportedLocked()
        await wait(20)
        #expect(record.isPaused)
        await wait { !record.isPaused }
        #expect(!record.isPaused)
        withExtendedLifetime(watch) {}
    }

    /// The report was right and the system slow. Requests must not stay on a locked screen.
    @Test func `a lock the system confirms late still counts`() async {
        let watch = watch()
        watch.reportedLocked()
        await wait { !record.isPaused }
        #expect(!record.isPaused)
        system.isLocked = true
        await wait { record.isPaused }
        #expect(record.isPaused)

        system.isLocked = false
        watch.reportedUnlocked()
        await wait { !record.isPaused }
        #expect(!record.isPaused)
    }

    @Test func `locking again during the check for the unlock keeps requests away`() async {
        let watch = watch()
        system.isLocked = true
        watch.reportedLocked()
        watch.reportedUnlocked()
        watch.reportedLocked()
        await wait(300)
        #expect(record.isPaused)
    }
}
