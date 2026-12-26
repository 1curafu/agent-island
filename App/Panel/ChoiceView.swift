import AppKit
import IslandCore
import SwiftUI

/// A question with choices. Each is a row, like in every list here, and picking one is the answer.
struct ChoiceView: View {
    let item: PanelModel.Item
    let request: PermissionRequest
    let draft: ChoiceDraft
    let model: PanelModel

    @State private var hasArrived = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelNames(agent: request.agent, project: request.project, geometry: model.geometry)
                .arriving(hasArrived, after: 0.06)
                .onAppear { hasArrived = true }
            // The next question comes like the next request. One on top of the other, or for a moment the panel would grow by both.
            ZStack(alignment: .top) {
                ChoicePage(item: item, draft: draft, model: model)
                    .id(draft.page)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.11))))
            }
        }
    }
}

private struct ChoicePage: View {
    let item: PanelModel.Item
    let draft: ChoiceDraft
    let model: PanelModel

    @State private var hasArrived = false

    private var question: Choice.Question { draft.question }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The eyes are beside this.
            VStack(alignment: .leading, spacing: 4) {
                QuestionText(text: question.text, geometry: model.geometry)
                    .arriving(hasArrived, after: 0.06)
                if hasRemark {
                    remark.arriving(hasArrived, after: 0.09)
                }
            }
            .frame(minHeight: 42, alignment: .top)
            .padding(.top, 14)
            .padding(.leading, PanelGeometry.textLeading)
            .padding(.trailing, PanelGeometry.padding)
            .padding(.bottom, 8)
            choices
                // Like the buttons: a click meant for another window must not pick anything.
                .allowsHitTesting(model.isArmed)
                .arriving(hasArrived, after: 0.12)
            if !draft.sendsAtOnce {
                buttons
                    .padding(.top, 8)
                    .padding(.horizontal, 8)
                    .arriving(hasArrived, after: 0.19, for: 0.24)
            }
        }
        .padding(.bottom, 8)
        .onAppear { hasArrived = true }
    }

    private var hasRemark: Bool { question.allowsSeveral || draft.choice.questions.count > 1 || model.othersWaiting > 0 }

    private var remark: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if question.allowsSeveral { Text("Pick one or more").foregroundStyle(Color.dim) }
            Spacer(minLength: 0)
            if draft.choice.questions.count > 1 { Text("\(draft.page + 1) of \(draft.choice.questions.count)").foregroundStyle(.white) }
            OthersWaiting(model: model)
        }
        .font(.system(size: 13.5))
    }

    // MARK: Rows

    @ViewBuilder private var choices: some View {
        if rowsHeight > maxRowsHeight {
            FadingScrollView(height: maxRowsHeight) { rows }
        } else {
            rows
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                let isPicked = draft.picked[draft.page].contains(index)
                ChoiceRow(
                    label: option.label, note: option.note, isPicked: isPicked, isLast: false,
                    mark: .number(index + 1, box: question.allowsSeveral ? isPicked : nil), showsKey: showsKey(.option(index + 1))
                ) { model.pick(item.id, index) }
            }
            ChoiceRow(
                label: String(localized: "Answer in your own words"),
                note: item.app.map { String(localized: "In \($0.name)") } ?? String(localized: "In the agent’s window"),
                isPicked: false, isLast: draft.sendsAtOnce, mark: .icon(item.app?.icon), showsKey: false
            ) {
                if model.answer(item.id, .deferToAgent) { item.app?.bringForward() }
            }
            .overlay(alignment: .trailing) {
                LaterButton(key: showsKey(.deny) ? .deny : nil) { model.putAway(item.id) }
                    .padding(.trailing, 12)
            }
        }
    }

    private var rowsHeight: CGFloat {
        let width = model.geometry.width - PanelGeometry.textLeading - PanelGeometry.padding
        return question.options.reduce(ChoiceRow.minHeight) { $0 + ChoiceRow.height(label: $1.label, note: $1.note, width: width) }
    }

    /// What the window has room for besides the question and the buttons.
    private var maxRowsHeight: CGFloat {
        let above = model.geometry.topRow + 14 + max(42, QuestionText.height(of: question.text, in: model.geometry) + (hasRemark ? 22 : 0)) + 8
        // The spring swings a little further than the panel gets.
        return max(ChoiceRow.minHeight * 2, model.geometry.windowSize.height - above - (draft.sendsAtOnce ? 8 : 66) - 24)
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: 6) {
            if draft.page > 0 {
                Button("Back") { model.goBack(item.id) }
                    .buttonStyle(PanelButtonStyle(fill: .fill, text: .white, corner: .leading))
                    .frame(width: 110)
            }
            Button { model.goOn(item.id) } label: { KeyLabel(text: draft.isLast ? "Answer" : "Next", key: showsKey(.allow) ? .allow : nil) }
                // White is the button to press, and there is nothing to press yet.
                .buttonStyle(PanelButtonStyle(
                    fill: draft.canGoOn ? .white : .fill, text: draft.canGoOn ? .black : .dim, corner: draft.page > 0 ? .trailing : .both
                ))
                .animation(.easeOut(duration: 0.15), value: draft.canGoOn)
                .disabled(!draft.canGoOn)
        }
        .opacity(model.isArmed ? 1 : 0.4)
        .animation(.easeOut(duration: 0.15), value: model.isArmed)
        .allowsHitTesting(model.isArmed)
    }

    private func showsKey(_ key: Shortcut) -> Bool { model.showsKeys && model.keys.contains(key) }
}

