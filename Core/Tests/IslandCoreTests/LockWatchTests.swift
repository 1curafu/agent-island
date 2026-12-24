import Foundation
import IslandCore
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LockWatchTests {
    /// What the system says about the screen.
    private final class System { var isAway = false }

    private final class Record {
        var changes: [Bool] = []
        var isPaused: Bool { changes.last ?? false }
    }

    private let system = System()
    private let record = Record()

    private func watch() -> LockWatch {
        LockWatch(
            grace: .milliseconds(100), interval: .milliseconds(20),
            isAway: { [system] in system.isAway }, onChange: { [record] in record.changes.append($0) }
        )
    }

    private func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { await wait(10) }
    }

    @Test func `it starts with what the system says`() {
        system.isAway = true
        _ = watch()
        #expect(record.changes == [true])
    }

    /// Nobody may ever report the end of what had begun before.
    @Test func `away at the start ends when the system says so`() async {
        system.isAway = true
        let watch = watch()
        await wait(150)
        #expect(record.changes == [true])
        system.isAway = false
        await wait { !record.isPaused }
        #expect(!record.isPaused)
        withExtendedLifetime(watch) {}
    }

    @Test func `a lost report of the end does not keep requests away`() async {
        let watch = watch()
        system.isAway = true
        watch.reportedAway()
        await wait(250)
        #expect(record.isPaused)
        system.isAway = false
        await wait { !record.isPaused }
        #expect(!record.isPaused)
        withExtendedLifetime(watch) {}
    }

    /// The panel looks as well, and often. That must not start the time over again each time.
    @Test func `seen away again and again counts once`() async {
        let watch = watch()
        system.isAway = true
        for _ in 0..<20 { watch.sawAway(); await wait(10) }
        #expect(record.changes == [false, true])
        system.isAway = false
        await wait { !record.isPaused }
        #expect(record.changes == [false, true, false])
        watch.sawAway()
        #expect(record.isPaused)
        await wait { !record.isPaused }
    }

    @Test func `a real lock lasts until the system has unlocked`() async {
        let watch = watch()
        watch.reportedAway()
        #expect(record.isPaused)
        system.isAway = true
        await wait(300)
        #expect(record.isPaused)

        // Any program can say so.
        watch.reportedBack()
        await wait(250)
        #expect(record.isPaused)
        system.isAway = false
        await wait { !record.isPaused }
        #expect(!record.isPaused)
    }

    @Test func `a lock that is none is believed for a moment only`() async {
        let watch = watch()
        watch.reportedAway()
        await wait(20)
        #expect(record.isPaused)
        await wait { !record.isPaused }
        #expect(!record.isPaused)
        withExtendedLifetime(watch) {}
    }

    /// The report was right and the system slow. Requests must not stay on a locked screen.
    @Test func `a lock the system confirms late still counts`() async {
        let watch = watch()
        watch.reportedAway()
        await wait { !record.isPaused }
        #expect(!record.isPaused)
        system.isAway = true
        await wait { record.isPaused }
        #expect(record.isPaused)

        system.isAway = false
        watch.reportedBack()
        await wait { !record.isPaused }
        #expect(!record.isPaused)
    }

    @Test func `locking again during the check for the unlock keeps requests away`() async {
        let watch = watch()
        system.isAway = true
        watch.reportedAway()
        watch.reportedBack()
        watch.reportedAway()
        await wait(300)
        #expect(record.isPaused)
    }
}
