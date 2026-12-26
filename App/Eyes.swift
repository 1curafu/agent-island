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

    /// What they look at. There are no pupils: the eyes move as a whole.
    enum Gaze: Equatable {
        /// You.
        case ahead
        /// The command beside them.
        case command
        /// Something else, across and down, in units of the 24 the eyes are high.
        case toward(CGVector)

        fileprivate var offset: CGVector {
            switch self {
            case .ahead: .zero
            case .command: CGVector(dx: 4, dy: 0)
            case .toward(let offset): offset
            }
        }

        fileprivate var animation: Animation {
            if case .toward = self { .linear(duration: 0.09) } else { .timingCurve(0.3, 1.2, 0.5, 1, duration: 0.22) }
        }
    }

    struct Gesture: Equatable {
        enum Kind { case nod, shake }
        let kind: Kind
        /// Another one with another number is played again.
        let id: UUID
    }

    let look: Look
    var gaze = Gaze.ahead
    var gesture: Gesture?
    /// They blink twice, quickly, whenever this counts up: somebody asks, but nothing opens.
    var calls = 0
    let height: CGFloat

    @State private var blinks = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            pair
                .keyframeAnimator(initialValue: 1.0, trigger: blinks) { eyes, openness in
                    eyes.scaleEffect(y: openness)
                } keyframes: { _ in
                    LinearKeyframe(0.06, duration: 0.1)
                    LinearKeyframe(1, duration: 0.1)
                }
                .keyframeAnimator(initialValue: 1.0, trigger: reduceMotion ? 0 : calls) { eyes, openness in
                    eyes.scaleEffect(y: openness)
                } keyframes: { _ in
                    LinearKeyframe(0.06, duration: 0.09)
                    LinearKeyframe(1, duration: 0.09)
                    LinearKeyframe(1, duration: 0.09)
                    LinearKeyframe(0.06, duration: 0.09)
                    LinearKeyframe(1, duration: 0.12)
                }
            arcs(from: 9, bend: 8, color: .dim, isShown: look == .closed)
            arcs(from: 16, bend: -10, color: .white, isShown: look == .squinting)
        }
        .frame(width: Self.width(for: height), height: height)
        .modifier(Gesturing(gesture: reduceMotion ? nil : gesture, unit: unit))
        // Each pair on a clock of its own.
        .task(id: isOpen && !reduceMotion) {
            while isOpen, !reduceMotion {
                do { try await Task.sleep(for: .seconds(.random(in: 3...7))) } catch { return }
                blinks += 1
            }
        }
        .accessibilityHidden(true)
    }

    private var pair: some View {
        let opening: Animation = reduceMotion ? .easeOut(duration: 0.16) : .timingCurve(0.3, 1.7, 0.5, 1, duration: 0.3)
        return EyePair(openness: isOpen ? 1 : 0.08, scale: look == .waiting ? 1.12 : 1)
            .fill(.white)
            .animation(opening, value: look)
            .animation(.easeOut(duration: 0.18)) { $0.colorMultiply(look == .waiting ? .amber : .white) }
            .animation(.easeOut(duration: 0.12)) { $0.opacity(isOpen ? 1 : 0) }
            .animation(gaze.animation) { $0.offset(x: gaze.offset.dx * unit, y: gaze.offset.dy * unit) }
    }

    static func width(for height: CGFloat) -> CGFloat { height * EyePair.box.width / EyePair.box.height }

    private var isOpen: Bool { look == .open || look == .waiting }
    private var unit: CGFloat { height / EyePair.box.height }

    private func arcs(from: CGFloat, bend: CGFloat, color: Color, isShown: Bool) -> some View {
        EyeArcs(from: from, bend: bend)
            .stroke(color, style: StrokeStyle(lineWidth: 3.4 * unit, lineCap: .round))
            .animation(.easeOut(duration: 0.14)) { $0.opacity(isShown ? 1 : 0) }
    }
}

/// A nod after Allow, a shake of the head after Deny.
private struct Gesturing: ViewModifier {
    let gesture: Eyes.Gesture?
    let unit: CGFloat

    func body(content: Content) -> some View {
        // Keyframes take no conditions, so the direction that is not needed is as large as nothing.
        let shake: CGFloat = gesture?.kind == .shake ? unit : 0
        let nod: CGFloat = gesture?.kind == .nod ? unit : 0
        content.keyframeAnimator(initialValue: CGSize.zero, trigger: gesture) { eyes, offset in
            eyes.offset(offset)
        } keyframes: { _ in
            KeyframeTrack(\.width) {
                CubicKeyframe(-6 * shake, duration: 0.09)
                CubicKeyframe(6 * shake, duration: 0.12)
                CubicKeyframe(-3 * shake, duration: 0.11)
                CubicKeyframe(0, duration: 0.14)
            }
            KeyframeTrack(\.height) {
                CubicKeyframe(5 * nod, duration: 0.16)
                CubicKeyframe(-2 * nod, duration: 0.16)
                CubicKeyframe(0, duration: 0.14)
            }
        }
    }
}

extension Color {
    /// "Waiting for you" or "switched on", and nothing else.
    static let amber = Color(red: 1, green: 0xC6 / 255, blue: 0x3D / 255)
    static let dim = Color(white: 0xA6 / 255)
    static let fill = Color(white: 0x26 / 255)
    /// Danger, and nothing else.
    static let danger = Color(red: 1, green: 0x5B / 255, blue: 0x45 / 255)
    static let warning = Color(red: 1, green: 0xA2 / 255, blue: 0x94 / 255)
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
    /// - Parameter filled: how far it is filled from below, 0 to 1.
    static func image(filled: CGFloat) -> NSImage {
        let size = NSSize(width: 26, height: 17)
        let image = NSImage(size: size, flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let level = bounds.height * (1 - filled)
            let (above, below) = bounds.divided(atDistance: level, from: .minYEdge)
            context.saveGState()
            context.clip(to: above)
            drawOutline(in: context)
            context.restoreGState()
            context.clip(to: below)
            drawFilled(in: context)
            return true
        }
        image.isTemplate = true
        return image
    }

    private nonisolated static func drawOutline(in context: CGContext) {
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

    private nonisolated static func drawFilled(in context: CGContext) {
        context.addPath(CGPath(
            roundedRect: CGRect(x: 1, y: 1, width: 24, height: 15), cornerWidth: 5.2, cornerHeight: 5.2, transform: nil
        ))
        for x in [8.5, 17.5] {
            context.addEllipse(in: CGRect(x: x - 2.5, y: 8.5 - 4.4, width: 5, height: 8.8))
        }
        context.fillPath(using: .evenOdd)
    }
}
