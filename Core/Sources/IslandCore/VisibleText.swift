import Foundation

/// How the panel shows text that somebody else wrote: what is read has to be what runs.
extension String {
    /// Nothing stays hidden: characters that are invisible, look like a space or reorder the text appear as
    /// ⟨U+202E⟩, and a long gap, which would push the rest out of sight, as its length.
    var visible: String { visible(locating: []).text }

    /// - Parameter bytes: positions in this text, in ascending order.
    /// - Returns: also where they are in the new one.
    func visible(locating bytes: [Int]) -> (text: String, places: [Int]) { spelledOut(keeping: ["\n", "\t"], locating: bytes) }

    /// The same for text that has no business containing line breaks, such as a path.
    var visibleLine: String { spelledOut(keeping: [], locating: []).text }

    /// The same for a line of a file, where tabs are nothing special.
    var visibleCodeLine: String { spelledOut(keeping: ["\t"], locating: []).text }

    /// The same for sentences that are only read and never run: one line, with single spaces between the words.
    var words: String {
        // French and Japanese have spaces of their own.
        let plain = unicodeScalars.map { $0.properties.generalCategory == .spaceSeparator ? " " : String($0) }.joined()
        return plain.visible.split { $0.isWhitespace }.joined(separator: " ")
    }

    /// For drawing. Hebrew and Arabic letters turn the text around them, and "א=1; rm x #א echo" would read
    /// as an echo with a comment. This keeps every line in the order it runs.
    public var leftToRight: String {
        // The first mark sets the direction of the line, which tabs follow, the second that of everything in it.
        unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "\u{200E}\u{202D}" + String($0) + "\u{202C}" }.joined(separator: "\n")
    }

    private func spelledOut(keeping allowed: Set<Unicode.Scalar>, locating wanted: [Int]) -> (text: String, places: [Int]) {
        let scalars = Array(unicodeScalars)
        var result = String.UnicodeScalarView()
        var index = 0
        var marks = 0
        var places: [Int] = []
        var (read, written) = (0, 0)
        func locate() {
            while places.count < wanted.count, wanted[places.count] <= read { places.append(written) }
        }
        func write(_ text: some Sequence<Unicode.Scalar>) {
            for scalar in text {
                result.append(scalar)
                written += UTF8.width(scalar)
            }
        }
        while index < scalars.count {
            let gap = scalars[index...].prefix(while: \.isBlank)
            if gap.count > 80 || gap.count(where: { $0 == "\n" }) > 5 {
                let mark = "⟨\(gap.count) blank characters⟩"
                let breaksLine = allowed.contains("\n") && gap.contains("\n")
                locate()
                read += gap.reduce(0) { $0 + UTF8.width($1) }
                write((breaksLine ? "\n\(mark)\n" : mark).unicodeScalars)
                index = gap.endIndex
                continue
            }
            let end = max(gap.endIndex, index + 1)
            for position in index..<end {
                let scalar = scalars[position]
                locate()
                read += UTF8.width(scalar)
                let previous = position > 0 ? scalars[position - 1] : nil
                let next = position + 1 < scalars.count ? scalars[position + 1] : nil
                if scalar.isMark {
                    marks += 1
                } else if marks > 0, !scalar.continuesPile {
                    marks = 0
                }
                // More of them than any script needs would reach into the lines above and below.
                let isPiledUp = marks > 3
                if allowed.contains(scalar)
                    || !isPiledUp && (!scalar.isHidden || scalar.isPartOfGlyph(after: previous, before: next)) {
                    write(CollectionOfOne(scalar))
                } else {
                    write(scalar.code.unicodeScalars)
                }
            }
            index = end
        }
        locate()
        return (String(result), places)
    }
}

private extension Unicode.Scalar {
    var code: String {
        let hex = String(value, radix: 16, uppercase: true)
        return "⟨U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex + "⟩"
    }

    var isHidden: Bool {
        switch properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: true
        // To a shell the others are part of a word: "x⟨U+00A0⟩#y; rm z" is no comment, but would look like one.
        case .spaceSeparator: self != " "
        default: properties.isDefaultIgnorableCodePoint || Self.empty.contains(self)
        }
    }

    /// An accent or the like, drawn over the character before it.
    var isMark: Bool {
        switch properties.generalCategory {
        case .nonspacingMark, .enclosingMark: true
        // Some Arabic ones count as letters.
        case .otherLetter: self == "\u{674}" || (0xFC5E...0xFE7F).contains(value) && isAccentOnSpace
        default: false
        }
    }

    /// Neither a joiner nor an accent that brings its own space gives further marks a new character to sit on.
    var continuesPile: Bool { properties.isDefaultIgnorableCodePoint || isAccentOnSpace }

    /// Such as "¨".
    private var isAccentOnSpace: Bool {
        guard !isASCII else { return false }
        let parts = String(self).decomposedStringWithCompatibilityMapping.unicodeScalars
        return parts.first == " " && parts.count > 1
    }

    /// Takes up room without showing anything.
    var isBlank: Bool { properties.isWhitespace || Self.empty.contains(self) }

    /// Drawn as nothing, though to Unicode they are neither spaces nor ignorable: the braille pattern without
    /// dots, the place of an object, blank hieroglyphs, a filler and a note without a head.
    static let empty: Set<Unicode.Scalar> = ["\u{2800}", "\u{FFFC}", "\u{13441}", "\u{13442}", "\u{16FE4}", "\u{1D159}"]

    /// Joiners and emoji marks change how their neighbours look. Anywhere else they do nothing, unseen.
    func isPartOfGlyph(after previous: Unicode.Scalar?, before next: Unicode.Scalar?) -> Bool {
        guard let previous else { return false }
        switch self {
        case "\u{200C}", "\u{200D}":
            guard let next else { return false }
            if previous.isInJoiningScript, next.isInJoiningScript { return true }
            return self == "\u{200D}" && (previous.isPictograph || previous == "\u{FE0F}") && next.isPictograph
        case "\u{FE0E}", "\u{FE0F}":
            // The second half is a keycap: a digit, this mark and the key around it.
            return previous.isPictograph || next == "\u{20E3}"
        default:
            return false
        }
    }

    /// Digits, "#" and "*" count as emoji too, but look the same with and without a mark.
    var isPictograph: Bool { properties.isEmoji && !isASCII }

    /// Arabic to Sinhala: scripts in which a joiner changes the letters next to it.
    var isInJoiningScript: Bool { (0x0600...0x0DFF).contains(value) }
}
