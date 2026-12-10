@testable import AppBundle
import XCTest

final class WorkspaceSidebarQuickSettingsTest: XCTestCase {
    func testCompactModeAlwaysReturnsToWorkspaces() {
        XCTAssertEqual(
            workspaceSidebarQuickSettingsDecision(isCompact: true, showsQuickSettings: true),
            .workspaces,
        )
        XCTAssertEqual(
            workspaceSidebarQuickSettingsDecision(isCompact: true, showsQuickSettings: false),
            .workspaces,
        )
    }

    func testExpandedModeHonorsQuickSettingsState() {
        XCTAssertEqual(
            workspaceSidebarQuickSettingsDecision(isCompact: false, showsQuickSettings: true),
            .quickSettings,
        )
        XCTAssertEqual(
            workspaceSidebarQuickSettingsDecision(isCompact: false, showsQuickSettings: false),
            .workspaces,
        )
    }

    func testQuickSettingsOnlyRevealsAtExpandedThreshold() {
        XCTAssertEqual(workspaceSidebarQuickSettingsOpacity(expansionProgress: 0), 0)
        XCTAssertEqual(workspaceSidebarQuickSettingsOpacity(expansionProgress: workspaceSidebarRowsRevealProgress - 0.01), 0)
        XCTAssertEqual(workspaceSidebarQuickSettingsOpacity(expansionProgress: workspaceSidebarRowsRevealProgress), 1)
        XCTAssertEqual(workspaceSidebarQuickSettingsOpacity(expansionProgress: 1), 1)
    }
}
