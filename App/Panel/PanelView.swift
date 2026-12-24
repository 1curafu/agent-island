import SwiftUI

/// One black shape that grows out of the notch, or appears below the menu bar where there is none.
struct PanelView: View {
    let model: PanelModel
    @State private var contentHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isFullSize = model.isOpen || reduceMotion
        let closed = model.geometry.notch ?? CGSize(width: 160, height: model.geometry.topRow)
        ZStack(alignment: .top) {
            if let item = model.item {
                RequestView(item: item, model: model)
                    .id(item.id)
                    .transition(.opacity)
            }
        }
        .frame(width: model.geometry.width)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            withAnimation(model.isOpen ? .panelOpens : nil) { contentHeight = height }
        }
        .opacity(isFullSize ? 1 : 0)
        .frame(
            width: isFullSize ? model.geometry.width : closed.width,
            height: isFullSize ? max(contentHeight, closed.height) : closed.height,
            alignment: .top
        )
        .background(.black)
        .clipShape(shape(isFullSize: isFullSize))
        .opacity(isVisible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// At the notch the closed shape is as black as the camera housing, so it needs no fade.
    private var isVisible: Bool { model.isOpen || (model.geometry.notch != nil && !reduceMotion) }

    private func shape(isFullSize: Bool) -> UnevenRoundedRectangle {
        let hasNotch = model.geometry.notch != nil
        let bottom: CGFloat = isFullSize ? (hasNotch ? 34 : 32) : (hasNotch ? 12 : 19)
        let top: CGFloat = hasNotch ? 0 : bottom
        return UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous
        )
    }
}
