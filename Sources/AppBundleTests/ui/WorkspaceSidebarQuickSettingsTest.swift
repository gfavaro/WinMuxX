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

    func testHealthySetupCollapsesToOneSummary() {
        let items = [
            SetupCheckItem(id: "ok", title: "OK", ok: true, detail: "Fine"),
        ]
        XCTAssertFalse(workspaceSidebarQuickSettingsSetupIsExpanded(items: items))
        XCTAssertEqual(workspaceSidebarQuickSettingsSetupSummary(items: items), "All checks passed")
    }

    func testSetupExpandsWhileLoadingOrWhenAttentionIsNeeded() {
        XCTAssertTrue(workspaceSidebarQuickSettingsSetupIsExpanded(items: []))
        XCTAssertEqual(workspaceSidebarQuickSettingsSetupSummary(items: []), "Checking setup…")

        let oneAttention = [
            SetupCheckItem(id: "ok", title: "OK", ok: true, detail: "Fine"),
            SetupCheckItem(id: "bad", title: "Bad", ok: false, detail: "Fix it"),
        ]
        XCTAssertTrue(workspaceSidebarQuickSettingsSetupIsExpanded(items: oneAttention))
        XCTAssertEqual(workspaceSidebarQuickSettingsSetupSummary(items: oneAttention), "1 check needs attention")

        let twoAttention = oneAttention + [SetupCheckItem(id: "bad2", title: "Bad 2", ok: false, detail: "Fix it")]
        XCTAssertEqual(workspaceSidebarQuickSettingsSetupSummary(items: twoAttention), "2 checks need attention")
    }
}
