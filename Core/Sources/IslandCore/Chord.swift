/// Finds ⌃⌥ and a letter that were pressed together when the letter was a hair faster. The system does not take that for a hot
/// key, and people who press all three at once do it often.
public struct Chord: Sendable {
    /// Everything has to go down within this time, or the letter was meant for the app in front.
    private static let window = Duration.milliseconds(100)

    private var lastUp: ContinuousClock.Instant?
    private var isFound = false
    /// When the system reported a press of a key that has not been seen down yet: the report comes some milliseconds earlier.
    private var reported: ContinuousClock.Instant?

    public init() {}

    /// To be called every 30 ms or so. After a longer pause nothing is found: nobody knows what came first.
    /// - Returns: `true` once for each press.
    public mutating func look(isKeyDown: Bool, areModifiersDown: Bool, at time: ContinuousClock.Instant) -> Bool {
        guard isKeyDown else {
            if let reported, time <= reported + Self.window { return false }
            lastUp = time
            isFound = false
            return false
        }
        reported = nil
        guard areModifiersDown, !isFound, let lastUp, time <= lastUp + Self.window else { return false }
        isFound = true
        return true
    }

    /// The system has reported this press itself.
    /// - Returns: `false` when it had been found before.
    public mutating func press(at time: ContinuousClock.Instant) -> Bool {
        guard !isFound else { return false }
        isFound = true
        reported = time
        return true
    }
}
