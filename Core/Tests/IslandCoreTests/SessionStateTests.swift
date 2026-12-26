import Foundation
import IslandCore
import Testing

struct SessionStateTests {
    /// What macOS says while somebody works, without the names.
    private let atWork: [String: Any] = ["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true, "kCGSSessionUserIDKey": 501]

    private func isAway(_ changes: [String: Any] = [:], asleep: Bool = false, saver: Bool = false) -> Bool {
        SessionState.isAway(session: atWork.merging(changes) { $1 }, displayIsAsleep: asleep, saverIsRunning: saver)
    }

    @Test func `somebody is there`() {
        #expect(!isAway())
        #expect(!isAway(["CGSSessionScreenIsLocked": false]))
        // Not known is not away: requests would never be shown.
        #expect(!SessionState.isAway(session: [:], displayIsAsleep: false, saverIsRunning: false))
    }

    @Test func `nobody can see the screen`() {
        #expect(isAway(["CGSSessionScreenIsLocked": true]))
        #expect(isAway(["CGSSessionScreenIsLocked": NSNumber(value: 1)]), "a number, as the system writes it")
        #expect(isAway(["kCGSSessionOnConsoleKey": false]), "another user is in front")
        #expect(isAway(saver: true), "also when it does not lock")
        #expect(isAway(asleep: true), "the click that wakes the display must not allow anything")
        #expect(SessionState.isAway(session: nil, displayIsAsleep: false, saverIsRunning: false), "no session")
    }

    /// macOS writes into its log for every question about the saver, and a screen may be locked all night.
    @Test func `the saver is asked about only when that decides`() {
        var questions = 0
        func saver() -> Bool { questions += 1; return true }
        // Not inside #expect, which would call it by itself.
        let withoutSession = SessionState.isAway(session: nil, displayIsAsleep: false, saverIsRunning: saver())
        let locked = SessionState.isAway(session: atWork.merging(["CGSSessionScreenIsLocked": true]) { $1 }, displayIsAsleep: false, saverIsRunning: saver())
        #expect(withoutSession && locked && questions == 0)
        let atWork = SessionState.isAway(session: atWork, displayIsAsleep: false, saverIsRunning: saver())
        #expect(atWork && questions == 1)
    }
}
