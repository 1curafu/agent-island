import Foundation

/// Why the panel does not slide out by itself.
public enum Quiet: Sendable, Equatable {
    /// Switched on in the menu.
    case manual
    /// A film, a presentation or a call. Many people work in full screen, so that alone is not enough: the app has to
    /// keep the display awake as well.
    case fullScreen

    /// - Parameter holders: processes that keep the display awake, each followed by its parents
    public static func reason(isSwitchedOn: Bool, fullScreenApp: Int32?, holders: [[Int32]]) -> Quiet? {
        if isSwitchedOn { return .manual }
        guard let fullScreenApp, holders.contains(where: { $0.contains(fullScreenApp) }) else { return nil }
        return .fullScreen
    }

    /// - Parameters:
    ///   - spaces: `CGSCopyManagedDisplaySpaces`. Not documented, so everything in it may be missing.
    ///   - display: the UUID of the display
    public static func fullScreenApp(in spaces: [[String: Any]], on display: String) -> Int32? {
        // Displays that share their spaces are one, called "Main".
        let entry = spaces.first { $0["Display Identifier"] as? String == display }
            ?? spaces.first { $0["Display Identifier"] as? String == "Main" }
        // Two apps side by side have a list here.
        guard let space = entry?["Current Space"] as? [String: Any], space["type"] as? Int == 4 else { return nil }
        return (space["pid"] as? NSNumber)?.int32Value
    }

    /// - Parameter assertions: `IOPMCopyAssertionsByProcess`
    public static func holders(in assertions: [NSNumber: [[String: Any]]], parent: (Int32) -> Int32?) -> [[Int32]] {
        assertions.compactMap { pid, list in
            let isAwake = list.contains {
                displayTypes.contains($0["AssertType"] as? String ?? "") && $0["AssertLevel"] as? Int ?? 0 > 0
            }
            guard isAwake else { return nil }
            var chain = [pid.int32Value]
            while chain.count < 20, let next = parent(chain[chain.count - 1]), next > 1 { chain.append(next) }
            return chain
        }
    }

    /// The old name and the new one for the same.
    private static let displayTypes: Set<String> = ["NoDisplaySleepAssertion", "PreventUserIdleDisplaySleep"]
}
