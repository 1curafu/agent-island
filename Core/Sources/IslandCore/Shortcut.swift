import Carbon.HIToolbox

/// A key that answers a request from any app, always together with ⌃⌥.
public struct Shortcut: Sendable, Hashable {
    public static let allow = Shortcut(letter: "y")
    public static let deny = Shortcut(letter: "n")
    /// Ticks "Don't ask again".
    public static let always = Shortcut(letter: "a")

    /// Picks a choice, from 1 on.
    public static func option(_ number: Int) -> Shortcut { Shortcut(letter: Character("\(min(max(number, 1), digits.count))")) }

    /// Where 1 to 6 are, on every keyboard.
    private static let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6].map(UInt32.init)

    public let letter: Character

    public var title: String { "⌃⌥" + letter.uppercased() }

    /// Which key has the letter on it: Y is where Z is on another keyboard.
    /// - Parameter layout: the id of an input source, `nil` for the one in use. Where it has no such letter, like a Cyrillic
    ///   one, the last layout that has Latin letters counts.
    @MainActor
    public func keyCode(layout: String? = nil) -> UInt32? {
        if let digit = letter.wholeNumberValue { return Self.digits[digit - 1] }
        let chosen = if let layout {
            (TISCreateInputSourceList([kTISPropertyInputSourceID as String: layout] as CFDictionary, true)?
                .takeRetainedValue() as? [TISInputSource])?.first
        } else {
            TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        }
        return chosen.flatMap(keyCode(in:)) ?? (TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()).flatMap(keyCode(in:))
    }

    private func keyCode(in source: TISInputSource) -> UInt32? {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.assumingMemoryBound(to: UCKeyboardLayout.self).baseAddress else { return nil }
            return (0..<128).first { key in
                var deadKeys: UInt32 = 0, length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, UInt16(key), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeys, characters.count, &length, &characters
                )
                return status == noErr && String(decoding: characters.prefix(length), as: UTF16.self) == String(letter)
            }
        }
    }
}
