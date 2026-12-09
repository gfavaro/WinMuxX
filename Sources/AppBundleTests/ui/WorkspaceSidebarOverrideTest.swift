@testable import AppBundle
import SwiftUI
import AppKit
import Common
import XCTest

@MainActor
final class WorkspaceSidebarOverrideTest: XCTestCase {
    // A workspace shown on another display has no confirmation step: clicking
    // it (compact or expanded) selects it directly, bringing it here. The
    // former two-step "Override?" overlay was unreachable dead code and was
    // removed; direct-select is the intended behavior.
    func testCompactAndExpandedClicksSelectRemoteWorkspaceDirectly() throws {
        let item = WorkspaceSidebarWindowViewModel(windowId: 10, workspaceName: "remote",
            appName: "Finder", appBundleId: "com.apple.finder", appBundlePath: nil,
            title: "Example", isFocused: false)
        var layout = WorkspaceSidebarConfiguration.empty
        layout.collapsedWidth = 44
        layout.expandedWidth = 240
        let workspace = WorkspaceSidebarWorkspaceViewModel(
            name: "remote", projectId: workspaceProjectDefaultId, displayName: "Remote",
            sidebarLabel: "Remote", isGeneratedName: false,
            monitorScopeId: "monitor:1920.0,0.0", monitorName: "External Display",
            isFocused: false, isVisible: true, items: [WorkspaceSidebarItemViewModel(kind: .window(item))])
        for progress: CGFloat in [0, 1] {
            var actions: [WorkspaceSidebarAction] = []
            let section = WorkspaceSidebarWorkspaceSection(
                workspace: workspace, dragPreview: nil, expansionProgress: progress,
                layout: layout, emitsDropTarget: false, isFromOtherDisplay: false,
                isInUseOnOtherDisplay: true, isOnFocusedMonitor: false,
                allowsWorkspaceActivation: true, isPinnedActiveWorkspace: false,
                isActiveOnTargetMonitor: false, projectContextLabel: nil, projectContextColor: nil,
                renamingWorkspaceName: .constant(nil), renamingWorkspaceText: .constant(""),
                onBeginRenameWorkspace: {}, onCommitRenameWorkspace: {}, onCancelRenameWorkspace: {},
                selectedSearchTarget: nil, isSearchFiltering: false,
                actions: WorkspaceSidebarActions(send: { actions.append($0) }))
            XCTAssertEqual(section.inUseOnOtherDisplayText, "On External Display. Bring here?")
            section.handleSectionClick()
            XCTAssertEqual(actions, [.selectWorkspace(workspace.name)])
        }
    }
}
