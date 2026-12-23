import AppKit
import SwiftUI

/// The app's only character: a pair of eyes on black, nothing drawn around them.
struct Eyes: View {
    enum Look {
        /// Nobody needs you.
        case closed
        /// An agent is working.
        case open
        /// An agent waits for you.
        case waiting
        /// Allowed.
        case squinting
    }

    let look: Look
    let height: CGFloat

    var body: some View {
        ZStack {
            EyePair(openness: isOpen ? 1 : 0.08, scale: look == .waiting ? 1.12 : 1)
                .fill(look == .waiting ? Color.amber : .white)
                .opacity(isOpen ? 1 : 0)
            EyeArcs(from: 9, bend: 8)
                .stroke(Color.dim, style: line)
                .opacity(look == .closed ? 1 : 0)
            EyeArcs(from: 16, bend: -10)
                .stroke(.white, style: line)
                .opacity(look == .squinting ? 1 : 0)
        }
        .frame(width: height * EyePair.box.width / EyePair.box.height, height: height)
        .accessibilityHidden(true)
    }

    private var isOpen: Bool { look == .open || look == .waiting }
    private var line: StrokeStyle { StrokeStyle(lineWidth: 3.4 * height / EyePair.box.height, lineCap: .round) }
}

extension Color {
    /// "Waiting for you" or "switched on", and nothing else.
    static let amber = Color(red: 1, green: 0xC6 / 255, blue: 0x3D / 255)
    static let dim = Color(white: 0xA6 / 255)
    static let fill = Color(white: 0x26 / 255)
}

private nonisolated struct EyePair: Shape {
    static let box = CGSize(width: 44, height: 24)
    static let centers = [7.8, 36.2]

    var openness: CGFloat
    var scale: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(openness, scale) }
        set { (openness, scale) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let unit = rect.height / Self.box.height
        let size = CGSize(width: 7.6 * scale, height: 12 * scale * openness)
        return Path { path in
            for x in Self.centers {
                path.addEllipse(in: CGRect(x: x - size.width, y: 12 - size.height, width: size.width * 2, height: size.height * 2))
            }
        }
        .applying(CGAffineTransform(scaleX: unit, y: unit))
    }
}

private nonisolated struct EyeArcs: Shape {
    let from: CGFloat
    let bend: CGFloat

    func path(in rect: CGRect) -> Path {
        let unit = rect.height / EyePair.box.height
        return Path { path in
            for x in EyePair.centers {
                path.move(to: CGPoint(x: x - 7, y: from))
                path.addQuadCurve(to: CGPoint(x: x + 7, y: from), control: CGPoint(x: x, y: from + bend))
            }
        }
        .applying(CGAffineTransform(scaleX: unit, y: unit))
    }
}

/// The panel in small, for the menu bar: an outline while nobody needs you, filled when somebody waits.
enum MenuBarGlyph {
    static let idle = image { context in
        context.setLineCap(.round)
        context.setLineWidth(1.6)
        context.addPath(CGPath(
            roundedRect: CGRect(x: 1.8, y: 1.8, width: 22.4, height: 13.4), cornerWidth: 4.6, cornerHeight: 4.6, transform: nil
        ))
        for x in [8.5, 17.5] {
            context.move(to: CGPoint(x: x - 2.2, y: 8))
            context.addQuadCurve(to: CGPoint(x: x + 2.2, y: 8), control: CGPoint(x: x, y: 10.1))
        }
        context.strokePath()
    }

    static let waiting = image { context in
        context.addPath(CGPath(
            roundedRect: CGRect(x: 1, y: 1, width: 24, height: 15), cornerWidth: 5.2, cornerHeight: 5.2, transform: nil
        ))
        for x in [8.5, 17.5] {
            context.addEllipse(in: CGRect(x: x - 2.5, y: 8.5 - 4.4, width: 5, height: 8.8))
        }
        context.fillPath(using: .evenOdd)
    }

    private static func image(_ draw: @escaping (CGContext) -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: 26, height: 17), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(context)
            return true
        }
        image.isTemplate = true
        return image
    }
}
