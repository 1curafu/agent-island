/// What the panel is on a screen, and how it lives with other apps that draw at the notch.
public struct DisplayMode: Sendable, Equatable {
    public enum Shape: Sendable { case notch, pill }

    public let shape: Shape
    /// Whether a strip or a pill may stay when no request is open. Not beside a notch app: the place is its own.
    public let mayRest: Bool
    /// Whether the panel has to be put above what a notch app draws.
    public let mustRise: Bool

    /// Only apps whose bundle id has been read from the app itself.
    public static let notchApps: Set<String> = ["com.henrikruscon.Alcove"]

    /// - Parameter running: bundle ids of running apps
    public static func resolve(hasNotch: Bool, running: Set<String>) -> DisplayMode {
        let isAlone = notchApps.isDisjoint(with: running)
        return DisplayMode(shape: hasNotch ? .notch : .pill, mayRest: isAlone, mustRise: !isAlone)
    }
}
