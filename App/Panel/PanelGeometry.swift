import AppKit

/// Where the panel is and how large its fixed parts are, read from the screen it is on.
struct PanelGeometry: Equatable {
    /// `nil` on a screen without a camera.
    let notch: CGSize?
    let width: CGFloat
    /// As high as the notch, so that everything below it is clear of the camera.
    let topRow: CGFloat
    /// The middle of the panel's upper edge, in screen coordinates.
    let anchor: CGPoint
    let maxHeight: CGFloat

    init(screen: NSScreen) {
        let frame = screen.frame
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let notch = CGSize(width: frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
            self.notch = notch
            width = max(480, notch.width + 200)
            topRow = notch.height
            anchor = CGPoint(x: frame.minX + left.width + notch.width / 2, y: frame.maxY)
        } else {
            notch = nil
            width = 480
            topRow = 38
            anchor = CGPoint(x: frame.midX, y: screen.visibleFrame.maxY - 8)
        }
        maxHeight = anchor.y - screen.visibleFrame.minY
    }

    /// The width of a name beside the camera.
    var nameWidth: CGFloat { (width - (notch?.width ?? 0)) / 2 - Self.padding - 8 }

    static let padding: CGFloat = 26
}
