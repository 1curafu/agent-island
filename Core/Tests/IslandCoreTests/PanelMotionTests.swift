import CoreGraphics
import Foundation
import IslandCore
import Testing

struct PanelMotionTests {
    private typealias Target = PanelMotion.Target

    private static func hidden(notch: Bool = true) -> Target {
        notch
            ? Target(size: CGSize(width: 220, height: 38), eyes: EyesPlace(x: 95, y: 11, height: 16), stripHeight: 38, notchWidth: 220, isOpen: false)
            : Target(size: CGSize(width: 92, height: 34), eyes: EyesPlace(x: 18, y: 10, height: 14), stripHeight: 34, notchWidth: nil, isOpen: false)
    }

    private static func open(height: Double = 200, notch: Bool = true) -> Target {
        Target(
            size: CGSize(width: 480, height: height), eyes: EyesPlace(x: 27, y: 58, height: 22), stripHeight: notch ? 38 : 34,
            notchWidth: notch ? 220 : nil, isOpen: true
        )
    }

    /// Every frame of a movement, at 120 frames a second.
    private func frames(_ motion: inout PanelMotion, seconds: Double) -> [PanelMotion] {
        (0..<Int(seconds * 120)).map { _ in
            motion.advance(by: 1.0 / 120)
            return motion
        }
    }

    @Test func `it starts where it is told, at rest`() {
        let motion = PanelMotion(at: Self.hidden())
        #expect(motion.isSettled)
        #expect(motion.size == CGSize(width: 220, height: 38))
        #expect(motion.eyes == EyesPlace(x: 95, y: 11, height: 16))
        #expect(motion.wing == 0)
        #expect(motion.eyeStretch == 0)
    }

    @Test(arguments: [true, false])
    func `it arrives exactly, and rests there`(notch: Bool) {
        var motion = PanelMotion(at: Self.hidden(notch: notch))
        for target in [Self.open(height: 300, notch: notch), Self.open(height: 172, notch: notch), Self.hidden(notch: notch)] {
            motion.target = target
            #expect(!motion.isSettled)
            _ = frames(&motion, seconds: 1.5)
            #expect(motion.isSettled)
            #expect(motion.size == target.size)
            #expect(motion.eyes == target.eyes)
            #expect(motion.wing == 0)
            #expect(motion.eyeStretch == 0)
        }
    }

    @Test func `opening takes less than half a second to the eye and closing never swings back`() {
        var motion = PanelMotion(at: Self.hidden())
        motion.target = Self.open(height: 300)
        let opening = frames(&motion, seconds: 1.5)
        #expect(abs(opening[Int(0.4 * 120)].size.height - 300) < 6)
        let highest = opening.map(\.size.height).max() ?? 0
        #expect(highest > 300 && highest < 306, "a slight swing: \(highest)")

        motion.target = Self.hidden()
        let closing = frames(&motion, seconds: 1.5)
        #expect(closing.allSatisfy { $0.size.height >= 38 && $0.size.width >= 220 }, "smaller than the notch, it would not cover it")
    }

    @Test func `the wing opens while the edge moves and stays within its limits`() {
        var motion = PanelMotion(at: Self.hidden())
        motion.target = Self.open(height: 640)
        let opening = frames(&motion, seconds: 1.5).map(\.wing)
        #expect(opening.max() == 20)
        #expect(opening.allSatisfy { (-8...20).contains($0) })
        motion.target = Self.hidden()
        let closing = frames(&motion, seconds: 1.5).map(\.wing)
        #expect(closing.min() == -8)
        #expect(closing.allSatisfy { (-8...20).contains($0) })

        motion = PanelMotion(at: Self.hidden())
        motion.target = Self.open(height: 80)
        let small = frames(&motion, seconds: 1.5).map(\.wing).max() ?? 0
        #expect(small > 2 && small < 10, "a short way is a small wing: \(small)")
    }

    @Test func `the eyes stretch along their way, by a seventh at most`() {
        var motion = PanelMotion(at: Self.hidden())
        motion.target = Self.open(height: 640)
        let stretch = frames(&motion, seconds: 1.5).map(\.eyeStretch)
        #expect(stretch.allSatisfy { abs($0) <= 0.14 })
        #expect((stretch.max() ?? 0) > 0.1)
    }

    @Test func `a new target halfway goes on from there, without a jump or a jolt`() {
        var motion = PanelMotion(at: Self.hidden())
        motion.target = Self.open(height: 400)
        _ = frames(&motion, seconds: 0.1)
        let before = motion
        motion.target = Self.hidden()
        #expect(motion.size == before.size)
        #expect(motion.eyes == before.eyes)
        #expect(motion.wing == before.wing)
        #expect(motion.eyeStretch == before.eyeStretch)
        motion.advance(by: 0.001)
        #expect(motion.size.height > before.size.height, "it was still growing")
    }

    @Test func `it does not depend on the display's rate`() {
        var slow = PanelMotion(at: Self.hidden())
        slow.target = Self.open()
        var fast = slow
        for _ in 0..<12 { slow.advance(by: 1.0 / 60) }
        for _ in 0..<48 { fast.advance(by: 1.0 / 240) }
        #expect(abs(slow.size.height - fast.size.height) < 0.01)
        #expect(abs(slow.size.width - fast.size.width) < 0.01)
        #expect(abs(slow.eyes.y - fast.eyes.y) < 0.01)
        #expect(abs(slow.wing - fast.wing) < 0.01)
    }

