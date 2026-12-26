import AppKit
import IslandCore

/// What the panel is at the moment.
enum PanelForm {
    /// Behind the camera, or not there at all.
    case hidden
    /// As high as the menu bar, with the answer you have just given.
    case strip
    /// The same, with the number of agents that wait without the panel being open.
    case resting
    case open
}

extension NSScreen {
    /// The one with a notch, otherwise the one you are working on. There may be none at all.
    static var forPanel: NSScreen? { screens.first(where: \.hasNotch) ?? main ?? screens.first }

    /// How the window server names the display.
    var uuid: String? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    var hasNotch: Bool { safeAreaInsets.top > 0 && auxiliaryTopLeftArea != nil && auxiliaryTopRightArea != nil }
}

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

    /// - Parameter screen: `nil` while no display is connected. Then the panel does not come out.
    init(screen: NSScreen?, shape: DisplayMode.Shape) {
        let frame = screen?.frame ?? .zero, visibleFrame = screen?.visibleFrame ?? .zero
        if shape == .notch, let screen, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let notch = CGSize(width: frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
            self.notch = notch
            width = max(480, notch.width + 200)
            topRow = notch.height
            anchor = CGPoint(x: frame.minX + left.width + notch.width / 2, y: frame.maxY)
        } else {
            notch = nil
            width = 480
            topRow = 38
            anchor = CGPoint(x: frame.midX, y: visibleFrame.maxY - 8)
        }
        maxHeight = anchor.y - visibleFrame.minY
    }

    /// What the panel is drawn in, with room for the spring to overshoot.
    var windowSize: CGSize { CGSize(width: width + 48, height: min(maxHeight, 640)) }

    /// How high a command or a change may be before it scrolls. There can be two of them, and what is around them takes up to
    /// 310: on a small screen the buttons must not end up below its edge.
    var scrollHeight: CGFloat { min(max((windowSize.height - 310) / 2, 36), 160) }

    /// The width of a name beside the camera.
    var nameWidth: CGFloat { (width - (notch?.width ?? 0)) / 2 - Self.padding - 8 }

    static let padding: CGFloat = 26
    /// Where the text beside the eyes begins, and where the numbers before it end.
    static let textLeading: CGFloat = 85
    static let numberTrailing: CGFloat = 71

    /// Behind the camera, or as a small pill where there is none.
    var hidden: PanelMotion.Target {
        guard let notch else {
            return .init(
                size: CGSize(width: 92, height: 34), eyes: EyesPlace(x: 18, y: 10, height: 14), stripHeight: 34, notchWidth: nil, isOpen: false
            )
        }
        let height: CGFloat = 16
        let eyes = EyesPlace(x: 17, y: (notch.height - height) / 2, height: height)
        return .init(size: notch, eyes: eyes, stripHeight: notch.height, notchWidth: notch.width, isOpen: false)
    }

    /// The eyes on one side of the camera, a mark on the other.
    var strip: PanelMotion.Target {
        var target = hidden
        if let notch {
            target.size.width = notch.width + 92
            // The amber ones are larger, and must not reach behind the camera.
            target.eyes.x = 14
        }
        return target
    }

    /// From the right edge of the strip to the middle of its mark.
    var markInset: CGFloat { notch == nil ? 26 : 24 }

    /// Around a content of this height.
    func open(height: CGFloat) -> PanelMotion.Target {
        .init(
            size: CGSize(width: width, height: height), eyes: EyesPlace(x: 27, y: topRow + 20, height: 22),
            stripHeight: hidden.stripHeight, notchWidth: hidden.notchWidth, isOpen: true
        )
    }
}
