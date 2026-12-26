import CoreGraphics
import Foundation

/// Where the eyes are: their upper left corner in the panel, and how high they are.
public struct EyesPlace: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var height: Double

    public init(x: Double, y: Double, height: Double) {
        self.x = x
        self.y = y
        self.height = height
    }
}

/// The panel's shape on its way from one size to another.
///
/// These are our own springs and not SwiftUI's because the wing needs the speed of the edge, which SwiftUI
/// does not tell. Each step is the exact solution of the spring, so any display rate and any pause give the
/// same movement.
public struct PanelMotion: Sendable, Equatable {
    public struct Target: Sendable, Equatable {
        public var size: CGSize
        public var eyes: EyesPlace
        /// The height at which the panel is only a strip. From there on its corners grow rounder.
        public var stripHeight: Double
        /// `nil` on a screen without a camera.
        public var notchWidth: Double?
        public var isOpen: Bool

        public init(size: CGSize, eyes: EyesPlace, stripHeight: Double, notchWidth: Double?, isOpen: Bool) {
            self.size = size
            self.eyes = eyes
            self.stripHeight = stripHeight
            self.notchWidth = notchWidth
            self.isOpen = isOpen
        }
    }

    /// May change at any moment; the movement goes on from where it is.
    public var target: Target

    /// How wide each of the four hollows between the lower corners is.
    private var hollow: Double { (max(0, width.value) - 2 * cornerRadius) / 4 }

    private var width: Spring
    private var height: Spring
    private var eyesX: Spring
    private var eyesY: Spring
    private var eyesHeight: Spring

    /// At rest.
    public init(at target: Target) {
        self.target = target
        width = Spring(value: target.size.width)
        height = Spring(value: target.size.height)
        eyesX = Spring(value: target.eyes.x)
        eyesY = Spring(value: target.eyes.y)
        eyesHeight = Spring(value: target.eyes.height)
    }

    public var size: CGSize { CGSize(width: width.value, height: height.value) }
    public var eyes: EyesPlace { EyesPlace(x: eyesX.value, y: eyesY.value, height: eyesHeight.value) }
    /// How much longer the eyes are along their way down, and narrower across it: −0.14 to 0.14.
    public var eyeStretch: Double { (eyesY.velocity / 1800).clamped(to: -0.14...0.14) }
    /// How deep the hollows of the lower edge are. Negative while it closes: then they bulge.
    public var wing: Double {
        // On a narrow shape deep hollows would look like teeth.
        let limit = 0.4 * hollow
        return (height.velocity * 0.014).clamped(to: -min(8, limit)...min(20, limit))
    }
    /// From 0 for a strip to 1 for an open panel.
    public var openness: Double { ((height.value - target.stripHeight) / 130).clamped(to: 0...1) }
    public var cornerRadius: Double {
        let radius = target.notchWidth == nil ? 17 + 15 * openness : 12 + 22 * openness
        return min(radius, max(0, height.value / 2), max(0, width.value / 2))
    }
    public var isSettled: Bool { self == PanelMotion(at: target) }

    public mutating func advance(by seconds: Double) {
        guard seconds > 0, seconds.isFinite else { return }
        let (response, damping) = target.isOpen ? (0.4, 0.84) : (0.32, 1)
        width.advance(to: target.size.width, response: response, damping: damping, by: seconds)
        height.advance(to: target.size.height, response: response, damping: damping, by: seconds)
        // A little looser than the panel, so that they seem to fly.
        eyesX.advance(to: target.eyes.x, response: 0.46, damping: 0.8, by: seconds)
        eyesY.advance(to: target.eyes.y, response: 0.46, damping: 0.74, by: seconds)
        eyesHeight.advance(to: target.eyes.height, response: 0.4, damping: 0.9, by: seconds)

        let isNear = width.isNear(target.size.width) && height.isNear(target.size.height)
            && eyesX.isNear(target.eyes.x) && eyesY.isNear(target.eyes.y) && eyesHeight.isNear(target.eyes.height)
        if isNear { self = PanelMotion(at: target) }
    }

    /// The panel's edge, from the middle of its upper edge, y down.
    /// - Parameter flared: whether it widens into the edge of the screen. What is drawn in the panel ends without that.
    public func outline(flared: Bool) -> CGPath {
        let (width, height) = (max(0, size.width), max(0, size.height))
        let radius = cornerRadius
        let (left, right) = (-width / 2, width / 2)
        let path = CGMutablePath()
        if let notchWidth = target.notchWidth {
            // Hidden, the panel is exactly the notch, so there is nothing to widen yet.
            let flare = flared ? min(6 + 6 * openness, max(0, (width - notchWidth) / 2), height / 2) : 0
            path.move(to: CGPoint(x: left, y: height - radius))
            path.addLine(to: CGPoint(x: left, y: flare))
            path.addQuadCurve(to: CGPoint(x: left - flare, y: 0), control: CGPoint(x: left, y: 0))
            path.addLine(to: CGPoint(x: right + flare, y: 0))
            path.addQuadCurve(to: CGPoint(x: right, y: flare), control: CGPoint(x: right, y: 0))
        } else {
            path.move(to: CGPoint(x: left, y: height - radius))
            path.addLine(to: CGPoint(x: left, y: radius))
            path.addQuadCurve(to: CGPoint(x: left + radius, y: 0), control: CGPoint(x: left, y: 0))
            path.addLine(to: CGPoint(x: right - radius, y: 0))
            path.addQuadCurve(to: CGPoint(x: right, y: radius), control: CGPoint(x: right, y: 0))
        }
        path.addLine(to: CGPoint(x: right, y: height - radius))
        path.addQuadCurve(to: CGPoint(x: right - radius, y: height), control: CGPoint(x: right, y: height))
        for i in 0..<4 {
            let start = right - radius - Double(i) * hollow
            // A curve reaches only half as far as its control point.
            path.addQuadCurve(to: CGPoint(x: start - hollow, y: height), control: CGPoint(x: start - hollow / 2, y: height - 2 * wing))
        }
        path.addQuadCurve(to: CGPoint(x: left, y: height - radius), control: CGPoint(x: left, y: height))
        path.closeSubpath()
        return path
    }
}

private struct Spring: Sendable, Equatable {
    var value: Double
    var velocity = 0.0

    /// - Parameters:
    ///   - response: how long one swing would take without damping.
    ///   - damping: 1 arrives without swinging over; less swings.
    mutating func advance(to target: Double, response: Double, damping: Double, by time: Double) {
        let frequency = 2 * .pi / response
        let decay = exp(-damping * frequency * time)
        let offset = value - target
        if damping < 1 {
            let swing = frequency * (1 - damping * damping).squareRoot()
            let other = (velocity + damping * frequency * offset) / swing
            let (sine, cosine) = (sin(swing * time), cos(swing * time))
            value = target + decay * (offset * cosine + other * sine)
            velocity = decay * ((other * swing - damping * frequency * offset) * cosine
                - (offset * swing + damping * frequency * other) * sine)
        } else {
            let other = velocity + frequency * offset
            value = target + decay * (offset + other * time)
            velocity = decay * (other - frequency * (offset + other * time))
        }
    }

    /// Too little left to see.
    func isNear(_ target: Double) -> Bool { abs(value - target) < 0.15 && abs(velocity) < 3 }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}