    @Test func `after a long pause it is simply there`() {
        var motion = PanelMotion(at: Self.hidden())
        motion.target = Self.open()
        motion.advance(by: 2)
        #expect(motion.isSettled)
        #expect(motion.size == Self.open().size)
    }

    @Test(arguments: [0, -1, .nan, .infinity])
    func `a time that makes no sense changes nothing`(seconds: Double) {
        var motion = PanelMotion(at: Self.hidden())
        motion.target = Self.open()
        motion.advance(by: 0.05)
        let before = motion
        motion.advance(by: seconds)
        #expect(motion == before)
    }

    // MARK: The outline

    private func points(of path: CGPath) -> [CGPoint] {
        var points: [CGPoint] = []
        path.applyWithBlock { element in
            let count = switch element.pointee.type {
            case .moveToPoint, .addLineToPoint: 1
            case .addQuadCurveToPoint: 2
            case .addCurveToPoint: 3
            default: 0
            }
            points += (0..<count).map { element.pointee.points[$0] }
        }
        return points
    }

    @Test(arguments: [true, false])
    func `at rest the outline is as large as the panel, with a straight lower edge`(notch: Bool) {
        for target in [Self.hidden(notch: notch), Self.open(notch: notch), Self.open(height: 640, notch: notch)] {
            let path = PanelMotion(at: target).outline(flared: false)
            let box = CGRect(x: -target.size.width / 2, y: 0, width: target.size.width, height: target.size.height)
            #expect(path.boundingBoxOfPath == box)
            #expect(path.contains(CGPoint(x: 0, y: target.size.height - 0.5)))
            #expect(!path.contains(CGPoint(x: box.minX + 1, y: box.maxY - 1)), "the lower corners are round")
            #expect(path.contains(CGPoint(x: box.minX + 1, y: 1)) == notch, "the upper ones only without a notch")
        }
    }

    @Test func `the open panel flows into the edge of the screen, the hidden one is exactly the notch`() {
        func width(_ target: Target) -> Double { PanelMotion(at: target).outline(flared: true).boundingBoxOfPath.width }
        // The box of a curve is worked out and not read off.
        #expect(abs(width(Self.open()) - (480 + 24)) < 0.001, "\(width(Self.open()))")
        #expect(width(Self.hidden()) == 220)
        #expect(width(Self.open(notch: false)) == 480)
    }

    @Test func `while it opens, the lower edge has four hollows`() {
        var motion = PanelMotion(at: Self.hidden())
        motion.target = Self.open(height: 400)
        _ = frames(&motion, seconds: 0.1)
        let (path, size, wing) = (motion.outline(flared: false), motion.size, motion.wing)
        #expect(wing > 10)
        let radius = 12 + 22 * min(1, (size.height - 38) / 130)
        let hollow = (size.width - 2 * radius) / 4
        for i in 0..<4 {
            let middle = -size.width / 2 + radius + (Double(i) + 0.5) * hollow
            #expect(path.contains(CGPoint(x: middle, y: size.height - wing - 1)))
            #expect(!path.contains(CGPoint(x: middle, y: size.height - wing + 1)))
        }
        for i in 1..<4 {
            #expect(path.contains(CGPoint(x: -size.width / 2 + radius + Double(i) * hollow, y: size.height - 1)), "a point between two hollows")
        }
    }

    @Test(arguments: [true, false])
    func `a small shape has a small wing and no teeth`(notch: Bool) {
        var motion = PanelMotion(at: Self.hidden(notch: notch))
        var movement: [PanelMotion] = []
        for target in [Self.open(height: 640, notch: notch), Self.hidden(notch: notch)] {
            motion.target = target
            movement += frames(&motion, seconds: 1.5)
        }
        for frame in movement {
            let xs = points(of: frame.outline(flared: false)).filter { $0.y == frame.size.height }.map(\.x).sorted()
            // Between the two lower corners are four hollows.
            let hollow = ((xs.last ?? 0) - (xs.first ?? 0) - 2 * frame.cornerRadius) / 4
            #expect(abs(frame.wing) <= 0.4 * hollow + 0.001, "\(frame.wing) deep, \(hollow) wide")
        }
    }

    @Test(arguments: [CGSize.zero, CGSize(width: 1, height: 1), CGSize(width: 480, height: 0), CGSize(width: 0, height: 480), CGSize(width: -5, height: -5), CGSize(width: 5000, height: 20000)])
    func `no size breaks the outline`(size: CGSize) {
        for notchWidth in [220, nil] as [Double?] {
            var motion = PanelMotion(at: Self.hidden(notch: notchWidth != nil))
            motion.target = Target(size: size, eyes: EyesPlace(x: 0, y: 0, height: 0), stripHeight: 38, notchWidth: notchWidth, isOpen: true)
            for frame in [motion] + frames(&motion, seconds: 1.5) {
                for flared in [true, false] {
                    #expect(points(of: frame.outline(flared: flared)).allSatisfy { $0.x.isFinite && $0.y.isFinite })
                }
            }
            #expect(motion.isSettled)
        }
    }
}
