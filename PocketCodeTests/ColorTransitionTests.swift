import CoreGraphics
import UIKit
import XCTest
@testable import PocketCode

/// The geometry behind the colour change circle.
final class ColorTransitionTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 400, height: 800)

    func testCircleFromACornerReachesTheOppositeCorner() {
        let radius = ColorTransition.coverRadius(from: .zero, in: screen)
        XCTAssertEqual(radius, hypot(400, 800), accuracy: 0.001)
    }

    func testCircleFromTheCentreReachesEveryCorner() {
        let radius = ColorTransition.coverRadius(from: CGPoint(x: 200, y: 400), in: screen)
        XCTAssertEqual(radius, hypot(200, 400), accuracy: 0.001)
    }

    func testCircleFromAnySwatchCoversTheWholeScreen() {
        for x in stride(from: 0.0, through: 400.0, by: 50) {
            for y in stride(from: 0.0, through: 800.0, by: 100) {
                let point = CGPoint(x: x, y: y)
                let radius = ColorTransition.coverRadius(from: point, in: screen)
                for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 400, y: 0), CGPoint(x: 0, y: 800), CGPoint(x: 400, y: 800)] {
                    XCTAssertGreaterThanOrEqual(radius + 0.001, hypot(corner.x - x, corner.y - y))
                }
            }
        }
    }

    func testOriginStaysOnScreen() {
        XCTAssertEqual(ColorTransition.origin(CGPoint(x: -30, y: 900), in: screen), CGPoint(x: 0, y: 800))
        XCTAssertEqual(ColorTransition.origin(CGPoint(x: 120, y: 340), in: screen), CGPoint(x: 120, y: 340))
        XCTAssertEqual(ColorTransition.origin(nil, in: screen), CGPoint(x: 200, y: 400))
        XCTAssertEqual(ColorTransition.origin(CGPoint(x: CGFloat.nan, y: 1), in: screen), CGPoint(x: 200, y: 400))
    }

    func testThemeSegmentsStartAtTheirOwnCentre() {
        let picker = CGRect(x: 20, y: 300, width: 360, height: 32)
        XCTAssertEqual(ColorTransition.segmentCenter(in: picker, index: 0, count: 3), CGPoint(x: 80, y: 316))
        XCTAssertEqual(ColorTransition.segmentCenter(in: picker, index: 1, count: 3), CGPoint(x: 200, y: 316))
        XCTAssertEqual(ColorTransition.segmentCenter(in: picker, index: 2, count: 3), CGPoint(x: 320, y: 316))
        XCTAssertEqual(ColorTransition.segmentCenter(in: picker, index: 5, count: 3), CGPoint(x: 200, y: 316))
        XCTAssertNil(ColorTransition.segmentCenter(in: nil, index: 0, count: 3))
    }

    func testMaskKeepsTheSameShapeSoTheHoleCanGrow() {
        // Core Animation only morphs paths with the same elements: a hole of any size must match.
        let small = ColorTransition.holePath(screen, center: CGPoint(x: 10, y: 10), radius: 0.5)
        let large = ColorTransition.holePath(screen, center: CGPoint(x: 10, y: 10), radius: 900)
        XCTAssertEqual(elements(small), elements(large))
        XCTAssertTrue(large.contains(CGPoint(x: 390, y: 790), using: .evenOdd) == false)
        XCTAssertTrue(small.contains(CGPoint(x: 390, y: 790), using: .evenOdd))
        XCTAssertFalse(small.contains(CGPoint(x: 10, y: 10), using: .evenOdd))
    }

    private func elements(_ path: CGPath) -> [Int32] {
        var kinds: [Int32] = []
        path.applyWithBlock { kinds.append($0.pointee.type.rawValue) }
        return kinds
    }

    func testEasedTimeFollowsTheRevealCurve() {
        XCTAssertEqual(ColorTransition.easedTime(forProgress: 0), 0, accuracy: 0.001)
        XCTAssertEqual(ColorTransition.easedTime(forProgress: 1), 1, accuracy: 0.001)
        // The circle starts briskly: half the radius is covered well before half the time.
        let half = ColorTransition.easedTime(forProgress: 0.5)
        XCTAssertLessThan(half, 0.5)
        XCTAssertGreaterThan(half, 0)
        var last = 0.0
        for step in 1...20 {
            let time = ColorTransition.easedTime(forProgress: CGFloat(step) / 20)
            XCTAssertGreaterThanOrEqual(time, last)
            last = time
        }
    }

    @MainActor
    func testGlassVeilStaysUntilTheLastQuickSwitchIsDone() {
        let veil = GlassVeil()
        XCTAssertEqual(veil.opacity, 0)
        veil.hold()
        veil.hold()
        XCTAssertEqual(veil.opacity, 1)
        veil.release()
        XCTAssertEqual(veil.opacity, 1, "the second switch is still playing")
        veil.release()
        XCTAssertEqual(veil.opacity, 0)
        veil.release()
        XCTAssertEqual(veil.opacity, 0, "an extra release does nothing")
        veil.hold()
        XCTAssertEqual(veil.opacity, 1, "an extra release does not cancel the next hold")
    }
}
