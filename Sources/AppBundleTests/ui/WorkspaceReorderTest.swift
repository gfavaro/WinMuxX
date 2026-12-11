@testable import AppBundle
import Common
import XCTest

/// Reordering changes numeric targets while preserving workspace identity and windows.
@MainActor
final class WorkspaceReorderTest: WorkspaceTestCase {
    private func makeWorkspaces(_ count: Int, restored: Bool = false) -> (WorkspaceProjectId, [Workspace]) {
        let project = createWorkspaceProject()
        let spaces = (0 ..< count).map { offset in
            let workspace = Workspace.get(byName: "reorder-\(offset)")
            workspace.assignProject(project.id)
            workspace.markAsAutomaticallyNamed()
            if restored { workspace.restoredDisplayIndex = count - offset }
            _ = TestWindow.new(id: UInt32(9700 + offset), parent: workspace.rootTilingContainer)
            return workspace
        }
        return (project.id, spaces)
    }

    private func shown(_ projectId: WorkspaceProjectId, _ spaces: [Workspace]) -> [WorkspaceId] {
        let ids = Set(spaces.map(\.id))
        return orderedWorkspaces(in: projectId).filter { ids.contains($0.id) }.map(\.id)
    }

    func testMoveBeforeAndToEnd() {
        let (projectId, s) = makeWorkspaces(3)
        XCTAssertTrue(moveWorkspaceInOrder(s[2], before: s[0]))
        XCTAssertEqual(shown(projectId, s), [s[2], s[0], s[1]].map(\.id))
        XCTAssertTrue(moveWorkspaceInOrder(s[2], before: nil))
        XCTAssertEqual(shown(projectId, s), [s[0], s[1], s[2]].map(\.id))
        XCTAssertFalse(moveWorkspaceInOrder(s[2], before: nil))
        XCTAssertTrue(s.allSatisfy { $0.projectId == projectId && $0.allLeafWindowsRecursive.count == 1 })
        XCTAssertEqual(s.map(\.name), ["reorder-0", "reorder-1", "reorder-2"])
    }

    func testMoveUpAndDownStopAtTheEnds() {
        let (projectId, s) = makeWorkspaces(3)
        XCTAssertTrue(moveWorkspaceInOrder(s[1], by: -1))
        XCTAssertEqual(shown(projectId, s), [s[1], s[0], s[2]].map(\.id))
        XCTAssertFalse(moveWorkspaceInOrder(s[1], by: -1))
        XCTAssertTrue(moveWorkspaceInOrder(s[1], by: 1))
        XCTAssertTrue(moveWorkspaceInOrder(s[1], by: 1))
        XCTAssertEqual(shown(projectId, s), [s[0], s[2], s[1]].map(\.id))
        XCTAssertFalse(moveWorkspaceInOrder(s[1], by: 1))
    }

    func testNumbersFollowWorkspaceOrder() {
        let (projectId, s) = makeWorkspaces(3)
        moveWorkspaceInOrder(s[2], before: s[0])
        let indices = automaticWorkspaceDisplayIndices(in: projectId)
        XCTAssertEqual([s[2], s[0], s[1]].map { indices[$0.id] }, [1, 2, 3])
        XCTAssertTrue(findDirectWorkspaceTarget(named: "1", from: s[0]) === s[2])
    }

    func testReorderKeepsLetterIdentityAndCustomLabel() {
        let (projectId, spaces) = makeWorkspaces(3)
        let letter = Workspace.get(byName: "W")
        letter.assignProject(projectId)
        _ = TestWindow.new(id: 9799, parent: letter.rootTilingContainer)
        config.workspaceSidebar.workspaceLabels[spaces[2].name] = "Work"

        XCTAssertTrue(moveWorkspaceInOrder(letter, before: spaces[1]))
        XCTAssertTrue(moveWorkspaceInOrder(spaces[2], before: spaces[0]))
        let indices = automaticWorkspaceDisplayIndices(in: projectId)
        XCTAssertEqual([spaces[2], spaces[0], spaces[1]].map { indices[$0.id] }, [1, 2, 3])
        XCTAssertNil(indices[letter.id])
        XCTAssertTrue(findDirectWorkspaceTarget(named: "W", from: spaces[0]) === letter)
        XCTAssertEqual(workspaceDisplayName(spaces[2].name), "Work")
    }

    func testReorderIgnoresConfiguredNumericReservationInAutomaticNumbering() {
        config.persistentWorkspaces = ["2"]
        let (projectId, spaces) = makeWorkspaces(2)
        let fixed = Workspace.get(byName: "2")
        fixed.assignProject(projectId)
        _ = TestWindow.new(id: 9798, parent: fixed.rootTilingContainer)

        XCTAssertTrue(moveWorkspaceInOrder(spaces[1], before: spaces[0]))
        let indices = automaticWorkspaceDisplayIndices(in: projectId)
        // Upstream numbering: automatics numbered among themselves; the
        // persistent "2" is not in the automatic allocation at all.
        XCTAssertNil(indices[fixed.id])
        XCTAssertEqual(workspaceDisplayName(fixed.name), "Workspace 2")
        XCTAssertEqual([spaces[1], spaces[0]].map { indices[$0.id] }, [1, 2])
    }

