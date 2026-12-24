/// How the panel shows text that somebody else wrote: what is read has to be what runs.
extension String {
    /// Nothing stays hidden: characters that are invisible, look like a space or reorder the text appear as
    /// ⟨U+202E⟩, and a long gap, which would push the rest out of sight, as its length.
    var visible: String { spelledOut(keeping: ["\n", "\t"]) }

    /// The same for text that has no business containing line breaks, such as a path.
    var visibleLine: String { spelledOut(keeping: []) }

    /// For drawing. Hebrew and Arabic letters turn the text around them, and "א=1; rm x #א echo" would read
    /// as an echo with a comment. This keeps every line in the order it runs.
    public var leftToRight: String {
        // The first mark sets the direction of the line, which tabs follow, the second that of everything in it.
        unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "\u{200E}\u{202D}" + String($0) + "\u{202C}" }.joined(separator: "\n")
    }

    private func spelledOut(keeping allowed: Set<Unicode.Scalar>) -> String {
        let scalars = Array(unicodeScalars)
        var result = String.UnicodeScalarView()
        var index = 0
        var marks = 0
        while index < scalars.count {
            let gap = scalars[index...].prefix(while: \.isBlank)
            if gap.count > 80 || gap.count(where: { $0 == "\n" }) > 5 {
                let mark = "⟨\(gap.count) blank characters⟩"
                let breaksLine = allowed.contains("\n") && gap.contains("\n")
                result.append(contentsOf: (breaksLine ? "\n\(mark)\n" : mark).unicodeScalars)
                index = gap.endIndex
                continue
            }
            let end = max(gap.endIndex, index + 1)
            for position in index..<end {
                let scalar = scalars[position]
                let previous = position > 0 ? scalars[position - 1] : nil
                let next = position + 1 < scalars.count ? scalars[position + 1] : nil
                marks = scalar.isMark ? marks + 1 : 0
                // More of them than any script needs would reach into the lines above and below.
                let isPiledUp = marks > 3
                if allowed.contains(scalar)
                    || !isPiledUp && (!scalar.isHidden || scalar.isPartOfGlyph(after: previous, before: next)) {
                    result.append(scalar)
                } else {
                    result.append(contentsOf: scalar.code.unicodeScalars)
                }
            }
            index = end
        }
        return String(result)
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
        // The last two are drawn as nothing, though Unicode does not say so.
        default: properties.isDefaultIgnorableCodePoint || self == "\u{2800}" || self == "\u{FFFC}"
        }
    }

    /// An accent or the like, drawn over the character before it.
    var isMark: Bool { [.nonspacingMark, .enclosingMark].contains(properties.generalCategory) }

    /// Takes up room without showing anything. The braille pattern without dots is no space to Unicode.
    var isBlank: Bool { properties.isWhitespace || self == "\u{2800}" }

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
