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
