@testable import AppBundle
import XCTest

final class WorkspaceSidebarSplitPaneHeaderTest: XCTestCase {
    // Split browsing shows two project pages side by side; each pane header
    // names its project and marks the active (activatable) side for
    // VoiceOver, mirroring the visual emphasis.
    func testSplitPaneAccessibilityLabels() {
        XCTAssertEqual(
            workspaceSidebarSplitPaneAccessibilityLabel(projectName: "Work", isActive: true),
            "Work, current project")
        XCTAssertEqual(
            workspaceSidebarSplitPaneAccessibilityLabel(projectName: "Work", isActive: false),
            "Work, other project")
    }
}
