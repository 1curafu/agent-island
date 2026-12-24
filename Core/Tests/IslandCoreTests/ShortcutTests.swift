import Carbon.HIToolbox
import Testing
@testable import IslandCore

@MainActor
struct ShortcutTests {
    private func code(_ shortcut: Shortcut, _ layout: String) -> UInt32? { shortcut.keyCode(layout: "com.apple.keylayout." + layout) }

    @Test func `the key is the one with the letter on it`() {
        #expect(code(.allow, "US") == 16)
        #expect(code(.allow, "German") == 6)
        #expect(code(.deny, "German") == 45)
        #expect(code(.deny, "Dvorak") == 37)
        #expect(code(.always, "US") == 0)
        #expect(code(.always, "French") == 12)
    }

    @Test(arguments: ["Russian", "Ukrainian", "Greek", "Hebrew", "Arabic", "not a layout"])
    func `without Latin letters it is where the last layout with them has it`(layout: String) throws {
        let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        let id = try #require(TISGetInputSourceProperty(source, kTISPropertyInputSourceID))
        let latin = Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String
        for shortcut in [Shortcut.allow, .deny, .always] {
            let code = try #require(code(shortcut, layout))
            #expect(code == shortcut.keyCode(layout: latin))
        }
    }

    @Test func `the layout in use has a key for all of them`() throws {
        let codes = try [Shortcut.allow, .deny, .always].map { try #require($0.keyCode()) }
        #expect(Set(codes).count == 3)
    }

    @Test func `it is written as on the keys`() {
        #expect([Shortcut.allow, .deny, .always].map(\.title) == ["⌃⌥Y", "⌃⌥N", "⌃⌥A"])
    }
}

/// What a person's three fingers do, looked at every 30 ms.
struct ChordTests {
    private let start = ContinuousClock.now
    private func at(_ milliseconds: Int) -> ContinuousClock.Instant { start + .milliseconds(milliseconds) }

    /// - Returns: when the chord was found, with the letter and both modifiers going down at these times.
    private func looks(letter: Int, modifiers: Int, until end: Int = 1500, from first: Int = 0, every pause: Int = 30) -> [Int] {
        var chord = Chord()
        return stride(from: first, to: end, by: pause).filter { chord.look(isKeyDown: $0 >= letter, areModifiersDown: $0 >= modifiers, at: at($0)) }
    }

    @Test(arguments: [2, 10, 17, 40])
    func `the letter may come first by a hair`(gap: Int) {
        for letter in 100..<130 {
            let found = looks(letter: letter, modifiers: letter + gap)
            #expect(found.count == 1 && found[0] < letter + gap + 30, "\(letter)")
        }
    }

    @Test func `a letter that was typed before is not meant`() {
        for letter in 100..<130 { #expect(looks(letter: letter, modifiers: letter + 101).isEmpty, "\(letter)") }
        #expect(looks(letter: 100, modifiers: 5000).isEmpty)
        // Already down when the request came, or when the app was busy.
        #expect(looks(letter: 0, modifiers: 10, from: 20).isEmpty)
        #expect(looks(letter: 100, modifiers: 110, every: 300).isEmpty)
    }

    @Test func `what the system reports itself is not found again`() {
        var chord = Chord()
        var found = chord.look(isKeyDown: false, areModifiersDown: true, at: at(0))
        let isNew = chord.press(at: at(10))
        // The report comes some milliseconds before the key counts as down.
        found = chord.look(isKeyDown: false, areModifiersDown: true, at: at(12)) || found
        found = chord.look(isKeyDown: true, areModifiersDown: true, at: at(42)) || found
        found = chord.look(isKeyDown: true, areModifiersDown: true, at: at(72)) || found
        found = chord.look(isKeyDown: false, areModifiersDown: true, at: at(102)) || found
        #expect(isNew && !found)
        // The next one is, and then the system comes too late.
        let next = chord.look(isKeyDown: true, areModifiersDown: true, at: at(132))
        let isNewAgain = chord.press(at: at(133))
        #expect(next && !isNewAgain)
    }

    @Test func `a tap too short to be seen does not block the next one`() {
        var chord = Chord()
        let first = chord.press(at: at(0))
        for time in stride(from: 5, to: 200, by: 30) { _ = chord.look(isKeyDown: false, areModifiersDown: true, at: at(time)) }
        let second = chord.press(at: at(200))
        #expect(first && second)
    }
}