    func testSidebarShowsReorderedWorkspacesWithTheirNewNumbers() async {
        let (projectId, spaces) = makeWorkspaces(3)
        XCTAssertTrue(moveWorkspaceInOrder(spaces[2], before: spaces[0]))
        let names = Set(spaces.map(\.name))
        let rows = await buildWorkspaceSidebarWorkspaceViewModels(
            currentFocus: focus, workspaceLabels: [:], availableMonitors: monitors)
            .filter { names.contains($0.name) }
        XCTAssertEqual(rows.map(\.name), [spaces[2], spaces[0], spaces[1]].map(\.name))
        let indices = automaticWorkspaceDisplayIndices(in: projectId)
        XCTAssertEqual(spaces.map { indices[$0.id] }, [2, 3, 1])
    }

    func testRestartKeepsReorderedOrderWithPositionalNumbers() throws {
        let (projectId, spaces) = makeWorkspaces(3, restored: true)
        XCTAssertTrue(moveWorkspaceInOrder(spaces[0], before: spaces[2]))
        let expected = shown(projectId, spaces)
        let envelope = try JSONDecoder().decode(PersistedFrozenWorldEnvelope.self,
            from: JSONEncoder().encode(makeRestartEnvelope()))
        runtime.workspaces.reorderProjectWorkspaces(projectId, leading: Array(spaces.map(\.id).reversed()))
        for workspace in spaces { workspace.stableWorkspaceNumber = nil }

        preparePersistedFrozenWorldForStartup(envelope)

        XCTAssertEqual(shown(projectId, spaces), expected)
        // Numbers are positional again: ascending in shown order, and
        // numeric targets reach the workspace at that position.
        let byId = Dictionary(uniqueKeysWithValues: spaces.map { ($0.id, $0) })
        XCTAssertEqual(expected.map { automaticWorkspaceDisplayIndex(byId[$0]!, focusedWorkspace: nil) }, [1, 2, 3])
        XCTAssertTrue(findDirectWorkspaceTarget(named: "1", from: spaces[0]) === byId[expected[0]])
    }

    // Legacy restored numbers do not reorder the live list: the shown order
    // is the registry order, numbers are positional, and a move starts from
    // (and then clears) the restored state.
    func testMoveAfterRestoreStartsFromTheShownOrder() {
        let (projectId, s) = makeWorkspaces(3, restored: true)
        XCTAssertEqual(shown(projectId, s), [s[0], s[1], s[2]].map(\.id))
        XCTAssertFalse(moveWorkspaceInOrder(s[0], by: -1))
        XCTAssertTrue(moveWorkspaceInOrder(s[2], by: -1))
        XCTAssertEqual(shown(projectId, s), [s[0], s[2], s[1]].map(\.id))
        XCTAssertTrue(s.allSatisfy { $0.restoredDisplayIndex == nil })
    }

    func testConfiguredPersistentWorkspaceKeepsItsSlot() {
        config.persistentWorkspaces = ["reorder-0"]
        let (_, s) = makeWorkspaces(2)
        XCTAssertFalse(moveWorkspaceInOrder(s[0], before: nil))
    }

    func testCommandMovesTheNamedWorkspace() async throws {
        let (projectId, s) = makeWorkspaces(2)
        let result = try await XCTUnwrap(parseCommand("move-workspace-order --workspace reorder-1 up").cmdOrDie)
            .run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(shown(projectId, s), [s[1], s[0]].map(\.id))
        XCTAssertNotNil(parseCommand("move-workspace-order sideways").errorOrNil)
    }

    // Positional numbering ignores restored indices: adopting the shown
    // order is a registry-order no-op that keeps every number where it is.
    func testAdoptingTheShownOrderKeepsPositionalNumbers() {
        let (projectId, s) = makeWorkspaces(3)
        s[0].restoredDisplayIndex = 1
        s[1].restoredDisplayIndex = 3
        let before = automaticWorkspaceDisplayIndices(in: projectId)
        XCTAssertEqual(s.map { before[$0.id] }, [1, 2, 3])
        adoptPresentedWorkspaceOrder(projectId)
        XCTAssertEqual(automaticWorkspaceDisplayIndices(in: projectId), before)
        XCTAssertEqual(shown(projectId, s), s.map(\.id))
        XCTAssertTrue(s.allSatisfy { $0.restoredDisplayIndex == nil })
    }

    // A move that changes nothing must leave the project's order and numbers alone.
    func testAMoveThatChangesNothingKeepsRestoredNumbers() {
        let (projectId, s) = makeWorkspaces(3, restored: true)
        let before = automaticWorkspaceDisplayIndices(in: projectId)
        // s[2] is already last in the shown (registry) order, so moving it to the end changes nothing.
        XCTAssertFalse(moveWorkspaceInOrder(s[2], before: nil))
        XCTAssertEqual(automaticWorkspaceDisplayIndices(in: projectId), before)
        XCTAssertTrue(s.allSatisfy { $0.restoredDisplayIndex != nil })
    }

    // Persistent workspaces keep their slots, so a step past one is a step over it.
    func testMovingStepsOverConfiguredPersistentWorkspaces() {
        config.persistentWorkspaces = ["reorder-0"]
        let (projectId, s) = makeWorkspaces(3)
        XCTAssertTrue(moveWorkspaceInOrder(s[2], by: -1))
        XCTAssertEqual(shown(projectId, s).filter { $0 != s[0].id }, [s[2], s[1]].map(\.id))
        XCTAssertFalse(moveWorkspaceInOrder(s[2], by: -1), "Nothing movable is above it")
    }
}
