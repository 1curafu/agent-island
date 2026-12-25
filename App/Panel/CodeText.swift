import AppKit
import SwiftUI

/// A command, a path or arguments. As large as it fits, and never cut off: what does not fit scrolls.
struct CodeText: View {
    enum Size { case large, small, scrolling }

    let text: String
    var red: [Range<String.Index>] = []
    let size: Size
    /// As high as it may get on the panel.
    let maxHeight: CGFloat

    private static let large = NSFont.monospacedSystemFont(ofSize: 17, weight: .medium)
    static let small = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    static func size(of text: String, width: CGFloat, maxHeight: CGFloat, upTo largest: Size) -> Size {
        // Longer texts never fit, and measuring them takes time.
        guard text.utf8.count <= 2000 else { return .scrolling }
        if largest == .large, height(of: text, font: large, width: width) < min(lineHeight(large) * 3.5, maxHeight) { return .large }
        return height(of: text, font: small, width: width) <= maxHeight ? .small : .scrolling
    }

    static func height(of text: String, font: NSFont, width: CGFloat) -> CGFloat {
        let size = CGSize(width: width, height: .greatestFiniteMagnitude)
        return (text.drawnAsCode as NSString).boundingRect(with: size, options: .usesLineFragmentOrigin, attributes: [.font: font]).height
    }

    static func lineHeight(_ font: NSFont) -> CGFloat { NSLayoutManager().defaultLineHeight(for: font) }

    var body: some View {
        switch size {
        case .large:
            code(Self.large).lineSpacing(24 - Self.lineHeight(Self.large))
        case .small:
            code(Self.small)
        case .scrolling:
            FadingScrollView(height: maxHeight) { code(Self.small) }
        }
    }

    /// The marks around the red words cannot be in the text itself: signs like these are spelled out there.
    private var colored: AttributedString {
        var marked = ""
        var index = text.startIndex
        for part in red {
            marked += text[index..<part.lowerBound] + "\u{1}" + text[part] + "\u{1}"
            index = part.upperBound
        }
        marked += text[index...]

        var result = AttributedString()
        for (index, piece) in marked.drawnAsCode.split(separator: "\u{1}", omittingEmptySubsequences: false).enumerated() {
            var run = AttributedString(piece)
            if !index.isMultiple(of: 2) { run.foregroundColor = .danger }
            result += run
        }
        return result
    }

    private func code(_ font: NSFont) -> some View {
        (red.isEmpty ? Text(text.drawnAsCode) : Text(colored))
            .font(Font(font))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Text that runs out of sight fades instead of ending on a full line.
struct FadingScrollView<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: Content

    private let fade: CGFloat = 12

    var body: some View {
        ScrollView {
            content.padding(.bottom, fade)
        }
        .frame(height: height)
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: fade)
            }
        }
    }
}

extension String {
    /// A line may not end inside "--filter"; the joiner is invisible and only there for the layout.
    var drawnAsCode: String { replacing("-", with: "-\u{2060}").leftToRight }
}
