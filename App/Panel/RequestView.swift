import AppKit
import IslandCore
import SwiftUI

/// What an agent wants to do, and the answers.
struct RequestView: View {
    let item: PanelModel.Item
    let model: PanelModel

    @State private var hasArrived = false

    private var request: PermissionRequest { item.request }
    private let textLeading: CGFloat = 85

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            names
                .arriving(hasArrived, after: 0.06)
            // The eyes are beside this, at the size of the whole panel's movement.
            VStack(alignment: .leading, spacing: 8) {
                CodeText(text: request.headline, red: request.danger?.parts ?? [], size: headlineSize)
                    .arriving(hasArrived, after: 0.06)
                explanation
                    .arriving(hasArrived, after: 0.09)
                if let rule = request.lastingRule {
                    LastingRuleToggle(rule: rule, isKeyShown: shown(.always) != nil, isOn: Binding { isForGood } set: { model.ticked = $0 ? item.id : nil })
                        .padding(.top, 4)
                        // Like the buttons: a click meant for another window must not tick it.
                        .allowsHitTesting(model.isArmed)
                        .arriving(hasArrived, after: 0.12)
                }
            }
            .frame(minHeight: 42, alignment: .top)
            .padding(.top, 14)
            .padding(.leading, textLeading)
            .padding(.trailing, PanelGeometry.padding)
            if let text = request.body {
                CodeText(text: text, size: bodySize)
                    .padding(.horizontal, PanelGeometry.padding)
                    .padding(.top, 14)
                    .arriving(hasArrived, after: 0.09)
            }
            buttons
                .padding(.top, 18)
                .padding([.horizontal, .bottom], 8)
                .arriving(hasArrived, after: 0.19, for: 0.24)
        }
        .onAppear { hasArrived = true }
    }

    /// Both names end before the camera.
    private var names: some View {
        HStack {
            Text(request.agent.name)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: model.geometry.nameWidth, alignment: .leading)
            Spacer(minLength: 0)
            Text(request.project.leftToRight)
                .foregroundStyle(Color.dim)
                .frame(maxWidth: model.geometry.nameWidth, alignment: .trailing)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, PanelGeometry.padding)
        .frame(height: model.geometry.topRow)
    }

    private var explanation: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            note
                .fixedSize(horizontal: false, vertical: true)
                // Whatever the agent writes here must not reach into the command.
                .clipped()
            Spacer(minLength: 0)
            if let length {
                Text(length).foregroundStyle(.white)
            }
            if model.othersWaiting > 0 {
                Text("\(model.othersWaiting) more")
                    .foregroundStyle(Color.amber)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.3), value: model.othersWaiting)
            }
        }
        .font(.system(size: 13.5))
    }

    /// What the agent says about itself, or our own warning in its place.
    private var note: Text {
        guard let danger = request.danger else { return Text(request.note).foregroundStyle(Color.dim) }
        let warning = Text(danger.reason.warning)
        // The red words may be anywhere in a text that scrolls.
        guard danger.isInBody || headlineSize == .scrolling else { return warning.foregroundStyle(Color.warning) }
        let excerpt = Text(danger.excerpt.leftToRight).font(.system(size: 13, design: .monospaced)).foregroundStyle(Color.danger)
        return Text("\(warning): \(excerpt)").foregroundStyle(Color.warning)
    }

    private var headlineSize: CodeText.Size {
        CodeText.size(of: request.headline, width: model.geometry.width - textLeading - PanelGeometry.padding, upTo: .large)
    }

    private var bodySize: CodeText.Size {
        CodeText.size(of: request.body ?? "", width: model.geometry.width - 2 * PanelGeometry.padding, upTo: .small)
    }

    /// Says how much there is to read where not all of it is in sight.
    private var length: String? {
        let scrolling = [(request.headline, headlineSize), (request.body ?? "", bodySize)].filter { $0.1 == .scrolling }
        guard !scrolling.isEmpty else { return nil }
        return switch PermissionRequest.length(of: scrolling.map(\.0)) {
        case .lines(let count): String(localized: "\(count) lines")
        case .characters(let count): String(localized: "\(count) characters")
        }
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button {
                if model.answer(item.id, .deferToAgent) { item.app?.bringForward() }
            } label: {
                if let icon = item.app?.icon {
                    Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                } else {
                    Image(systemName: "macwindow")
                }
            }
            .buttonStyle(PanelButtonStyle(fill: .fill, text: .white, corner: .leading))
            .frame(width: 58)
            .help(answerElsewhere)
            .accessibilityLabel(answerElsewhere)

            // The white button is the one to press without thinking.
            Button { _ = model.answer(item.id, .deny(message: nil)) } label: { KeyLabel(text: "Deny", key: shown(.deny)) }
                .buttonStyle(PanelButtonStyle(fill: isDangerous ? .white : .fill, text: isDangerous ? .black : .white, corner: nil))
            if isDangerous {
                HoldButton(isHeld: model.held == item.id, time: model.holdTime, key: shown(.allow)) {
                    model.hold(item.id, $0)
                } confirm: {
                    model.confirm(item.id)
                }
                    .frame(width: holdWidth)
            } else {
                Button { _ = model.answer(item.id, .allow) } label: { KeyLabel(text: isForGood ? "Always allow" : "Allow", key: shown(.allow)) }
                    .buttonStyle(PanelButtonStyle(fill: .white, text: .black, corner: .trailing))
            }
        }
        .opacity(model.isArmed ? 1 : 0.4)
        .animation(.easeOut(duration: 0.15), value: model.isArmed)
        // A press that began too early must not count when it ends. The first button counts as well: hit by
        // accident, it would pull another app to the front while you type.
        .allowsHitTesting(model.isArmed)
    }

    private var isForGood: Bool { model.ticked == item.id }

    private func shown(_ key: Shortcut) -> Shortcut? { model.showsKeys && model.keys.contains(key) ? key : nil }

    private var isDangerous: Bool { request.danger != nil }

    /// One and a half times as wide as Deny.
    private var holdWidth: CGFloat { (model.geometry.width - 2 * 8 - 58 - 2 * 6) * 0.6 }

    private var answerElsewhere: String {
        item.app.map { String(localized: "Answer in \($0.name)") } ?? String(localized: "Answer in the agent’s window")
    }
}

