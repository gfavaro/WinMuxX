@testable import AppBundle
import AppKit
import XCTest

final class WindowMotionTest: XCTestCase {
    func testWorkspaceRevealSnapsOnceAndAllowsLaterLayoutAnimation() {
        var policy = WindowMotionDisplayPolicy()
        policy.snapOnNextLayout(42)
        XCTAssertTrue(policy.shouldSnap(42), "Restoration must not animate from the parking corner")
        XCTAssertFalse(policy.shouldSnap(42), "Later layout changes should animate normally")
        policy.snapOnNextLayout(42)
        policy.forget(42)
        XCTAssertFalse(policy.shouldSnap(42), "A closed window must not leave motion state behind")
    }
    func testOddColumnsHaveStableNativeEdgesOnNegativeOriginMonitor() {
        for count in [3, 5, 7] {
            let origin: CGFloat = -908
            let width: CGFloat = 3391
            let frames = (0..<count).map { index in
                windowMotionNativeTarget(CGRect(x: origin + CGFloat(index) * width / CGFloat(count),
                    y: -1440, width: width / CGFloat(count), height: 1399))
            }
            XCTAssertEqual(frames.first?.minX, origin)
            XCTAssertEqual(frames.last?.maxX, origin + width)
            for index in 1..<count { XCTAssertEqual(frames[index - 1].maxX, frames[index].minX) }
            for frame in frames {
                XCTAssertEqual(windowMotionNativeTarget(frame), frame)
                XCTAssertEqual(frame.origin.x, frame.origin.x.rounded())
                XCTAssertEqual(frame.width, frame.width.rounded())
            }
        }
    }
    func testRefreshClockUsesDisplayCadenceAndCapsStalls() {
        XCTAssertEqual(windowMotionFrameDelta(previous: nil, current: 10, fallback: 1.0 / 120), 1.0 / 120)
        XCTAssertEqual(windowMotionFrameDelta(previous: 10, current: 10 + 1.0 / 60, fallback: 0), 1.0 / 60, accuracy: 0.000001)
        XCTAssertEqual(windowMotionFrameDelta(previous: 10, current: 12, fallback: 0), 1.0 / 30)
        XCTAssertEqual(windowMotionFrameDelta(previous: 10, current: 9, fallback: 0), 0)
    }
    func testCrossDisplayMotionDepartsFromNativeFrameAndGoesDirectlyToTile() throws {
        let native = CGRect(x: 300, y: 100, width: 800, height: 600)
        let target = CGRect(x: -1900, y: -1050, width: 900, height: 900)
        let start = try XCTUnwrap(windowMotionDeparture(inFlight: nil, nativeFrame: native, cachedFrame: .zero))
        let motion = WindowMotionFrame(start: start, target: target)
        XCTAssertEqual(motion.frame(progress: 0), native)
        XCTAssertEqual(motion.frame(progress: 1), target)
        // The time-based spring still covers most of the distance by halfway
        // through its distance-aware budget, without overshoot.
        let baseline = 0.15
        let duration = windowMotionDuration(baseline: baseline, from: native, to: target)
        let halfway = motion.frame(elapsed: duration / 2, baselineDuration: baseline)
        XCTAssertGreaterThan(duration, baseline)
        XCTAssertLessThan(abs(halfway.minX - target.minX), abs(native.minX - target.minX) / 2)
        XCTAssertLessThan(abs(halfway.minY - target.minY), abs(native.minY - target.minY) / 2)
    }

    func testRetargetUsesInFlightPositionAndMissingNativeFrameUsesCache() {
        let inFlight = CGRect(x: -100, y: 80, width: 700, height: 500)
        let native = CGRect(x: 300, y: 100, width: 800, height: 600)
        XCTAssertEqual(windowMotionDeparture(inFlight: inFlight, nativeFrame: native, cachedFrame: .zero), inFlight)
        XCTAssertEqual(windowMotionDeparture(inFlight: nil, nativeFrame: nil, cachedFrame: native), native)
        XCTAssertNil(windowMotionDeparture(inFlight: nil, nativeFrame: nil, cachedFrame: nil))
    }

    func testDisplayChangesSnapVisibleAndHiddenWindowsOnce() {
        var policy = WindowMotionDisplayPolicy()
        policy.screensChanged(windowIds: [1, 2])
        XCTAssertTrue(policy.shouldSnap(1))
        XCTAssertTrue(policy.shouldSnap(1), "Transient layouts must not consume the settled snap")
        policy.screensSettled()
        XCTAssertTrue(policy.shouldSnap(1))
        XCTAssertFalse(policy.shouldSnap(1))
        XCTAssertTrue(policy.shouldSnap(2), "Hidden windows snap on their later visit")
        XCTAssertFalse(policy.shouldSnap(2))
        XCTAssertFalse(policy.shouldSnap(3), "New windows can animate normally")
    }

