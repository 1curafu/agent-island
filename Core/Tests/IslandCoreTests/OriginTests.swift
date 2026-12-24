import Foundation
@testable import IslandCore
import Testing

struct OriginTests {
    @Test func `a process knows its parent`() {
        #expect(Origin.parent(of: getpid()) == getppid())
    }

    /// In a terminal window "login" stands between the shell and the app, and it belongs to root.
    @Test func `the way up does not end at a process of root`() {
        #expect(Origin.parent(of: 1) == 0)
    }

    @Test func `there is no parent of nobody`() {
        #expect(Origin.parent(of: 99_999_999) == nil)
    }
}
