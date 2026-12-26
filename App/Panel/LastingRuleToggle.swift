import IslandCore
import SwiftUI

/// "Don't ask again about …", with the agent's own rule in it. Not an answer: it changes what Allow means.
struct LastingRuleToggle: View {
    let rule: LastingRule
    let isKeyShown: Bool
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            // Its own words, so that nothing is allowed that cannot be read here.
            let rules = rule.texts.dropFirst().reduce(quoted(rule.texts.first ?? "")) { Text("\($0) and \(quoted($1))") }
            rule.isForSession ? Text("Don’t ask again about \(rules) in this session") : Text("Don’t ask again about \(rules)")
        }
        .toggleStyle(BoxStyle(isKeyShown: isKeyShown))
        .font(.system(size: 13.5))
        .foregroundStyle(Color(white: 0xDA / 255))
    }

    private func quoted(_ text: String) -> Text {
        Text(text.leftToRight).font(.system(size: 13, design: .monospaced)).foregroundStyle(.white)
    }
}

private struct BoxStyle: ToggleStyle {
    let isKeyShown: Bool
    private static let size: CGFloat = 17

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Box(isOn: configuration.isOn)
                    .frame(width: Self.size, height: Self.size)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3.5 }
                configuration.label.fixedSize(horizontal: false, vertical: true)
                // Always has its place: the words must not wrap in another way, and the panel not grow, when it is shown.
                Text(Shortcut.always.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .opacity(isKeyShown ? 0.55 : 0)
                    .animation(.easeOut(duration: 0.16), value: isKeyShown)
                    .fixedSize()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
        }
    }
}

private struct Box: View {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        ZStack {
            shape.strokeBorder(Color(white: 0x6F / 255), lineWidth: 1.5)
            shape.fill(Color.amber)
                .scaleEffect(isOn || reduceMotion ? 1 : 0.5)
                .opacity(isOn ? 1 : 0)
            MarkShape(isCheck: true)
                .trim(from: 0, to: isOn || reduceMotion ? 1 : 0)
                .stroke(.black, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .padding(1.5)
                .opacity(isOn ? 1 : 0)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22), value: isOn)
    }
}
