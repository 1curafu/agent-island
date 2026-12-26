import AppKit
import IslandCore
import SwiftUI

/// What changes in a file: numbers, signs and colours over the whole width of the panel.
struct DiffView: View {
    let lines: [DiffLine]
    /// What else the tool was given.
    let rest: String?
    let isScrolling: Bool
    let maxHeight: CGFloat

    private static let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    private static let rowHeight: CGFloat = 22
    private static let signEnd: CGFloat = 71
    private static let textLeading: CGFloat = 85

    /// Whether all of it is in sight without scrolling.
    static func fits(_ lines: [DiffLine], rest: String?, width: CGFloat, maxHeight: CGFloat) -> Bool {
        // Longer ones never do, and measuring them takes time.
        guard CGFloat(lines.count) * rowHeight <= maxHeight, lines.reduce(0, { $0 + $1.text.utf8.count }) <= 2000 else { return false }
        let rows = lines.reduce(0) { height, line in
            let text = CodeText.height(of: line.text, font: font, width: width - textLeading - PanelGeometry.padding)
            return height + max(1, (text / CodeText.lineHeight(font)).rounded()) * rowHeight
        }
        return rows + restHeight(rest, width: width) <= maxHeight
    }

    private static func restHeight(_ rest: String?, width: CGFloat) -> CGFloat {
        guard let rest else { return 0 }
        guard rest.utf8.count <= 2000 else { return .infinity }
        return restGap + CodeText.height(of: rest, font: CodeText.small, width: width - 2 * PanelGeometry.padding)
    }

    private static let restGap: CGFloat = 10

    var body: some View {
        if isScrolling {
            // Only the rows in sight are made: there can be thousands.
            FadingScrollView(height: maxHeight) { LazyVStack(spacing: 0) { rows } }
        } else {
            VStack(spacing: 0) { rows }
        }
    }

    @ViewBuilder private var rows: some View {
        ForEach(lines.indices, id: \.self) { row(lines[$0]) }
        if let rest {
            CodeText(text: rest, size: .small, maxHeight: maxHeight)
                .padding(.horizontal, PanelGeometry.padding)
                .padding(.top, Self.restGap)
        }
    }

    private func row(_ line: DiffLine) -> some View {
        let spare = Self.rowHeight - CodeText.lineHeight(Self.font)
        return HStack(alignment: .firstTextBaseline, spacing: Self.textLeading - Self.signEnd) {
            Text(verbatim: [line.number.map(String.init), line.kind.sign].compactMap { $0 }.joined(separator: " "))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .opacity(0.6)
                .frame(width: Self.signEnd, alignment: .trailing)
            Text(line.text.drawnAsCode)
                .lineSpacing(spare)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Font(Self.font))
        .foregroundStyle(line.kind.color)
        .padding(.vertical, spare / 2)
        .padding(.trailing, PanelGeometry.padding)
        .frame(minHeight: Self.rowHeight)
        .background(line.kind.background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [line.kind.name, line.number.map(String.init), line.text].compactMap { $0 }.joined(separator: " ")))
    }
}

private extension DiffLine.Kind {
    var sign: String? {
        switch self {
        case .removed: "−"
        case .added: "+"
        case .remark: "⋯"
        // As wide as the others, so that the numbers stay in line.
        case .same: " "
        case .file: nil
        }
    }

    var name: String? {
        switch self {
        case .removed: String(localized: "Removed")
        case .added: String(localized: "Added")
        case .same, .remark, .file: nil
        }
    }

    var color: Color {
        switch self {
        case .removed: .warning
        case .added: Color(red: 0x93 / 255, green: 0xE3 / 255, blue: 0xB0 / 255)
        case .same, .remark: .dim
        case .file: .white
        }
    }

    var background: Color {
        switch self {
        case .removed: .danger.opacity(0.17)
        case .added: Color(red: 0x4C / 255, green: 0xC9 / 255, blue: 0x7A / 255).opacity(0.15)
        case .same, .remark, .file: .clear
        }
    }
}