    func testRepeatedDisplayChangesRetainHiddenWindowsAndForgetClosedIds() {
        var policy = WindowMotionDisplayPolicy()
        policy.screensChanged(windowIds: [1, 2])
        policy.screensSettled()
        _ = policy.shouldSnap(1)
        policy.forget(2)
        policy.screensChanged(windowIds: [1, 3])
        policy.screensSettled()
        XCTAssertTrue(policy.shouldSnap(1))
        XCTAssertFalse(policy.shouldSnap(2), "A reused closed ID has no pending motion state")
        XCTAssertTrue(policy.shouldSnap(3))
    }

    func testGlideFinishesByRemainingDistanceNotNominalDuration() {
        let start = CGRect(x: 0, y: 0, width: 800, height: 600)
        let target = CGRect(x: 1200, y: 700, width: 900, height: 900)
        let motion = WindowMotionFrame(start: start, target: target)
        let baseline = 0.15
        let duration = windowMotionDuration(baseline: baseline, from: start, to: target)
        let atNominalEnd = motion.frame(elapsed: duration, baselineDuration: baseline)

        // The old behavior hard-finished on elapsed time alone. The spring
        // must instead be judged by remaining distance: at the nominal end
        // it is within a few pixels, and it truly settles shortly after.
        let remainingAtNominalEnd = abs(atNominalEnd.minX - target.minX)
        XCTAssertLessThan(remainingAtNominalEnd, 24)
        XCTAssertGreaterThan(remainingAtNominalEnd, 0)
        let settled = motion.frame(elapsed: duration * 2.5, baselineDuration: baseline)
        XCTAssertTrue(windowMotionFrameIsSettled(
            rawFrame: settled,
            target: target,
            elapsed: duration * 2.5,
            duration: duration,
        ))
        // Before the nominal duration the glide never reports settled.
        XCTAssertFalse(windowMotionFrameIsSettled(
            rawFrame: target,
            target: target,
            elapsed: duration / 2,
            duration: duration,
        ))
    }

    func testLongMovesGainTimeButShortMovesStayNearBaseline() {
        let shortStart = CGRect(x: 0, y: 0, width: 400, height: 300)
        let shortTarget = CGRect(x: 60, y: 40, width: 400, height: 300)
        XCTAssertEqual(
            windowMotionDuration(baseline: 0.15, from: shortStart, to: shortTarget),
            0.15,
            accuracy: 0.000001,
        )

        let longTarget = CGRect(x: 2200, y: 1150, width: 900, height: 900)
        let longDuration = windowMotionDuration(baseline: 0.15, from: shortStart, to: longTarget)
        XCTAssertGreaterThan(longDuration, 0.28)
        XCTAssertLessThan(longDuration, 0.42)
        XCTAssertEqual(windowMotionDuration(baseline: 0, from: shortStart, to: longTarget), 0)
    }

    func testInterpolationAndExactLanding() {
        let start = CGRect(x: 10, y: 20, width: 100, height: 200)
        let target = CGRect(x: 50, y: 80, width: 300, height: 400)
        let motion = WindowMotionFrame(start: start, target: target)
        XCTAssertEqual(motion.frame(progress: -1), start)
        XCTAssertEqual(windowMotionEasedProgress(-0.25), 0)
        XCTAssertEqual(windowMotionEasedProgress(0), 0)
        XCTAssertEqual(windowMotionEasedProgress(1), 1)
        XCTAssertEqual(windowMotionEasedProgress(1.25), 1)
        XCTAssertEqual(motion.frame(progress: 2), target)
        let previous = (0...20).map { windowMotionEasedProgress(Double($0) / 20) }
        XCTAssertTrue(zip(previous, previous.dropFirst()).allSatisfy { $0 <= $1 })

        // The live spring starts at rest, accelerates, and never overshoots.
        let springValues = (0...40).map { windowMotionSpringProgress(elapsed: Double($0) * 0.025, rate: 20) }
        XCTAssertEqual(springValues.first, 0)
        XCTAssertTrue(zip(springValues, springValues.dropFirst()).allSatisfy { $0 <= $1 && $1 <= 1 })
        XCTAssertGreaterThan(windowMotionSpringProgress(elapsed: 0.15 * 0.5, rate: windowMotionSpringRate(baselineDuration: 0.15)), 0.35)
    }
}
