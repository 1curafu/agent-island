import IslandCore
import SwiftUI

/// One black shape that grows out of the notch, or appears below the menu bar where there is none.
struct PanelView: View {
    let model: PanelModel

    var body: some View {
        ZStack(alignment: .top) {
            // Holds the place for the shape while there is no request to draw in it.
            Color.clear.frame(height: 1)
            if let item = model.item {
                PanelContent(item: item, model: model)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if item.id == model.item?.id { model.contentHeight = height }
                    }
                    .opacity(model.leaving == item.id ? 0 : 1)
                    .animation(.easeOut(duration: 0.11), value: model.leaving)
                    .id(item.id)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.11))))
            }
        }
        .frame(width: model.geometry.width)
        .modifier(MovingShape(animator: model.animator, geometry: model.geometry, eyes: PanelEyes(model: model), mark: PanelMark(model: model)))
        .overlay(alignment: .top) {
            if model.form == .resting { RestingButton(model: model) }
        }
        // Every frame of the movement is worked out already. Fading in must not animate it once more.
        .transaction(value: model.isVisible) { $0.animation = nil }
        .opacity(model.isVisible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct PanelContent: View {
    let item: PanelModel.Item
    let model: PanelModel

    var body: some View {
        switch item.content {
        case .request(let request):
            if let draft = model.drafts[item.id] {
                // The choices come like the next request, on top of the question alone.
                ZStack(alignment: .top) {
                    if model.isUnfolded {
                        ChoiceView(item: item, request: request, draft: draft, model: model).transition(coming)
                    } else {
                        NoticeView(item: item, folded: draft.choice, of: request, model: model).transition(coming)
                    }
                }
            } else if request.goesOnInWindow {
                NoticeView(item: item, access: request, model: model)
            } else {
                RequestView(item: item, request: request, model: model)
            }
        case .notice(let notice): NoticeView(item: item, notice: notice, model: model)
        }
    }

    private var coming: AnyTransition { .asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.11))) }
}

/// The only part that is worked out again for every frame. The request inside is laid out once.
private struct MovingShape: ViewModifier {
    let animator: PanelAnimator
    let geometry: PanelGeometry
    let eyes: PanelEyes
    let mark: PanelMark

    func body(content: Content) -> some View {
        let motion = animator.motion
        let leftEdge = (geometry.width - motion.size.width) / 2
        content
            // Goes along with the left edge, like the eyes. Otherwise they would fly across the text.
            .offset(x: leftEdge)
            .overlay(alignment: .topLeading) {
                // Drawn large and made smaller, so that they stay sharp and need no layout.
                let scale = motion.eyes.height / PanelEyes.height
                eyes
                    .scaleEffect(x: scale * (1 - motion.eyeStretch), y: scale * (1 + motion.eyeStretch), anchor: .topLeading)
                    .offset(x: leftEdge + motion.eyes.x, y: motion.eyes.y)
            }
            .overlay(alignment: .topTrailing) {
                mark
                    .frame(width: 2 * geometry.markInset, height: motion.target.stripHeight)
                    .offset(x: -leftEdge)
                    // With Reduce Motion the open panel fades first, and the mark would stand on its text.
                    .opacity(motion.target.isOpen ? 0 : 1)
                    .animation(.easeOut(duration: 0.11), value: motion.target.isOpen)
            }
            .clipShape(Outline(motion.outline(flared: false)))
            .background { Outline(motion.outline(flared: true)).fill(.black) }
    }
}

private struct PanelEyes: View {
    static let height: CGFloat = 24
    let model: PanelModel

    var body: some View {
        let gesture = model.outcome.map { Eyes.Gesture(kind: $0.isAllowed ? .nod : .shake, id: $0.request) }
        Eyes(look: look, gaze: model.gaze, gesture: gesture, calls: model.calls, height: Self.height)
    }

    private var look: Eyes.Look {
        if let outcome = model.outcome { return outcome.isAllowed ? .squinting : .open }
        return [.open, .resting].contains(model.form) ? .waiting : .closed
    }
}

/// A check or a cross on the other side of the camera, once the last request has been answered.
private struct PanelMark: View {
    let model: PanelModel

    var body: some View {
        ZStack {
            if model.form == .strip, let outcome = model.outcome {
                DrawnMark(isCheck: outcome.isAllowed)
                    .id(outcome.request)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.11))))
            } else if model.form == .resting, let caller = model.caller {
                Image(nsImage: caller.app.icon)
                    .resizable()
                    .frame(width: 20, height: 20)
                    .id(caller.id)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.6).combined(with: .opacity).animation(.timingCurve(0.3, 1.5, 0.5, 1, duration: 0.26)),
                        removal: .opacity.animation(.easeOut(duration: 0.11))
                    ))
                    .accessibilityHidden(true)
            } else if model.form == .resting {
                Text(model.behindEyes, format: .number)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.2), value: model.behindEyes)
                    .transition(.opacity.animation(.easeOut(duration: 0.16)))
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The whole strip is one button.
private struct RestingButton: View {
    let model: PanelModel

    var body: some View {
        let size = model.geometry.strip.size
        Button { model.open() } label: { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .frame(width: size.width, height: size.height)
            .accessibilityLabel(model.caller.map { "\(model.behindEyes) waiting, \($0.app.name)" } ?? "\(model.behindEyes) waiting")
            .accessibilityHint("Shows who waits, and for what")
    }
}

/// Drawn like with a pen.
private struct DrawnMark: View {
    let isCheck: Bool
    @State private var isDrawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isThere = isDrawn || reduceMotion
        MarkShape(isCheck: isCheck)
            .trim(from: 0, to: isThere ? 1 : 0)
            .stroke(.white, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
            .animation(.easeOut(duration: 0.26).delay(0.16), value: isDrawn)
            .frame(width: 18, height: 18)
            .scaleEffect(isThere ? 1 : 0.6)
            .animation(.timingCurve(0.3, 1.5, 0.5, 1, duration: 0.26).delay(0.1), value: isDrawn)
            .onAppear { isDrawn = true }
            .accessibilityHidden(true)
    }
}

nonisolated struct MarkShape: Shape {
    let isCheck: Bool

    func path(in rect: CGRect) -> Path {
        Path { path in
            if isCheck {
                path.move(to: CGPoint(x: 3, y: 8.6))
                path.addLine(to: CGPoint(x: 6.6, y: 12))
                path.addLine(to: CGPoint(x: 13, y: 4.6))
            } else {
                path.move(to: CGPoint(x: 4, y: 4))
                path.addLine(to: CGPoint(x: 12, y: 12))
                path.move(to: CGPoint(x: 12, y: 4))
                path.addLine(to: CGPoint(x: 4, y: 12))
            }
        }
        .applying(CGAffineTransform(scaleX: rect.width / 16, y: rect.height / 16))
    }
}

/// Hangs from the middle of the upper edge and does not care how large the view is.
private nonisolated struct Outline: Shape {
    private let path: Path

    init(_ path: CGPath) { self.path = Path(path) }

    func path(in rect: CGRect) -> Path {
        path.offsetBy(dx: rect.midX, dy: rect.minY)
    }
}