private extension View {
    /// Slides down into its place while the panel opens around it.
    func arriving(_ hasArrived: Bool, after delay: Double, for duration: Double = 0.32) -> some View {
        modifier(Arrival(hasArrived: hasArrived, delay: delay, duration: duration))
    }
}

private struct Arrival: ViewModifier {
    let hasArrived: Bool
    let delay: Double
    let duration: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .opacity(hasArrived ? 1 : 0)
            .offset(y: hasArrived || reduceMotion ? 0 : -10)
            .blur(radius: hasArrived || reduceMotion || reduceTransparency ? 0 : 4)
            .animation(
                reduceMotion ? .easeOut(duration: 0.16) : .timingCurve(0.2, 0.8, 0.2, 1, duration: duration).delay(delay),
                value: hasArrived
            )
    }
}

/// A command, path or change. As large as it fits, and never cut off: what does not fit scrolls.
private struct CodeText: View {
    enum Size { case large, small, scrolling }

    let text: String
    var red: [Range<String.Index>] = []
    let size: Size

    private static let large = NSFont.monospacedSystemFont(ofSize: 17, weight: .medium)
    private static let small = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    private static let maxHeight: CGFloat = 160
    private static let fade: CGFloat = 12

    static func size(of text: String, width: CGFloat, upTo largest: Size) -> Size {
        // Longer texts never fit, and measuring them takes time.
        guard text.utf8.count <= 2000 else { return .scrolling }
        func height(_ font: NSFont) -> CGFloat {
            let size = CGSize(width: width, height: .greatestFiniteMagnitude)
            return (drawn(text) as NSString).boundingRect(with: size, options: .usesLineFragmentOrigin, attributes: [.font: font]).height
        }
        if largest == .large, height(large) < lineHeight(large) * 3.5 { return .large }
        return height(small) <= maxHeight ? .small : .scrolling
    }

    private static func lineHeight(_ font: NSFont) -> CGFloat { NSLayoutManager().defaultLineHeight(for: font) }

    var body: some View {
        switch size {
        case .large:
            code(Self.large).lineSpacing(24 - Self.lineHeight(Self.large))
        case .small:
            code(Self.small)
        case .scrolling:
            ScrollView {
                code(Self.small).padding(.bottom, Self.fade)
            }
            .frame(height: Self.maxHeight)
            // Text that runs out of sight fades instead of ending on a full line.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                }
            }
        }
    }

    /// A line may not end inside "--filter"; the joiner is invisible and only there for the layout.
    private static func drawn(_ text: String) -> String {
        text.replacing("-", with: "-\u{2060}").leftToRight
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
        for (index, piece) in Self.drawn(marked).split(separator: "\u{1}", omittingEmptySubsequences: false).enumerated() {
            var run = AttributedString(piece)
            if !index.isMultiple(of: 2) { run.foregroundColor = .danger }
            result += run
        }
        return result
    }

    private func code(_ font: NSFont) -> some View {
        (red.isEmpty ? Text(Self.drawn(text)) : Text(colored))
            .font(Font(font))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The corner of the panel a button sits in.
enum PanelCorner { case leading, trailing }

extension View {
    /// All buttons of the panel look and give way alike.
    func panelButton(isPressed: Bool, corner: PanelCorner?, @ViewBuilder fill: () -> some View) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 12, bottomLeadingRadius: corner == .leading ? 26 : 12,
            bottomTrailingRadius: corner == .trailing ? 26 : 12, topTrailingRadius: 12, style: .continuous
        )
        return font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background { fill().clipShape(shape) }
            .contentShape(shape)
            .scaleEffect(isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2, bounce: 0), value: isPressed)
    }
}

private struct PanelButtonStyle: ButtonStyle {
    let fill: Color
    let text: Color
    let corner: PanelCorner?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(text)
            .panelButton(isPressed: configuration.isPressed, corner: corner) { fill }
    }
}
