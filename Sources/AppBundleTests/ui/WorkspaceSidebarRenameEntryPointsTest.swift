@testable import AppBundle
import SwiftUI
import Common
import XCTest

@MainActor
final class WorkspaceSidebarRenameEntryPointsTest: XCTestCase {
    // Renaming a workspace was only reachable from the context menu. The
    // expanded header now offers double-click and a VoiceOver Rename action
    // (both routed to handleHeaderDoubleClick), in every activation mode —
    // matching the context menu, which is always available.
    func testHeaderDoubleClickBeginsRenameInAnyActivationMode() {
        for allowsActivation in [true, false] {
            var renameBegun = false
            let section = makeSection(allowsActivation: allowsActivation,
                renaming: .constant(nil), onBeginRename: { renameBegun = true })
            section.handleHeaderDoubleClick()
            XCTAssertTrue(renameBegun)
        }
    }

    func testHeaderDoubleClickIsNoOpWhileAlreadyRenaming() {
        var renameBegun = false
        let section = makeSection(allowsActivation: true,
            renaming: .constant("remote"), onBeginRename: { renameBegun = true })
        section.handleHeaderDoubleClick()
        XCTAssertFalse(renameBegun)
    }

    // The header button detects double-clicks by timestamp (the simultaneous
    // tap gesture was intermittently swallowed when the first click's focus
    // change rebuilt the section): a second click inside the interval is a
    // double-click; the decision is pure so it can be tested directly.
    func testHeaderDoubleClickDecision() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(workspaceSidebarIsDoubleClick(nil, now: t0))
        XCTAssertTrue(workspaceSidebarIsDoubleClick(t0, now: t0.addingTimeInterval(0.2)))
        XCTAssertTrue(workspaceSidebarIsDoubleClick(t0, now: t0.addingTimeInterval(0.39)))
        XCTAssertFalse(workspaceSidebarIsDoubleClick(t0, now: t0.addingTimeInterval(0.41)))
        XCTAssertFalse(workspaceSidebarIsDoubleClick(t0, now: t0.addingTimeInterval(2)))
    }

    private func makeSection(allowsActivation: Bool,
                             renaming: Binding<String?>,
                             onBeginRename: @escaping @MainActor () -> Void,
                             actions: WorkspaceSidebarActions = WorkspaceSidebarActions()) -> WorkspaceSidebarWorkspaceSection {
        var layout = WorkspaceSidebarConfiguration.empty
        layout.collapsedWidth = 44
        layout.expandedWidth = 240
        let workspace = WorkspaceSidebarWorkspaceViewModel(
            name: "remote", projectId: workspaceProjectDefaultId, displayName: "Remote",
            sidebarLabel: "Remote", isGeneratedName: false,
            monitorScopeId: "monitor:1920.0,0.0", monitorName: "External Display",
            isFocused: false, isVisible: true, items: [])
        return WorkspaceSidebarWorkspaceSection(
            workspace: workspace, dragPreview: nil, expansionProgress: 1,
            layout: layout, emitsDropTarget: false, isFromOtherDisplay: false,
            isInUseOnOtherDisplay: false, isOnFocusedMonitor: false,
            allowsWorkspaceActivation: allowsActivation, isPinnedActiveWorkspace: false,
            isActiveOnTargetMonitor: false, projectContextLabel: nil, projectContextColor: nil,
            renamingWorkspaceName: renaming, renamingWorkspaceText: .constant(""),
            onBeginRenameWorkspace: onBeginRename, onCommitRenameWorkspace: {}, onCancelRenameWorkspace: {},
            selectedSearchTarget: nil, isSearchFiltering: false,
            actions: actions)
    }
}
