import IslandCore
import Testing

struct DisplayModeTests {
    private static let alcove = "com.henrikruscon.Alcove"

    @Test(arguments: [true, false])
    func `the screen decides the shape`(hasNotch: Bool) {
        for running in [[], [Self.alcove]] as [Set<String>] {
            #expect(DisplayMode.resolve(hasNotch: hasNotch, running: running).shape == (hasNotch ? .notch : .pill))
        }
    }

    @Test(arguments: [true, false])
    func `beside a notch app nothing stays, and a request goes above it`(hasNotch: Bool) {
        let alone = DisplayMode.resolve(hasNotch: hasNotch, running: ["com.apple.Safari"])
        #expect(alone.mayRest && !alone.mustRise)
        let beside = DisplayMode.resolve(hasNotch: hasNotch, running: ["com.apple.Safari", Self.alcove])
        #expect(!beside.mayRest && beside.mustRise)
    }
}
