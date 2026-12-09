@testable import AppBundle
import XCTest
import AppKit

final class WorkspaceWindowRevealTest: XCTestCase {
    /// iPhone Mirroring kept pulling its parked window 17 pt left and 46 pt up, back on screen;
    /// re-parking it on every refresh its move caused ran about 45 refreshes a second.
    func testAppThatKeepsUnparkingItsWindowGetsBoundedRetries() {
        let display = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        let requested = CGPoint(x: 1709, y: 1080)
        let pulledBack = CGRect(x: 1692, y: 1034, width: 476, height: 1044)
        var budget = FrameRecoveryBudget()
        let start = ContinuousClock.now
        func repark(_ parked: CGRect?, after seconds: Int = 0) -> Bool {
            workspaceShouldRepark(parked: parked, requested: requested, displays: [display], budget: &budget,
                                  now: start + .seconds(seconds))
        }
        XCTAssertTrue(repark(nil), "The first park is not counted")
        XCTAssertFalse(repark(CGRect(origin: requested, size: pulledBack.size)), "Parked where asked")
        XCTAssertEqual((0..<5).map { _ in repark(pulledBack) }, [true, true, true, false, false])
        XCTAssertTrue(repark(pulledBack, after: 11), "Tries renew after the budget window, bounding the fight")
    }

    func testWindowThatReappearedOnScreenIsNotConfirmedParked() {
        let parking = CGPoint(x: 1709, y: 1111)
        let display = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        func acceptable(_ x: CGFloat, _ y: CGFloat) -> Bool {
            workspaceParkingFrameIsAcceptable(CGRect(x: x, y: y, width: 1659, height: 1074),
                requested: parking, displays: [display])
        }
        XCTAssertTrue(acceptable(1709, 1111))
        XCTAssertTrue(acceptable(1709, 1080), "Native titlebar clamping must not start a parking retry loop")
        XCTAssertFalse(acceptable(48, 43),
                       "Safari must be parked again even if its old hidden flag is still set")
        XCTAssertFalse(acceptable(1709, 43), "A window moving far up the edge must still be repaired")
        XCTAssertFalse(acceptable(1678, 1080), "A visible 32-by-32 corner is not the one-point parking strip")
    }

    func testParkingClampMustRemainHiddenOnEveryDisplay() {
        let observed = CGRect(x: 1709, y: 1080, width: 1659, height: 1074)
        let main = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        let right = CGRect(x: 1710, y: 0, width: 1920, height: 1112)
        XCTAssertFalse(workspaceParkingFrameIsAcceptable(observed, requested: CGPoint(x: 1709, y: 1111), displays: [main, right]))
        let left = CGRect(x: -1920, y: -200, width: 1920, height: 1112)
        XCTAssertTrue(workspaceParkingFrameIsAcceptable(CGRect(x: -2619, y: 880, width: 700, height: 500),
            requested: CGPoint(x: -2619, y: 911), displays: [left, main]))
    }

    func testInvalidOrUnknownParkingGeometryIsNeverAccepted() {
        let display = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        let parking = CGPoint(x: 1709, y: 1111)
        for rect in [CGRect.zero, CGRect(x: CGFloat.nan, y: 1080, width: 800, height: 600),
                     CGRect(x: 1709, y: 1080, width: CGFloat.infinity, height: 600)] {
            XCTAssertFalse(workspaceParkingFrameIsAcceptable(rect, requested: parking, displays: [display]))
        }
        XCTAssertFalse(workspaceParkingFrameIsAcceptable(CGRect(x: 1709, y: 1080, width: 800, height: 600),
            requested: parking, displays: []))
    }

    func testOnlyKnownOffscreenParkingCornersAreAccepted() {
        let display = CGRect(x: -1200, y: 0, width: 1200, height: 900)
        let visible = CGRect(x: -1200, y: 24, width: 1200, height: 876)
        for corner in [OptimalHideCorner.bottomLeftCorner, .bottomRightCorner] {
            let origin = workspaceParkingPoint(corner: corner, visibleRect: visible,
                                               windowSize: CGSize(width: 800, height: 600), zeroOffset: false)
            XCTAssertTrue(isKnownWorkspaceParkingFrame(CGRect(origin: origin, size: CGSize(width: 800, height: 600)),
                visibleRects: [visible], displays: [display], zeroOffset: false))
        }
        XCTAssertFalse(isKnownWorkspaceParkingFrame(CGRect(x: -500, y: 100, width: 800, height: 600),
            visibleRects: [visible], displays: [display], zeroOffset: false), "A visible window is left for manual recovery")
        XCTAssertFalse(isKnownWorkspaceParkingFrame(CGRect(x: -4000, y: 100, width: 800, height: 600),
            visibleRects: [visible], displays: [display], zeroOffset: false), "Unknown offscreen geometry is not guessed")
    }

    func testFailureKeepsWindowParkedForRetry() {
        var state = WorkspaceWindowRevealState()
        state.park()
        let first = state.begin()
        XCTAssertEqual(state.phase, .restoring)
        XCTAssertFalse(state.finish(first, succeeded: false))
        XCTAssertEqual(state.phase, .parked)
        let retry = state.begin()
        XCTAssertTrue(state.finish(retry, succeeded: true))
        XCTAssertEqual(state.phase, .visible)
    }

    func testOutgoingTransitionInvalidatesAnOlderReveal() {
        var state = WorkspaceWindowRevealState()
        state.park()
        let old = state.begin()
        state.park()
        XCTAssertFalse(state.finish(old, succeeded: true))
        XCTAssertEqual(state.phase, .parked)
    }

    func testOldCompletionCannotPublishOrCancelANewerRestore() {
        var state = WorkspaceWindowRevealState()
        state.park()
        let old = state.begin()
        let current = state.begin()
        XCTAssertFalse(state.finish(old, succeeded: true))
        XCTAssertFalse(state.finish(old, succeeded: false))
        XCTAssertEqual(state.phase, .restoring)
        XCTAssertTrue(state.finish(current, succeeded: true))
        XCTAssertFalse(state.finish(current, succeeded: false))
        XCTAssertEqual(state.phase, .visible)
    }
}
