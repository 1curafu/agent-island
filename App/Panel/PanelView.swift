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
                RequestView(item: item, model: model)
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
        .modifier(MovingShape(animator: model.animator, width: model.geometry.width))
        // Every frame of the movement is worked out already. Fading in must not animate it once more.
        .transaction(value: model.isVisible) { $0.animation = nil }
        .opacity(model.isVisible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// The only part that is worked out again for every frame. The request inside is laid out once.
private struct MovingShape: ViewModifier {
    let animator: PanelAnimator
    let width: CGFloat

    func body(content: Content) -> some View {
        let motion = animator.motion
        content
            // Goes along with the left edge, like the eyes. Otherwise they would fly across the text.
            .offset(x: (width - motion.size.width) / 2)
            .overlay(alignment: .topLeading) { eyes(motion) }
            .clipShape(Outline(motion.outline(flared: false)))
            .background { Outline(motion.outline(flared: true)).fill(.black) }
    }

    /// Drawn large and made smaller, so that they stay sharp and need no layout.
    private func eyes(_ motion: PanelMotion) -> some View {
        let scale = motion.eyes.height / 24
        return Eyes(look: .waiting, height: 24)
            .scaleEffect(x: scale * (1 - motion.eyeStretch), y: scale * (1 + motion.eyeStretch), anchor: .topLeading)
            .offset(x: (width - motion.size.width) / 2 + motion.eyes.x, y: motion.eyes.y)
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
