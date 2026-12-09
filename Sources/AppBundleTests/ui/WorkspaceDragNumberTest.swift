@testable import AppBundle
import XCTest

@MainActor
final class WorkspaceDragNumberTest: WorkspaceTestCase {
    func testDragNumericWorkspaceToFirstRenumbering() {
        let project = createWorkspaceProject()
        let spaces: [Workspace] = (1...6).map { number in
            let workspace = Workspace.get(byName: "\(number)")
            workspace.assignProject(project.id)
            workspace.markAsAutomaticallyNamed()
            workspace.stableWorkspaceNumber = number
            _ = TestWindow.new(id: UInt32(9900 + number), parent: workspace.rootTilingContainer)
            return workspace
        }
        let five = spaces[4]
        XCTAssertTrue(moveWorkspaceInOrder(five, before: spaces[0]))
        let index = automaticWorkspaceDisplayIndex(five, focusedWorkspace: five)
        let shown = sidebarWorkspaceDisplayName("5", labels: [:], displayIndex: index)
        // Dragging a numeric-named workspace to the first position renumbers it to 1 (never to an unrelated value).
        print("PROBE index=\(String(describing: index)) shown=\(shown) stable=\(String(describing: five.stableWorkspaceNumber))")
        XCTAssertEqual(index, 1)
        XCTAssertEqual(shown, "Workspace 1")
    }

    func testDragNumericWorkspaceToFirstWithRestoredIndicesAndTransientSlots() {
        let project = createWorkspaceProject()
        // Live-like: numeric names 1..10, stable numbers by a previous order
        // [1,7,2,3,4,5,6,8,9,10], restoredDisplayIndex from the snapshot.
        let previousOrder = [1, 7, 2, 3, 4, 5, 6, 8, 9, 10]
        var byName: [String: Workspace] = [:]
        for (position, number) in previousOrder.enumerated() {
            let workspace = Workspace.get(byName: "\(number)")
            workspace.assignProject(project.id)
            workspace.markAsAutomaticallyNamed()
            workspace.stableWorkspaceNumber = position + 1
            workspace.restoredDisplayIndex = position + 1
            byName["\(number)"] = workspace
            if number <= 6 {
                _ = TestWindow.new(id: UInt32(9950 + number), parent: workspace.rootTilingContainer)
            }
        }
        let five = byName["5"]!
        guard let first = byName["1"] else { return XCTFail() }
        let moved = moveWorkspaceInOrder(five, before: first)
        let index = automaticWorkspaceDisplayIndex(five, focusedWorkspace: five)
        let shown = sidebarWorkspaceDisplayName("5", labels: [:], displayIndex: index)
        print("PROBE2 moved=\(moved) index=\(String(describing: index)) shown=\(shown) stable=\(String(describing: five.stableWorkspaceNumber)) order=\(orderedWorkspaces(in: project.id).map(\.name))")
        XCTAssertTrue(moved)
        XCTAssertEqual(index, 1)
        XCTAssertEqual(shown, "Workspace 1")
    }
}