/// Back behind the eyes. Quiet, because it answers nothing.
private struct LaterButton: View {
    let key: Shortcut?
    let action: () -> Void

    @State private var isUnderPointer = false

    var body: some View {
        Button(action: action) {
            KeyLabel(text: "Later", key: key)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isUnderPointer ? Color.white : .dim)
                .animation(.easeOut(duration: 0.14), value: isUnderPointer)
                .padding(.horizontal, 14)
                .frame(height: ChoiceRow.minHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isUnderPointer = $0 }
        .accessibilityHint("The question waits behind the eyes")
    }
}

private struct ChoiceRow: View {
    enum Mark {
        /// With a box to tick where several can be picked.
        case number(Int, box: Bool?)
        case icon(NSImage?)
    }

    let label: String
    let note: String?
    let isPicked: Bool
    /// Follows the corners of the panel.
    let isLast: Bool
    let mark: Mark
    let showsKey: Bool
    let action: () -> Void

    @State private var isUnderPointer = false

    static let minHeight: CGFloat = 54
    private static let labelFont = NSFont.systemFont(ofSize: 15, weight: .semibold), noteFont = NSFont.systemFont(ofSize: 13)

    static func height(label: String, note: String?, width: CGFloat) -> CGFloat {
        max(minHeight, 16 + label.height(labelFont, width: width, line: 20) + (note?.height(noteFont, width: width, line: 18) ?? 0))
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                sign
                    .frame(width: PanelGeometry.numberTrailing - PanelGeometry.padding, alignment: .trailing)
                    .padding(.trailing, PanelGeometry.textLeading - PanelGeometry.numberTrailing)
                VStack(alignment: .leading, spacing: 0) {
                    Text(label)
                        .font(Font(Self.labelFont))
                        .lineSpacing(20 - CodeText.lineHeight(Self.labelFont))
                        .foregroundStyle(.white)
                        .padding(.vertical, 1)
                    if let note {
                        Text(note)
                            .font(Font(Self.noteFont))
                            .lineSpacing(18 - CodeText.lineHeight(Self.noteFont))
                            .foregroundStyle(Color.dim)
                            .padding(.vertical, 1)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PanelGeometry.padding)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(RowStyle(isLit: isUnderPointer || isPicked, isLast: isLast))
        .onHover { isUnderPointer = $0 }
        .accessibilityLabel(label)
        .accessibilityHint(note ?? "")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    @ViewBuilder private var sign: some View {
        switch mark {
        case .number(let number, let box):
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if box == nil || showsKey {
                    Text(showsKey ? Shortcut.option(number).title : "\(number)")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(box == nil && (isUnderPointer || isPicked) ? Color.amber : .dim)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity.animation(.easeOut(duration: 0.16)))
                }
                if let box {
                    TickBox(isOn: box)
                        .frame(width: 17, height: 17)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3.5 }
                }
            }
            .animation(.easeOut(duration: 0.14), value: isUnderPointer || isPicked)
            .accessibilityHidden(true)
        case .icon(let icon):
            Group {
                if let icon { Image(nsImage: icon).resizable() } else { Image(systemName: "macwindow").foregroundStyle(Color.dim) }
            }
            .frame(width: 24, height: 24)
            // In the middle of both lines.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] - 4 }
            .accessibilityHidden(true)
        }
    }
}

/// A soft capsule under the pointer, and nothing around the others.
private struct RowStyle: ButtonStyle {
    let isLit: Bool
    let isLast: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let bottom: CGFloat = isLast ? 26 : 27
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 27, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: 27, style: .continuous
        )
        configuration.label
            .background {
                shape.fill(Color.fill)
                    .padding(.horizontal, 8)
                    .scaleEffect(isLit || reduceMotion ? 1 : 0.985)
                    .opacity(isLit ? 1 : 0)
                    .animation(reduceMotion ? .easeOut(duration: 0.16) : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.2), value: isLit)
            }
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.spring(duration: 0.2, bounce: 0), value: configuration.isPressed)
    }
}
