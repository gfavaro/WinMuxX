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
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: 500), 1.88, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: -500), -1.88, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: 5000), 3.0, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: -5000), -3.0, accuracy: 0.0001)
    }

    func testTiltHasDeadbandForSlowPreciseMovement() {
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: 20), 0, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderTiltDegrees(velocityY: -29), 0, accuracy: 0.0001)
        XCTAssertLessThan(workspaceSidebarReorderTiltDegrees(velocityY: 40), 0.1)
    }

    func testPreviewIdentityIgnoresPointerTranslation() {
        var a = preview(placeAfter: true)
        var b = preview(placeAfter: true)
        a.translation = CGSize(width: 0, height: 120)
        b.translation = CGSize(width: 4, height: 240)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, preview(placeAfter: false))
    }

    func testReleaseResidualSubtractsLandingDelta() {
        // Dragging down two slots (200pt of layout shift): only the final
        // 40pt remains to glide after commit.
        let down = workspaceSidebarReorderReleaseResidual(
            translation: CGSize(width: 6, height: 240), landingDeltaHeight: 200)
        XCTAssertEqual(down.width, 6, accuracy: 0.0001)
        XCTAssertEqual(down.height, 40, accuracy: 0.0001)
        let up = workspaceSidebarReorderReleaseResidual(
            translation: CGSize(width: 0, height: -240), landingDeltaHeight: -200)
        XCTAssertEqual(up.height, -40, accuracy: 0.0001)
        // Cancelled drop: no landing delta, glide home from the pointer.
        let home = workspaceSidebarReorderReleaseResidual(
            translation: CGSize(width: 0, height: 90), landingDeltaHeight: 0)
        XCTAssertEqual(home.height, 90, accuracy: 0.0001)
    }

    func testTiltVelocityLevelsOutWhileHoldingStill() {
        var velocity = CGVector(dx: 0, dy: 600)
        for _ in 0..<20 {
            velocity = workspaceSidebarReorderDecayedVelocity(velocity, elapsed: 1.0 / 30)
        }
        // ~0.67s of no drag events: the lean is essentially gone.
        XCTAssertLessThan(abs(velocity.dy), 5)
        XCTAssertEqual(workspaceSidebarReorderDecayedVelocity(velocity, elapsed: 0), velocity)
    }

    func testVelocitySmoothingIsTimeCorrect() {
        let raw = CGVector(dx: 0, dy: 1000)
        // One 60Hz step moves partway, never overshoots.
        let stepped = workspaceSidebarReorderSmoothedVelocity(previous: .zero, raw: raw, deltaTime: 1.0 / 60)
        XCTAssertGreaterThan(stepped.dy, 0)
        XCTAssertLessThan(stepped.dy, raw.dy)
        // Repeated steps converge on the raw velocity...
        var velocity = CGVector.zero
        for _ in 0..<120 {
            velocity = workspaceSidebarReorderSmoothedVelocity(previous: velocity, raw: raw, deltaTime: 1.0 / 60)
        }
        XCTAssertEqual(velocity.dy, raw.dy, accuracy: 1)
        // ...and a long pause discards stale velocity in a single step.
        let afterPause = workspaceSidebarReorderSmoothedVelocity(
            previous: CGVector(dx: 0, dy: -800), raw: raw, deltaTime: 1.0)
        XCTAssertGreaterThan(afterPause.dy, 900)
    }

    func testNeighborRippleDelayGrowsWithDistance() {
        XCTAssertEqual(workspaceSidebarReorderNeighborDelay(distance: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderNeighborDelay(distance: 1), 0.004, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderNeighborDelay(distance: 4), 0.016, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderNeighborDelay(distance: -2), 0, accuracy: 0.0001)
    }

    func testReleaseNearListBoundsSettledPreviewFallback() {
        // List spans x 10...210, y 60...660 (with the default 12pt margin).
        XCTAssertTrue(workspaceSidebarReorderReleaseNearList(
            CGPoint(x: 80, y: 300), minX: 10, minY: 60, maxX: 210, maxY: 660))
        // In the vacated gap, just past the last card: still near.
        XCTAssertTrue(workspaceSidebarReorderReleaseNearList(
            CGPoint(x: 80, y: 668), minX: 10, minY: 60, maxX: 210, maxY: 660))
        // Far below the list (empty panel space / outside): stale preview
        // must not commit.
        XCTAssertFalse(workspaceSidebarReorderReleaseNearList(
            CGPoint(x: 80, y: 740), minX: 10, minY: 60, maxX: 210, maxY: 660))
        // Far right of the panel at list height: also outside.
        XCTAssertFalse(workspaceSidebarReorderReleaseNearList(
            CGPoint(x: 500, y: 300), minX: 10, minY: 60, maxX: 210, maxY: 660))
    }

    func testLandingIndicatorCentersInGap() {
        // 100pt opening (slot height incl. spacing): bar sits at its center,
        // half the opening plus half the resting spacing past the card edge.
        XCTAssertEqual(workspaceSidebarReorderLandingIndicatorOffset(gapHeight: 100), 53, accuracy: 0.0001)
        XCTAssertEqual(workspaceSidebarReorderLandingIndicatorOffset(gapHeight: 0), 0, accuracy: 0.0001)
    }

    func testBelowLastTargetsEndSlotWhenPastLastCenter() {
        // Pointer below the last card's center targets after-last...
        XCTAssertTrue(workspaceSidebarReorderBelowLastPlaceAfter(
            pointerY: 700, lastCenterY: 605, previous: nil, lastName: "last"))
        // ...above it does not.
        XCTAssertFalse(workspaceSidebarReorderBelowLastPlaceAfter(
            pointerY: 590, lastCenterY: 605, previous: nil, lastName: "last"))
        // Hysteresis: near the center, a previous after-last for the same
        // card is kept.
        let previous = WorkspaceSidebarReorderPreview(
            workspaceName: "source", targetWorkspaceName: "last", placeAfter: true)
        XCTAssertTrue(workspaceSidebarReorderBelowLastPlaceAfter(
            pointerY: 601, lastCenterY: 605, previous: previous, lastName: "last"))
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
