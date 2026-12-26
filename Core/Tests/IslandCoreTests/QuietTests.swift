import Foundation
import IslandCore
import Testing

struct QuietTests {
    private let film: Int32 = 100

    private func reason(_ isSwitchedOn: Bool = false, fullScreenApp: Int32? = nil, holders: [[Int32]] = []) -> Quiet? {
        Quiet.reason(isSwitchedOn: isSwitchedOn, fullScreenApp: fullScreenApp, holders: holders)
    }

    @Test func `switched on it is quiet, whatever is on the screen`() {
        #expect(reason(true) == .manual)
        #expect(reason(true, fullScreenApp: film, holders: [[film]]) == .manual)
    }

    @Test func `a film is an app in full screen that keeps the display awake itself`() {
        #expect(reason(fullScreenApp: film, holders: [[film]]) == .fullScreen)
        #expect(reason(fullScreenApp: film, holders: [[7], [205, 204, film, 1]]) == .fullScreen, "through a helper")
    }

    @Test func `most people work in full screen`() {
        #expect(reason(fullScreenApp: film) == nil)
        #expect(reason(fullScreenApp: film, holders: [[300, 299]]) == nil, "caffeinate, or Alcove")
    }

    @Test func `a film in a window does not cover anything`() {
        #expect(reason(holders: [[film]]) == nil)
        #expect(reason() == nil)
    }

    // MARK: What the system tells

    private func space(_ display: String, type: Int, pid: Any? = nil) -> [String: Any] {
        var current: [String: Any] = ["type": type, "uuid": ""]
        current["pid"] = pid
        return ["Display Identifier": display, "Current Space": current]
    }

    @Test func `the app in full screen on the panel's display`() {
        let spaces = [space("A", type: 4, pid: NSNumber(value: film)), space("B", type: 0)]
        #expect(Quiet.fullScreenApp(in: spaces, on: "A") == film)
        #expect(Quiet.fullScreenApp(in: spaces, on: "B") == nil, "a film on the other display covers nothing here")
        #expect(Quiet.fullScreenApp(in: spaces, on: "C") == nil)
        #expect(Quiet.fullScreenApp(in: [space("A", type: 0, pid: NSNumber(value: film))], on: "A") == nil)
        #expect(Quiet.fullScreenApp(in: [space("Main", type: 4, pid: NSNumber(value: film))], on: "A") == film, "displays share their spaces")
    }

    @Test func `not known, or two apps side by side, is not a film`() {
        #expect(Quiet.fullScreenApp(in: [], on: "A") == nil)
        #expect(Quiet.fullScreenApp(in: [["Display Identifier": "A"]], on: "A") == nil)
        #expect(Quiet.fullScreenApp(in: [space("A", type: 4)], on: "A") == nil)
        #expect(Quiet.fullScreenApp(in: [space("A", type: 4, pid: [NSNumber(value: film), NSNumber(value: 7)])], on: "A") == nil)
    }

    @Test func `who keeps the display awake, and who has started them`() {
        func assertion(_ type: String, level: Int = 255) -> [String: Any] { ["AssertType": type, "AssertLevel": level] }
        let parents: [Int32: Int32] = [204: film, film: 1, 300: 299, 299: 298]
        // A player with its helper, and "caffeinate" in a terminal that may be the app in full screen.
        let paths: [Int32: String] = [
            film: "/Applications/Player.app/Contents/MacOS/Player", 300: "/usr/bin/caffeinate", 299: "/bin/zsh",
            204: "/Applications/Player.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper",
            298: "/Applications/Terminal.app/Contents/MacOS/Terminal", 600: "/Applications/Other.app/Contents/MacOS/Other",
        ]
        let holders = Quiet.holders(in: [
            204: [assertion("PreventUserIdleSystemSleep"), assertion("NoDisplaySleepAssertion")],
            300: [assertion("PreventUserIdleDisplaySleep")],
            400: [assertion("PreventUserIdleDisplaySleep", level: 0)],
            500: [assertion("PreventUserIdleSystemSleep")],
        ], parent: { parents[$0] }, path: { paths[$0] })
        #expect(Set(holders) == [[204, film], [300]])
    }

    @Test func `parents that lead in a circle end somewhere`() {
        let holders = Quiet.holders(
            in: [5: [["AssertType": "NoDisplaySleepAssertion", "AssertLevel": 255]]], parent: { $0 == 5 ? 6 : 5 }, path: { _ in "/a.app/a" }
        )
        #expect(holders.count == 1 && holders[0].count < 100)
    }
}
