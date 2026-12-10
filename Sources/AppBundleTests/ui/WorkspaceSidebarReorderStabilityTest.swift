@testable import AppBundle
import XCTest

final class WorkspaceSidebarReorderStabilityTest: XCTestCase {
    private func preview(placeAfter: Bool) -> WorkspaceSidebarReorderPreview {
        WorkspaceSidebarReorderPreview(
            workspaceName: "source",
            targetWorkspaceName: "target",
            placeAfter: placeAfter,
        )
    }

    func testPointerNearCenterKeepsPreviousPlacement() {
        let center: CGFloat = 200
        let before = preview(placeAfter: false)
        let after = preview(placeAfter: true)

        XCTAssertFalse(workspaceSidebarReorderPlaceAfter(
            pointerY: center + workspaceSidebarReorderHysteresis - 1,
            targetCenterY: center,
            previous: before,
        ))
        XCTAssertTrue(workspaceSidebarReorderPlaceAfter(
            pointerY: center - workspaceSidebarReorderHysteresis + 1,
            targetCenterY: center,
            previous: after,
        ))
    }

    func testPointerCrossingDeadbandSwitchesPlacement() {
        let center: CGFloat = 200
        XCTAssertTrue(workspaceSidebarReorderPlaceAfter(
            pointerY: center + workspaceSidebarReorderHysteresis,
            targetCenterY: center,
            previous: preview(placeAfter: false),
        ))
        XCTAssertFalse(workspaceSidebarReorderPlaceAfter(
            pointerY: center - workspaceSidebarReorderHysteresis,
            targetCenterY: center,
            previous: preview(placeAfter: true),
        ))
    }

    // Spaceman-style slide-aside: cards between origin and landing slot move
    // by exactly one dragged-card height; everything else stays put.
    func testNeighborOffsetsDraggingDown() {
        // Source at 1, landing at 4: cards 2 and 3 slide up one slot.
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 0, sourceIndex: 1, landingIndex: 4, slotHeight: 50), 0)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 1, sourceIndex: 1, landingIndex: 4, slotHeight: 50), 0)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 2, sourceIndex: 1, landingIndex: 4, slotHeight: 50), -50)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 3, sourceIndex: 1, landingIndex: 4, slotHeight: 50), -50)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 4, sourceIndex: 1, landingIndex: 4, slotHeight: 50), 0)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 5, sourceIndex: 1, landingIndex: 4, slotHeight: 50), 0)
    }

    func testNeighborOffsetsDraggingUp() {
        // Source at 4, landing at 1: cards 1, 2, 3 slide down one slot.
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 0, sourceIndex: 4, landingIndex: 1, slotHeight: 50), 0)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 1, sourceIndex: 4, landingIndex: 1, slotHeight: 50), 50)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 2, sourceIndex: 4, landingIndex: 1, slotHeight: 50), 50)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 3, sourceIndex: 4, landingIndex: 1, slotHeight: 50), 50)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 4, sourceIndex: 4, landingIndex: 1, slotHeight: 50), 0)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 5, sourceIndex: 4, landingIndex: 1, slotHeight: 50), 0)
    }

    func testNeighborOffsetsAdjacentAndDegenerate() {
        // Landing next to the source is not a valid preview (nil upstream),
        // but the offset math must still be a no-op for a one-step move.
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 2, sourceIndex: 1, landingIndex: 2, slotHeight: 50), 0)
        // One-step-up (never a live preview, but the math is consistent):
        // the card above the source slides down into the vacated slot.
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 0, sourceIndex: 1, landingIndex: 0, slotHeight: 50), 50)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 2, sourceIndex: 1, landingIndex: 4, slotHeight: 0), 0)
        XCTAssertEqual(workspaceSidebarReorderNeighborOffset(cardIndex: 2, sourceIndex: 1, landingIndex: 1, slotHeight: 50), 0)
    }

    func testCarriedCardTiltFollowsVelocityAndCaps() {
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: 500), 1.75, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: -500), -1.75, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: 5000), 3.5, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: -5000), -3.5, accuracy: 0.0001)
    }

    func testTiltVelocityDecaysDuringPause() {
        let velocity = CGVector(dx: 100, dy: 600)
        let decayed = workspaceSidebarReorderDecayedVelocity(velocity, elapsed: 0.25)
        XCTAssertLessThan(abs(decayed.dy), abs(velocity.dy))
        XCTAssertEqual(workspaceSidebarReorderDecayedVelocity(velocity, elapsed: 0), velocity)
    }

    func testCarriedTranslationSmoothingConvergesWithoutOvershoot() {
        var current = CGSize.zero
        let target = CGSize(width: 120, height: 200)
        for _ in 0..<240 {
            current = workspaceSidebarReorderSmoothedTranslation(current: current, target: target, deltaTime: 1.0 / 60)
        }
        XCTAssertEqual(current.width, target.width, accuracy: 0.01)
        XCTAssertEqual(current.height, target.height, accuracy: 0.01)
        let stepped = workspaceSidebarReorderSmoothedTranslation(current: .zero, target: target, deltaTime: 1.0 / 60)
        XCTAssertGreaterThan(stepped.height, 0)
        XCTAssertLessThan(stepped.height, target.height)
    }

    func testNeighborRippleDelayGrowsWithDistance() {
        XCTAssertEqual(workspaceSidebarReorderNeighborDelay(distance: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderNeighborDelay(distance: 1), 0.008, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderNeighborDelay(distance: 4), 0.032, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderNeighborDelay(distance: -2), 0, accuracy: 0.0001)
    }

    func testFirstHoverUsesGeometricPlacement() {
        XCTAssertTrue(workspaceSidebarReorderPlaceAfter(
            pointerY: 201,
            targetCenterY: 200,
            previous: nil,
        ))
        XCTAssertFalse(workspaceSidebarReorderPlaceAfter(
            pointerY: 199,
            targetCenterY: 200,
            previous: nil,
        ))
    }
}
