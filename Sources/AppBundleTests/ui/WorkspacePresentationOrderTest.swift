@testable import AppBundle
import XCTest

@MainActor
final class WorkspacePresentationOrderTest: WorkspaceTestCase {
    func testMixedRestoredAndExplicitNumericWorkspacesKeepRegistryOrderWithoutMovingNamedSlots() async {
        let project = createWorkspaceProject()
        let names = ["restored-one", "Notes", "restored-three", "restored-four", "restored-five", "2"]
        let indices: [Int?] = [1, nil, 3, 4, 5, nil]
        let spaces = names.enumerated().map { offset, name in
            let workspace = Workspace.get(byName: name)
            workspace.assignProject(project.id)
            if let index = indices[offset] {
                workspace.markAsAutomaticallyNamed()
                workspace.restoredDisplayIndex = index
            }
            _ = TestWindow.new(id: UInt32(9800 + offset), parent: workspace.rootTilingContainer)
            return workspace
        }
        let expected = spaces.map(\.id)
        let ids = Set(spaces.map(\.id))
        XCTAssertEqual(orderedWorkspaces(in: project.id).filter { ids.contains($0.id) }.map(\.id), expected)
        XCTAssertEqual(orderedWorkspacesForPresentation().filter { ids.contains($0.id) }.map(\.id), expected)
        let rows = await buildWorkspaceSidebarWorkspaceViewModels(
            currentFocus: focus, workspaceLabels: [:], availableMonitors: monitors)
        // Automatic numbering counts automatics only; explicit names show
        // verbatim ("Notes", and "2" -> "Workspace 2" via its own number).
        XCTAssertEqual(rows.filter { names.contains($0.name) }.map(\.displayName),
            ["Workspace 1", "Notes", "Workspace 2", "Workspace 3", "Workspace 4", "Workspace 2"])
        XCTAssertEqual(spaces.map(\.name), names) // Ordering must not rename or move window ownership.
        XCTAssertTrue(spaces.allSatisfy { $0.projectId == project.id && $0.allLeafWindowsRecursive.count == 1 })
    }
    // Numbering is positional: stale stable numbers persisted by older
    // builds are ignored, presentation follows registry order, and sidebar
    // labels ascend 1...N top-to-bottom by construction.
    func testPresentationIgnoresStaleStableNumbersAndUsesRegistryOrder() async {
        let project = createWorkspaceProject()
        // Registry order a,b,c,d,e,f with scrambled stale stable numbers.
        let plan: [(String, Int)] = [("scramble-a", 6), ("scramble-b", 1), ("scramble-c", 3),
                                     ("scramble-d", 4), ("scramble-e", 5), ("scramble-f", 2)]
        let spaces = plan.map { name, number in
            let workspace = Workspace.get(byName: name)
            workspace.assignProject(project.id)
            workspace.markAsAutomaticallyNamed()
            workspace.stableWorkspaceNumber = number
            _ = TestWindow.new(id: UInt32(9960 + number), parent: workspace.rootTilingContainer)
            return workspace
        }
        let ids = Set(spaces.map(\.id))
        let registryOrder = spaces.map(\.id)
        XCTAssertEqual(orderedWorkspaces(in: project.id).filter { ids.contains($0.id) }.map(\.id), registryOrder)
        XCTAssertEqual(orderedWorkspacesForPresentation().filter { ids.contains($0.id) }.map(\.id), registryOrder)
        let rows = await buildWorkspaceSidebarWorkspaceViewModels(
            currentFocus: focus, workspaceLabels: [:], availableMonitors: monitors)
        XCTAssertEqual(rows.filter { plan.map(\.0).contains($0.name) }.map(\.displayName),
            ["Workspace 1", "Workspace 2", "Workspace 3", "Workspace 4", "Workspace 5", "Workspace 6"])
    }

    func testRemovingEmptyWorkspaceKeepsLiveAutomaticNumbersInDisplayOrder() async {
        await assertLiveOrderAfterRemoval()
    }

    func testRemovingEmptyWorkspaceKeepsDisplayOrderWithPersistentSlotsInAnotherProject() async {
        config.persistentWorkspaces = ["keep"]
        await assertLiveOrderAfterRemoval()
    }

    // After a restart the live (registry) order can differ from the restored
    // numbers; positional numbering follows the registry order, and removing
    // an empty workspace adopts that order and clears the restored numbers.
    func testRemovingEmptyWorkspaceAdoptsRegistryOrderAndClearsRestoredNumbers() {
        let project = createWorkspaceProject()
        let spaces = [("restored-second", 2), ("restored-first", 1)].map { name, index in
            let workspace = Workspace.get(byName: name)
            workspace.assignProject(project.id)
            workspace.markAsAutomaticallyNamed()
            workspace.restoredDisplayIndex = index
            _ = TestWindow.new(id: UInt32(9950 + index), parent: workspace.rootTilingContainer)
            return workspace
        }
        let ids = Set(spaces.map(\.id))
        let expected = [spaces[0], spaces[1]].map(\.id)
        XCTAssertEqual(orderedWorkspaces(in: project.id).filter { ids.contains($0.id) }.map(\.id), expected)
        let spare = Workspace.get(byName: "empty-spare")
        spare.assignProject(project.id)
        removeWorkspaceFromRegistry(spare, forgetLabel: false)
        XCTAssertTrue(spaces.allSatisfy { $0.restoredDisplayIndex == nil })
        XCTAssertEqual(orderedWorkspaces(in: project.id).filter { ids.contains($0.id) }.map(\.id), expected)
    }

    private func assertLiveOrderAfterRemoval() async {
        let project = createWorkspaceProject()
        let names = ["live-one", "live-three", "live-four", "2", "live-five"]
        let indices: [Int?] = [1, 3, 4, nil, 5]
        let spaces = names.enumerated().map { offset, name in
            let workspace = Workspace.get(byName: name)
            workspace.assignProject(project.id)
            if let index = indices[offset] {
                workspace.markAsAutomaticallyNamed()
                workspace.restoredDisplayIndex = index
            }
            _ = TestWindow.new(id: UInt32(9900 + offset), parent: workspace.rootTilingContainer)
            return workspace
        }
        let spare = Workspace.get(byName: "empty-spare")
        spare.assignProject(project.id)
        removeWorkspaceFromRegistry(spare, forgetLabel: true)
        XCTAssertTrue(spaces.allSatisfy { $0.restoredDisplayIndex == nil })
        let ids = Set(spaces.map(\.id))
        let expected = spaces.map(\.id)
        XCTAssertEqual(orderedWorkspaces(in: project.id).filter { ids.contains($0.id) }.map(\.id), expected)
        XCTAssertEqual(orderedWorkspacesForPresentation().filter { ids.contains($0.id) }.map(\.id), expected)
        let rows = await buildWorkspaceSidebarWorkspaceViewModels(
            currentFocus: focus, workspaceLabels: [:], availableMonitors: monitors)
        // Automatic numbering counts automatics only; the explicit "2"
        // shows its own number at its registry slot (upstream model).
        XCTAssertEqual(rows.filter { names.contains($0.name) }.map(\.displayName),
            ["Workspace 1", "Workspace 2", "Workspace 3", "Workspace 2", "Workspace 4"])
        XCTAssertEqual(spaces.map(\.name), names)
        XCTAssertTrue(spaces.allSatisfy { $0.projectId == project.id && $0.allLeafWindowsRecursive.count == 1 })
    }

}
