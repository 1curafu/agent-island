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

    /// On a French keyboard they need ⇧, and in other scripts they are other signs. The keys are in the same place everywhere.
    @Test(arguments: ["US", "French", "Czech", "Arabic", "Dvorak"])
    func `digits are found by their place`(layout: String) {
        #expect((1...6).map { code(.option($0), layout) } == [18, 19, 20, 21, 23, 22])
        #expect(Shortcut.option(2).title == "⌃⌥2")
    }

    @Test func `it is written as on the keys`() {
        #expect([Shortcut.allow, .deny, .always].map(\.title) == ["⌃⌥Y", "⌃⌥N", "⌃⌥A"])
    }
}
