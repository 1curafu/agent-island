import IslandCore
import SwiftUI

/// Who asks, on both sides of the camera. Both names end before it.
struct PanelNames: View {
    let agent: AgentKind
    let project: String
    let geometry: PanelGeometry

    var body: some View {
        HStack {
            Text(agent.name)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: geometry.nameWidth, alignment: .leading)
            Spacer(minLength: 0)
            Text(project.leftToRight)
                .foregroundStyle(Color.dim)
                .frame(maxWidth: geometry.nameWidth, alignment: .trailing)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, PanelGeometry.padding)
        .frame(height: geometry.topRow)
    }
}

/// How many are in line behind this one.
struct OthersWaiting: View {
    let model: PanelModel

    var body: some View {
        if model.othersWaiting > 0 {
            Text("\(model.othersWaiting) more")
                .foregroundStyle(Color.amber)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.3), value: model.othersWaiting)
        }
    }
}

/// What an agent asks in words. As large as it fits; what does not fit scrolls.
struct QuestionText: View {
    let text: String
    let geometry: PanelGeometry
    /// Then the rest is left out, and says so.
    var maxLines: Int?

    private static let large = NSFont.systemFont(ofSize: 17, weight: .medium), small = NSFont.systemFont(ofSize: 14, weight: .medium)

    static func height(of text: String, in geometry: PanelGeometry) -> CGFloat {
        let (font, height) = size(of: text, in: geometry)
        return min(height, font == large ? height : geometry.scrollHeight)
    }

    private static func size(of text: String, in geometry: PanelGeometry) -> (NSFont, CGFloat) {
        let width = geometry.width - PanelGeometry.textLeading - PanelGeometry.padding
        let height = text.height(large, width: width, line: 24)
        return height <= min(4 * 24, geometry.scrollHeight) ? (large, height) : (small, text.height(small, width: width, line: 19))
    }

    var body: some View {
        let (font, height) = maxLines == nil ? Self.size(of: text, in: geometry) : (Self.large, 0)
        if font == Self.small, height > geometry.scrollHeight {
            FadingScrollView(height: geometry.scrollHeight) { words(font, line: 19) }
        } else {
            words(font, line: font == Self.large ? 24 : 19)
        }
    }

    private func words(_ font: NSFont, line: CGFloat) -> some View {
        Text(text)
            .font(Font(font))
            .lineSpacing(line - CodeText.lineHeight(font))
            .foregroundStyle(.white)
            .lineLimit(maxLines)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension String {
    /// How high it gets, in whole lines.
    func height(_ font: NSFont, width: CGFloat, line: CGFloat) -> CGFloat {
        let size = CGSize(width: width, height: .greatestFiniteMagnitude)
        let height = (self as NSString).boundingRect(with: size, options: .usesLineFragmentOrigin, attributes: [.font: font]).height
        return (height / CodeText.lineHeight(font)).rounded() * line
    }
}

extension View {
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

/// The corner of the panel a button sits in.
enum PanelCorner { case leading, trailing, both }

extension View {
    /// All buttons of the panel look and give way alike.
    func panelButton(isPressed: Bool, corner: PanelCorner?, @ViewBuilder fill: () -> some View) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 12, bottomLeadingRadius: [.leading, .both].contains(corner) ? 26 : 12,
            bottomTrailingRadius: [.trailing, .both].contains(corner) ? 26 : 12, topTrailingRadius: 12, style: .continuous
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

struct PanelButtonStyle: ButtonStyle {
    let fill: Color
    let text: Color
    let corner: PanelCorner?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(text)
            .panelButton(isPressed: configuration.isPressed, corner: corner) { fill }
    }
}
