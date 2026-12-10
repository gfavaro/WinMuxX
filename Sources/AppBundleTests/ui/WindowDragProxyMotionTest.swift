@testable import AppBundle
import CoreGraphics
import XCTest

final class WindowDragProxyMotionTest: XCTestCase {
    func testProxyFollowTrailsFastMovementWithoutOvershoot() {
        let current = CGPoint(x: 0, y: 0)
        let target = CGPoint(x: 120, y: -60)
        let next = windowDragCursorProxySmoothedOrigin(
            currentOrigin: current,
            targetOrigin: target,
            deltaTime: 1.0 / 60.0,
        )
        XCTAssertGreaterThan(next.x, 0)
        XCTAssertLessThan(next.x, target.x)
        XCTAssertLessThan(next.y, 0)
        XCTAssertGreaterThan(next.y, target.y)
    }

    func testProxyFollowConvergesAndSnapsAtRest() {
        var origin = CGPoint(x: 0, y: 0)
        let target = CGPoint(x: 100, y: 40)
        for _ in 0..<240 {
            origin = windowDragCursorProxySmoothedOrigin(
                currentOrigin: origin,
                targetOrigin: target,
                deltaTime: 1.0 / 60.0,
            )
        }
        XCTAssertEqual(origin.x, target.x, accuracy: 0.01)
        XCTAssertEqual(origin.y, target.y, accuracy: 0.01)
        XCTAssertEqual(
            windowDragCursorProxySmoothedOrigin(currentOrigin: origin, targetOrigin: target, deltaTime: 0),
            target,
        )
    }
}
