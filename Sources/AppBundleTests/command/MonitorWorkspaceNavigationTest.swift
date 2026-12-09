@testable import AppBundle
import Common
import XCTest

@MainActor
final class MonitorWorkspaceNavigationTest: XCTestCase {
    private var fixture: WorkspaceNavigationFixture!
    private var displays: [TestMonitor] { fixture.displays }
    private var spaces: [Workspace] { fixture.spaces }

    override func setUp() async throws {
        fixture = WorkspaceNavigationFixture()
    }

    override func tearDown() async throws {
        fixture.cleanUp()
        fixture = nil
    }

    private func run(_ command: String, stdin: String = "") async throws {
        let result = try await parseCommand(command).cmdOrDie.run(.defaultEnv, CmdStdin(stdin))
        XCTAssertEqual(result.exitCode, 0, result.stderr.joined(separator: "\n"))
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
    }

    func testAcceptedAssignmentInitializesMissingViewport() {
        let fixture = WorkspaceNavigationFixture()
        defer { fixture.cleanUp() }
        let target = fixture.displays[1]
        let workspace = fixture.spaces[2]
        let viewport = MonitorViewportId(target)
        runtime.workspaces.monitorViewportsById[viewport] = nil
        let root = workspace.rootTilingContainer
        let windows = workspace.allLeafWindowsRecursive.map(\.windowId)
        XCTAssertTrue(target.rect.topLeftCorner.setActiveWorkspace(workspace))
        XCTAssertEqual(runtime.workspaces.monitorViewportsById[viewport]?.activeWorkspaceId, workspace.id)
        XCTAssertTrue(workspace.rootTilingContainer === root)
        XCTAssertEqual(workspace.allLeafWindowsRecursive.map(\.windowId), windows)
    }

    func testRejectedAssignmentDoesNotInitializeMissingViewport() {
        let fixture = WorkspaceNavigationFixture()
        defer { fixture.cleanUp() }
        let target = fixture.displays[1]
        let workspace = fixture.spaces[2]
        let viewport = MonitorViewportId(target)
        config.workspaceToMonitorForceAssignment[workspace.name] = [.main]
        runtime.workspaces.monitorViewportsById[viewport] = nil
        let before = runtime.workspaces.monitorViewportsById
        XCTAssertFalse(target.rect.topLeftCorner.setActiveWorkspace(workspace))
        XCTAssertNil(runtime.workspaces.monitorViewportsById[viewport])
        XCTAssertEqual(Set(runtime.workspaces.monitorViewportsById.keys), Set(before.keys))
        for (id, previous) in before {
            let current = runtime.workspaces.monitorViewportsById[id]
            XCTAssertEqual(current?.activeWorkspaceId, previous.activeWorkspaceId)
            XCTAssertEqual(current?.previousWorkspaceId, previous.previousWorkspaceId)
            XCTAssertEqual(current?.lastActiveWorkspaceByProject, previous.lastActiveWorkspaceByProject)
            XCTAssertEqual(current?.displayUUID, previous.displayUUID)
        }
    }

    func testReconciliationRepairsHiddenSecondaryAssignmentsWithoutChangingVisibleSlots() {
        spaces[2].preferredMonitorPoint = displays[1].rect.topLeftCorner
        spaces[3].preferredMonitorPoint = displays[2].rect.topLeftCorner
        let visibleBefore = displays.map { $0.activeWorkspace.id }
        let focusBefore = focus.workspace
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(displays.map { $0.activeWorkspace.id }, visibleBefore)
        XCTAssertTrue(focus.workspace === focusBefore)
        XCTAssertEqual(spaces[2].assignedMonitor?.rect.topLeftCorner, displays[0].rect.topLeftCorner)
        XCTAssertEqual(spaces[3].assignedMonitor?.rect.topLeftCorner, displays[0].rect.topLeftCorner)
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(displays.map { $0.activeWorkspace.id }, visibleBefore)
    }

    func testAHiddenAssignedWorkspaceKeepsItsSecondaryDisplay() {
        config.workspaceToMonitorForceAssignment = [spaces[2].name: [.sequenceNumber(2)]]
        spaces[2].preferredMonitorPoint = displays[1].rect.topLeftCorner
        reconcileSecondaryWorkspaceAssignments()
        XCTAssertEqual(spaces[2].assignedMonitor?.rect.topLeftCorner, displays[1].rect.topLeftCorner)
        XCTAssertFalse(spaces[2].isVisible)
    }

    func testAnAssignedWorkspaceOpensOnItsDisplayFromAnyDisplay() async throws {
        config.workspaceToMonitorForceAssignment = ["3": [.sequenceNumber(3)]]
        try await run("workspace 3")
        XCTAssertEqual(displays.map(\.activeWorkspace), [spaces[0], spaces[1], spaces[2]])
        XCTAssertEqual(focus.workspace, spaces[2])
        XCTAssertFalse(spaces[4].isVisible)
    }

    func testAnAssignedWorkspaceShowingElsewhereMovesToItsDisplay() {
        XCTAssertTrue(spaces[1].focusWorkspace())
        config.workspaceToMonitorForceAssignment = ["2": [.sequenceNumber(3)]]
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(displays[2].activeWorkspace, spaces[1])
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertFalse(spaces[1].isEffectivelyEmpty)
        XCTAssertTrue(displays[1].activeWorkspace.isEffectivelyEmpty, "The display it left gets a fallback")
        XCTAssertFalse(spaces[4].isVisible)
        XCTAssertEqual(focus.workspace, spaces[1], "Focus follows the workspace")
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(displays[2].activeWorkspace, spaces[1])
    }

    func testAnAssignmentToADisconnectedDisplayConstrainsNothing() async throws {
        config.workspaceToMonitorForceAssignment = ["2": [.sequenceNumber(4)]]
        try await run("move-workspace-to-monitor 3 --workspace 2")
        XCTAssertEqual(displays[2].activeWorkspace, spaces[1])
    }

    func testStartupShowsAnAssignedWorkspaceWhichStaysOnItsDisplay() async throws {
        config.startWorkspacesOnMainMonitor = false
        config.workspaceToMonitorForceAssignment = ["5": [.sequenceNumber(2)]]
        applyStartupWorkspacePlacement(restoredWorld: false)
        XCTAssertEqual(displays[1].activeWorkspace, spaces[4])
        XCTAssertFalse(spaces[1].isVisible)
        XCTAssertEqual(focus.workspace, spaces[0])

        try await run("move-workspace-to-monitor 2 --workspace 2")
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1], "Another workspace may replace it")
        XCTAssertEqual(spaces[4].workspaceMonitor.rect.topLeftCorner, displays[1].rect.topLeftCorner)
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        try await run("workspace 5")
        XCTAssertEqual(displays[1].activeWorkspace, spaces[4], "Ordinary selection shows it on its assigned display")
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])

        let result = try await parseCommand("move-workspace-to-monitor 1 --workspace 5").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertTrue(result.stderr.joined().contains("workspace-to-monitor-force-assignment doesn't allow it"))
        XCTAssertEqual(displays.map(\.activeWorkspace), [spaces[0], spaces[4], displays[2].activeWorkspace])
        XCTAssertTrue(focusWorkspaceFromSidebar(spaces[0]))
        let summon = try await parseCommand("summon-workspace 5").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertNotEqual(summon.exitCode, 0)
        XCTAssertEqual(displays[1].activeWorkspace, spaces[4])
    }

    func testSwipePreviewTargetSelectionDoesNotChangeAnyViewport() {
        spaces[2].seedMonitorIfNeeded(displays[1])
        spaces[3].seedMonitorIfNeeded(displays[2])
        let before = displays.map { $0.activeWorkspace.id }
        XCTAssertEqual(workspaceSwipeTarget(on: displays[1], isNext: true), spaces[2])
        XCTAssertNil(workspaceSwipeTarget(on: displays[0], isNext: true))
        XCTAssertEqual(displays.map { $0.activeWorkspace.id }, before)
        XCTAssertEqual(focus.workspace, spaces[0])
    }

    func testExplicitlyMovedWorkspaceBecomesSwipeReachableOnItsNewDisplay() {
        spaces[2].seedMonitorIfNeeded(displays[0])
        spaces[3].seedMonitorIfNeeded(displays[0])
        XCTAssertTrue(activateWorkspaceOnMonitorPreservingSourceViewport(spaces[4], targetMonitor: displays[0]))
        let otherDisplays = displays.dropFirst().map { $0.activeWorkspace.id }
        XCTAssertTrue(activateWorkspaceForUser(spaces[0], on: displays[0]))
        XCTAssertTrue(navigateWorkspaceBySwipe(on: displays[0], isNext: true))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[2])
        XCTAssertTrue(navigateWorkspaceBySwipe(on: displays[0], isNext: true))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[3])
        XCTAssertTrue(navigateWorkspaceBySwipe(on: displays[0], isNext: true))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[4])
        XCTAssertEqual(displays.dropFirst().map { $0.activeWorkspace.id }, otherDisplays)
        XCTAssertEqual(spaces[4].workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
    }

    func testExplicitWorkspaceMoveCannotBeUndoneByOldRecoverySnapshot() async throws {
        resetClosedWindowsCache()
        defer { resetClosedWindowsCache() }
        let moved = spaces[4]
        let window = try XCTUnwrap(moved.allLeafWindowsRecursive.first)
        replaceClosedWindowsCache(snapshotCurrentFrozenWorld())
        XCTAssertTrue(activateWorkspaceOnMonitorPreservingSourceViewport(moved, targetMonitor: displays[0]))
        XCTAssertTrue(activateWorkspaceForUser(spaces[0], on: displays[0]))
        let restored = try await restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: window)
        XCTAssertFalse(restored)
        XCTAssertEqual(moved.workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
        spaces[2].seedMonitorIfNeeded(displays[1])
        spaces[3].seedMonitorIfNeeded(displays[1])
        XCTAssertEqual(workspaceSwipeTarget(on: displays[0], isNext: true), moved)
    }

    func testSelectionWhileWindowIsMissingKeepsItsWorkspaceAndTheSelection() async throws {
        let selections: [(String, () async throws -> Void)] = [
            ("swipe", { XCTAssertTrue(navigateWorkspaceBySwipe(on: self.displays[0], isNext: true)) }),
            ("command", { try await self.run("workspace 3") }),
        ]
        for (name, select) in selections {
            fixture.cleanUp()
            fixture = WorkspaceNavigationFixture()
            resetClosedWindowsCache()
            defer { resetClosedWindowsCache() }
            // Sleep or lock: AX loses a hidden workspace's window after the world was cached.
            replaceClosedWindowsCache(snapshotCurrentFrozenWorld())
            try XCTUnwrap(spaces[3].allLeafWindowsRecursive.first).unbindFromParent()
            try await select()
            XCTAssertEqual(displays[0].activeWorkspace, spaces[2], name)
            // It reappears as a new window of the focused workspace.
            let window = TestWindow.new(id: 904, parent: focus.workspace.rootTilingContainer)
            let restored = try await restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: window)
            XCTAssertTrue(restored, name)
            // A refresh may collect the emptied workspace; restoration recreates it by name.
            XCTAssertEqual(window.nodeWorkspace?.name, spaces[3].name, name)
            XCTAssertEqual(spaces[2].allLeafWindowsRecursive.map(\.windowId), [903], name)
            XCTAssertEqual(displays.map { $0.activeWorkspace.id }, [spaces[2], spaces[1], spaces[4]].map(\.id), name)
        }
    }

    func testReplacingSecondaryWorkspaceReturnsPreviousOwnerToMainForSwipes() {
        XCTAssertTrue(spaces[0].focusWorkspace())
        XCTAssertTrue(activateWorkspaceOnMonitorPreservingSourceViewport(spaces[2], targetMonitor: displays[1]))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[2])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[4])
        XCTAssertFalse(spaces[1].isVisible)
        XCTAssertEqual(spaces[1].workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
        XCTAssertEqual(workspaceSwipeTarget(on: displays[0], isNext: true), spaces[1])
        XCTAssertTrue(navigateWorkspaceBySwipe(on: displays[0], isNext: true))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[1])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[2])
    }

    func testReplacingThirdDisplayAlsoReturnsItsHiddenWorkspacesToMain() {
        spaces[3].seedMonitorIfNeeded(displays[2])
        XCTAssertTrue(activateWorkspaceOnMonitorPreservingSourceViewport(spaces[2], targetMonitor: displays[2]))
        for workspace in [spaces[3], spaces[4]] {
            XCTAssertEqual(workspace.workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
            XCTAssertFalse(workspace.isVisible)
        }
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[2])
    }

    func testSwipeStaysWithinActiveProject() {
        let project = WorkspaceProjectId("swipe-other")
        spaces[2].assignProject(project)
        spaces[3].seedMonitorIfNeeded(displays[0])
        XCTAssertTrue(navigateWorkspaceBySwipe(on: displays[0], isNext: true))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[3])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[4])
    }

    func testSwipeNavigatesOnlyExistingLocalWorkspacesAndStopsAtEnds() {
        spaces[2].seedMonitorIfNeeded(displays[1])
        spaces[3].seedMonitorIfNeeded(displays[2])
        let ids = Set(Workspace.all.map(\.id))
        XCTAssertTrue(navigateWorkspaceBySwipe(on: displays[1], isNext: true))
        XCTAssertEqual(displays[1].activeWorkspace, spaces[2])
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[4])
        XCTAssertFalse(navigateWorkspaceBySwipe(on: displays[1], isNext: true))
        XCTAssertTrue(navigateWorkspaceBySwipe(on: displays[1], isNext: false))
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertFalse(navigateWorkspaceBySwipe(on: displays[1], isNext: false))
        XCTAssertFalse(navigateWorkspaceBySwipe(on: displays[0], isNext: true))
        XCTAssertFalse(navigateWorkspaceBySwipe(on: displays[0], isNext: false))
        XCTAssertTrue(navigateWorkspaceBySwipe(on: displays[2], isNext: false))
        XCTAssertEqual(displays[2].activeWorkspace, spaces[3])
        XCTAssertFalse(navigateWorkspaceBySwipe(on: displays[2], isNext: false))
        XCTAssertEqual(Set(Workspace.all.map(\.id)), ids)
        XCTAssertEqual(spaces[2].workspaceMonitor.rect.topLeftCorner, displays[1].rect.topLeftCorner)
        XCTAssertEqual(spaces[4].workspaceMonitor.rect.topLeftCorner, displays[2].rect.topLeftCorner)
    }

    func testARestoredWorldKeepsItsDisplaysWhereAssignmentsAllow() {
        config.startWorkspacesOnMainMonitor = false
        config.workspaceToMonitorForceAssignment = ["3": [.sequenceNumber(2)]]
        applyStartupWorkspacePlacement(restoredWorld: true)
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(displays.map(\.activeWorkspace), [spaces[0], spaces[1], spaces[4]])
        XCTAssertEqual(spaces[2].workspaceMonitor.rect.topLeftCorner, displays[1].rect.topLeftCorner)
        XCTAssertEqual(focus.workspace, spaces[0])
    }

    func testStartupSkipsUnknownNamesAndGivesEachSecondaryOneAssignment() {
        config.startWorkspacesOnMainMonitor = false
        let ten = Workspace.get(byName: "10")
        _ = TestWindow.new(id: 910, parent: ten.rootTilingContainer)
        XCTAssertTrue(spaces[4].focusWorkspace())
        config.workspaceToMonitorForceAssignment = ["9": [.sequenceNumber(2)], "10": [.sequenceNumber(3)], "3": [.sequenceNumber(3)]]
        applyStartupWorkspacePlacement(restoredWorld: false)
        XCTAssertNil(Workspace.existing(byName: "9"), "An assignment does not create its workspace")
        XCTAssertEqual(displays.map(\.activeWorkspace), [spaces[0], spaces[1], spaces[2]], "3 comes before 10")
        XCTAssertFalse(ten.isVisible)
        XCTAssertEqual(focus.workspace, spaces[2], "Focus stays on the display whose workspace was replaced")
    }

    func testStartupDoesNotFillADisplayWithAWorkspaceAssignedElsewhere() {
        config.startWorkspacesOnMainMonitor = false
        let empty = Workspace.get(byName: "7")
        config.workspaceToMonitorForceAssignment = ["2": [.sequenceNumber(3)], "7": [.sequenceNumber(1)]]
        applyStartupWorkspacePlacement(restoredWorld: false)
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[1])
        XCTAssertNotEqual(displays[1].activeWorkspace, empty)
        XCTAssertFalse(spaces.contains(displays[1].activeWorkspace))
    }

    func testAWorkspaceThatLosesItsDisplayStillCannotFillAnother() {
        config.startWorkspacesOnMainMonitor = false
        let empty = Workspace.get(byName: "6")
        config.workspaceToMonitorForceAssignment = ["1": [.sequenceNumber(3)], "6": [.sequenceNumber(3)]]
        applyStartupWorkspacePlacement(restoredWorld: false)
        XCTAssertEqual(displays[2].activeWorkspace, spaces[0])
        XCTAssertNotEqual(displays[0].activeWorkspace, empty)
        XCTAssertFalse(empty.isVisible)
        XCTAssertEqual(focus.workspace, spaces[0], "A focused workspace that moved keeps focus")
    }

    func testStartOnMainStillMovesAnAssignmentThatLostItsDisplay() {
        config.startWorkspacesOnMainMonitor = true
        config.workspaceToMonitorForceAssignment = ["2": [.sequenceNumber(2)], "5": [.sequenceNumber(2)]]
        applyStartupWorkspacePlacement(restoredWorld: false)
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertFalse(spaces[4].isVisible)
        XCTAssertEqual(spaces[4].workspaceMonitor.rect.topLeftCorner, displays[1].rect.topLeftCorner)
        XCTAssertTrue(displays[2].activeWorkspace.isEffectivelyEmpty)
    }

    func testFocusGoesToTheAssignmentThatActuallyReplacedIt() {
        config.startWorkspacesOnMainMonitor = false
        config.workspaceToMonitorForceAssignment = ["3": [.sequenceNumber(1)], "5": [.sequenceNumber(1)]]
        applyStartupWorkspacePlacement(restoredWorld: false)
        XCTAssertEqual(displays[0].activeWorkspace, spaces[4])
        XCTAssertFalse(spaces[2].isVisible)
        XCTAssertEqual(focus.workspace, spaces[4])
    }

    func testLateTreeRestorationPreservesStartupDisplayChoice() async throws {
        let workspace = spaces[2]
        workspace.seedMonitorIfNeeded(displays[1])
        let world = snapshotCurrentFrozenWorld()
        config.startWorkspacesOnMainMonitor = true
        applyStartupWorkspacePlacement(restoredWorld: true)
        let window = try XCTUnwrap(workspace.allLeafWindowsRecursive.first)
        let restored = try await restoreFrozenWorldIfNeeded(world, newlyDetectedWindow: window,
            matchedWindows: [window.windowId: window], restoreVisibleWorkspaces: false)
        XCTAssertTrue(restored)
        XCTAssertEqual(workspace.workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
    }

    func testStartupPlacementIsOptionalAndExplicitMovesStillWork() async throws {
        config.startWorkspacesOnMainMonitor = false
        applyStartupWorkspacePlacement(restoredWorld: false)
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])

        config.startWorkspacesOnMainMonitor = true
        config.workspaceToMonitorForceAssignment = ["5": [.sequenceNumber(3)]]
        applyStartupWorkspacePlacement(restoredWorld: false)
        for workspace in spaces.prefix(4) {
            XCTAssertEqual(workspace.workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
        }
        XCTAssertEqual(displays[2].activeWorkspace, spaces[4])
        XCTAssertTrue(displays[1].activeWorkspace.isEffectivelyEmpty)
        XCTAssertFalse(spaces.contains(displays[1].activeWorkspace))

        try await run("move-workspace-to-monitor 2 --workspace 2")
        try await run("workspace 1")
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
    }

    func testAutomaticSelectionCannotTakeHiddenWorkspaceFromAnotherDisplay() {
        let hidden = spaces[2]
        hidden.seedMonitorIfNeeded(displays[0])
        XCTAssertFalse(workspaceIsAvailableForMonitor(hidden, monitor: displays[1]))
        XCTAssertTrue(workspaceIsAvailableForMonitor(hidden, monitor: displays[0]))
        XCTAssertNotEqual(availablePreferredWorkspace(projectId: hidden.projectId, monitor: displays[1]), hidden)

        // Fallback creation must leave even an empty owned workspace on its display.
        let empty = Workspace.get(byName: "owned-empty")
        empty.seedMonitorIfNeeded(displays[0])
        let fallback = getOrCreateMonitorViewportFallbackWorkspace(for: displays[1])
        XCTAssertNotEqual(fallback, empty)
        XCTAssertEqual(empty.workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
    }

    func testDirectSelectionOnlyFocusesDestinationAndPreservesHistory() async throws {
        for display in displays {
            runtime.workspaces.monitorViewportsById[MonitorViewportId(display)]?.previousWorkspaceId = spaces[3].id
        }
        let before = runtime.workspaces.monitorViewportsById
        try await run("workspace 2")
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[4])
        XCTAssertEqual(focus.windowOrNil?.windowId, 902)
        XCTAssertEqual(focus.workspace.workspaceMonitor.rect.topLeftCorner, displays[1].rect.topLeftCorner)
        for (id, viewport) in before {
            XCTAssertEqual(runtime.workspaces.monitorViewportsById[id]?.previousWorkspaceId, viewport.previousWorkspaceId)
            XCTAssertEqual(runtime.workspaces.monitorViewportsById[id]?.activeWorkspaceId, viewport.activeWorkspaceId)
        }
    }

    func testRelativeNavigationSkipsOtherDisplaysAndPreservesStdinOrder() async throws {
        try await run("workspace next")
        XCTAssertEqual(focus.workspace, spaces[2])
        try await run("workspace --stdin next", stdin: "3\n5\n2\n4")
        XCTAssertEqual(focus.workspace, spaces[3])
        try await run("workspace next --wrap-around")
        XCTAssertEqual(focus.workspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[4])
    }

    func testSecondaryHistoryFollowsDisplacedWorkspaceBackToMain() async throws {
        try await run("workspace --name 3")
        try await run("workspace --monitor 2 --name 4")
        XCTAssertEqual(focus.workspace, spaces[3])
        try await run("workspace-back-and-forth")
        XCTAssertEqual(displays[1].activeWorkspace, spaces[3])
        XCTAssertEqual(displays[0].activeWorkspace, spaces[1])
        XCTAssertEqual(focus.workspace, spaces[1])
        try await run("workspace-back-and-forth")
        XCTAssertEqual(displays[0].activeWorkspace, spaces[2])
    }

    func testExplicitMonitorAutoBackAndForthFollowsDisplacedWorkspaceToMain() async throws {
        try await run("workspace --monitor 2 --name 4")
        XCTAssertTrue(spaces[0].focusWorkspace())
        try await run("workspace --monitor 2 --name 4 --auto-back-and-forth")
        XCTAssertEqual(displays[1].activeWorkspace, spaces[3])
        XCTAssertEqual(focus.workspace, spaces[1])
        XCTAssertEqual(displays[0].activeWorkspace, spaces[1])
    }

    func testForcedSourceAssignmentDoesNotBlockCrossMonitorFocus() async throws {
        config.workspaceToMonitorForceAssignment = ["1": [.main]]
        for display in displays {
            runtime.workspaces.monitorViewportsById[MonitorViewportId(display)]?.previousWorkspaceId = spaces[3].id
        }
        let before = runtime.workspaces.monitorViewportsById
        let result = try await parseCommand("workspace --name 2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(focus.workspace, spaces[1])
        for (id, viewport) in before {
            XCTAssertEqual(runtime.workspaces.monitorViewportsById[id]?.previousWorkspaceId, viewport.previousWorkspaceId)
        }
    }

    func testRelativeNavigationSkipsAWorkspaceAssignedToAnotherDisplay() async throws {
        config.workspaceToMonitorForceAssignment = ["3": [.sequenceNumber(2)]]
        try await run("workspace next")
        XCTAssertEqual(focus.workspace, spaces[3])
        XCTAssertFalse(spaces[2].isVisible)
    }

    func testSidebarFocusesWorkspaceOnItsExistingDisplay() {
        XCTAssertTrue(focusWorkspaceFromSidebar(spaces[0], targetMonitorScopeId: workspaceSidebarMonitorScopeId(for: displays[1])))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(focus.workspace.workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
    }

    func testSidebarSwitchOfAnotherDisplayFollowsWorkspaceFocus() {
        XCTAssertTrue(focusWorkspaceFromSidebar(spaces[3], targetMonitorScopeId: workspaceSidebarMonitorScopeId(for: displays[1])))
        XCTAssertEqual(displays[1].activeWorkspace, spaces[3])
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(focus.workspace, spaces[3])
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
    }

    func testSidebarSelectsHiddenOwnedWorkspaceOnItsDisplay() {
        spaces[3].preferredMonitorPoint = displays[1].rect.topLeftCorner
        XCTAssertFalse(spaces[3].isVisible)
        XCTAssertTrue(focusWorkspaceFromSidebar(spaces[3], targetMonitorScopeId: workspaceSidebarMonitorScopeId(for: displays[0])))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[3])
        XCTAssertEqual(focus.workspace, spaces[3])
    }

    func testSidebarSwitchOfTheFocusedDisplayFocusesTheWorkspace() {
        XCTAssertTrue(focusWorkspaceFromSidebar(spaces[3], targetMonitorScopeId: workspaceSidebarMonitorScopeId(for: displays[0])))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[3])
        XCTAssertEqual(focus.workspace, spaces[3])
    }

    func testSidebarFocusesAWorkspaceAlreadyShowingOnAnotherDisplay() {
        XCTAssertTrue(focusWorkspaceFromSidebar(spaces[1], targetMonitorScopeId: workspaceSidebarMonitorScopeId(for: displays[0])))
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(focus.workspace, spaces[1])
    }

    func testForcedDestinationAssignmentAllowsFocusOnItsExistingMonitor() async throws {
        config.workspaceToMonitorForceAssignment = ["2": [.sequenceNumber(2)]]
        let result = try await parseCommand("workspace --name 2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(focus.workspace, spaces[1])
    }

    func testAssignedHiddenWorkspaceActivatesOnItsAssignedDisplay() async throws {
        config.workspaceToMonitorForceAssignment = ["3": [.sequenceNumber(2)]]
        let result = try await parseCommand("workspace --name 3").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[2])
        XCTAssertEqual(focus.workspace, spaces[2])
    }

    func testAlreadyFocusedVisibleWorkspaceIsNoopEvenWhenAnotherMonitorIsRequested() async throws {
        let result = try await parseCommand("workspace --monitor 2 --name 1 --fail-if-noop").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(result.exitCode, 1)
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(focus.workspace, spaces[0])
    }

    func testAdvancingPastAvailableWorkspacesCreatesEmptyWorkspaceOnFocusedDisplay() async throws {
        spaces.forEach { $0.markAsAutomaticallyNamed() }
        try await run("workspace --name 4")
        try await run("workspace next")
        XCTAssertNil(focus.windowOrNil)
        XCTAssertTrue(focus.workspace.isEffectivelyEmpty)
        XCTAssertEqual(focus.workspace.workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
        XCTAssertEqual(displays[1].activeWorkspace, spaces[1])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[4])
    }

    func testMissingHistoryDoesNotCreateAWorkspaceOrChangeFocus() async throws {
        runtime.workspaces.monitorViewportsById[MonitorViewportId(displays[0])]?.previousWorkspaceId = WorkspaceId("removed")
        let workspaceIds = Set(Workspace.all.map(\.id))
        let result = try await parseCommand("workspace-back-and-forth").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(result.exitCode, 1)
        XCTAssertTrue(Set(Workspace.all.map(\.id)).isSubset(of: workspaceIds))
        XCTAssertEqual(focus.workspace, spaces[0])
    }

    private func identifiedDisplays(secondaryAt x: Double = 1920) -> [TestMonitor] {
        displays.enumerated().map { index, display in
            let rect = index == 1 ? Rect(topLeftX: x, topLeftY: 0, width: 1920, height: 1080) : display.rect
            var monitor = TestMonitor(monitorAppKitNsScreenScreensId: display.monitorAppKitNsScreenScreensId, name: display.name,
                                      rect: rect, visibleRect: rect, isMain: display.isMain)
            monitor.displayUUID = "display-\(index)"
            return monitor
        }
    }

    /// B on the ultrawide: its fixture window, a two-tab group whose second tab is active,
    /// a tiled window with uneven ratios, and a floating window.
    private func furnishUltrawideWorkspace() {
        let root = spaces[1].rootTilingContainer
        let tabs = TilingContainer(parent: root, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        TestWindow.new(id: 920, parent: tabs)
        TestWindow.new(id: 921, parent: tabs).markAsMostRecentChild()
        TestWindow.new(id: 922, parent: root)
        root.dwindleChildRatios = [0.2, 0.5, 0.3]
        TestWindow.new(id: 923, parent: spaces[1])
    }

    private func treeShape(_ node: TreeNode) -> String {
        switch node.nodeCases {
            case .window(let window): return "w\(window.windowId)"
            case .tilingContainer(let container):
                let active = container.layout == .tabGroup ? " active=\(container.tabActiveWindow?.windowId ?? 0)" : ""
                return "\(container.layout)/\(container.orientation)\(active) \(container.dwindleChildRatios)(" +
                    container.children.map(treeShape).joined(separator: ",") + ")"
            default: return "?"
        }
    }

    private func ultrawideShape() -> String {
        let workspace = Workspace.existing(byName: spaces[1].name)
        return (workspace.map { treeShape($0.rootTilingContainer) } ?? "missing") +
            " floating=\(workspace?.floatingWindows.map(\.windowId).sorted() ?? [])"
    }

    private func unplugAndReplug(_ connected: [TestMonitor], whileUnplugged: () -> Void = {}) {
        setMonitorsForTests(connected.enumerated().filter { $0.offset != 1 }.map(\.element))
        retireDisconnectedViewports()
        Workspace.reconcileWorkspaceState()
        whileUnplugged()
        setMonitorsForTests(connected)
        Workspace.reconcileWorkspaceState()
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
    }

    func testUnplugAndReplugKeepTheUltrawideWorkspacesTreeTabsAndRatios() {
        furnishUltrawideWorkspace()
        let connected = identifiedDisplays()
        setMonitorsForTests(connected)
        rearrangeWorkspacesOnMonitors()
        let before = ultrawideShape()
        unplugAndReplug(connected)
        XCTAssertEqual(connected[1].activeWorkspace.name, spaces[1].name)
        XCTAssertEqual(ultrawideShape(), before)
        XCTAssertEqual(connected[0].activeWorkspace, spaces[0])
        XCTAssertEqual(connected[2].activeWorkspace, spaces[4])
    }

    func testWindowsMissingAcrossUnplugReturnInAnyOrderToTheSameTree() async throws {
        for order: [UInt32] in [[920, 921, 922, 923], [923, 922, 921, 920]] {
            fixture.cleanUp()
            fixture = WorkspaceNavigationFixture()
            resetClosedWindowsCache()
            defer { resetClosedWindowsCache() }
            furnishUltrawideWorkspace()
            let connected = identifiedDisplays()
            setMonitorsForTests(connected)
            rearrangeWorkspacesOnMonitors()
            let before = ultrawideShape()
            XCTAssertTrue(before.contains("active=921") && before.contains("0.2") && before.contains("floating=[923]"), before)
            // Sleep: AX loses B's windows after the world was cached; then the ultrawide is unplugged.
            replaceClosedWindowsCache(snapshotCurrentFrozenWorld())
            for id in order { Window.get(byId: id)?.unbindFromParent() }
            unplugAndReplug(connected)
            for id in order {
                let returned = TestWindow.new(id: id, parent: focus.workspace.rootTilingContainer)
                let restored = try await restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: returned)
                XCTAssertTrue(restored, "\(id) in \(order)")
            }
            XCTAssertEqual(ultrawideShape(), before, "order \(order)")
            XCTAssertEqual(connected[1].activeWorkspace.name, spaces[1].name, "order \(order)")
        }
    }

    func testUnplugOfTheMainUltrawideKeepsItsWorkspaceForItsReturn() {
        furnishUltrawideWorkspace()
        let connected = identifiedDisplays().enumerated().map { index, display -> TestMonitor in
            var monitor = TestMonitor(monitorAppKitNsScreenScreensId: display.monitorAppKitNsScreenScreensId, name: display.name,
                                      rect: display.rect, visibleRect: display.visibleRect, isMain: index == 1)
            monitor.displayUUID = display.displayUUID
            return monitor
        }
        setMonitorsForTests(connected)
        rearrangeWorkspacesOnMonitors()
        let before = ultrawideShape()
        let laptopMain = TestMonitor(monitorAppKitNsScreenScreensId: connected[0].monitorAppKitNsScreenScreensId,
                                     name: connected[0].name, rect: connected[0].rect, visibleRect: connected[0].visibleRect, isMain: true)
        var laptop = laptopMain
        laptop.displayUUID = connected[0].displayUUID
        setMonitorsForTests([laptop, connected[2]])
        retireDisconnectedViewports()
        Workspace.reconcileWorkspaceState()
        XCTAssertFalse(spaces[1].isVisible)
        XCTAssertEqual(spaces[1].workspaceMonitor.rect.topLeftCorner, laptop.rect.topLeftCorner, "Hidden on the new main display")
        setMonitorsForTests(connected)
        Workspace.reconcileWorkspaceState()
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
        XCTAssertEqual(connected[1].activeWorkspace.name, spaces[1].name)
        XCTAssertEqual(ultrawideShape(), before)
    }

    func testReconnectedDisplayShowsItsWorkspaceAgainEvenWhenRearranged() {
        for secondaryX: Double in [1920, 5760] {
            fixture.cleanUp()
            fixture = WorkspaceNavigationFixture()
            let connected = identifiedDisplays()
            setMonitorsForTests(connected)
            rearrangeWorkspacesOnMonitors()
            setMonitorsForTests([connected[0], connected[2]])
            rearrangeWorkspacesOnMonitors()
            XCTAssertFalse(spaces[1].isVisible)
            let returned = identifiedDisplays(secondaryAt: secondaryX)
            setMonitorsForTests(returned)
            rearrangeWorkspacesOnMonitors()
            checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
            XCTAssertEqual(returned.map { $0.activeWorkspace.id }, [spaces[0], spaces[1], spaces[4]].map(\.id), "x=\(secondaryX)")
        }
    }

    func testASaveWhileADisplayIsAwayKeepsWhatItShowed() {
        let connected = identifiedDisplays()
        setMonitorsForTests(connected)
        rearrangeWorkspacesOnMonitors()
        let awayUUID = connected[1].displayUUID
        let shown = spaces[1].name
        setMonitorsForTests([connected[0], connected[2]])
        retireDisconnectedViewports()
        rearrangeWorkspacesOnMonitors()
        XCTAssertFalse(spaces[1].isVisible)
        let saved = makeRestartEnvelope().world.monitors
        XCTAssertEqual(saved.first { $0.displayUUID == awayUUID }?.visibleWorkspace, shown)
        XCTAssertEqual(saved.count, 3, "Two connected displays and the one that is away")
        setMonitorsForTests(connected)
        rearrangeWorkspacesOnMonitors()
        XCTAssertEqual(makeRestartEnvelope().world.monitors.count, 3, "Back: no entry twice")
        XCTAssertEqual(connected[1].activeWorkspace.name, shown)
    }

    func testSwipeRightAfterUnplugCanShowTheDisplaysWorkspaceWhichThenStaysAndTheStaleDeadlineDoesNothing() async throws {
        @MainActor final class Deadlines { var waiting: [CheckedContinuation<Void, Never>] = [] }
        let deadlines = Deadlines()
        var scheduled: [String] = []
        let observer = MonitorConfigurationObserver.shared
        let savedEnabled = TrayMenuModel.shared.isEnabled
        defer {
            observer.settleDelayOverrideForTests = nil
            setScheduledRefreshOverrideForTests(nil)
            TrayMenuModel.shared.isEnabled = savedEnabled
            runtime.windowMotion.screensSettled()
        }
        TrayMenuModel.shared.isEnabled = true
        observer.settleDelayOverrideForTests = { await withCheckedContinuation { deadlines.waiting.append($0) } }
        setScheduledRefreshOverrideForTests { event, _ in scheduled.append(event.description) }
        func waitForDeadlines(_ count: Int) async {
            while deadlines.waiting.count < count { await Task.yield() }
        }
        func settledRefreshes() -> Int { scheduled.filter { $0.contains(".settled") }.count }

        let connected = identifiedDisplays()
        setMonitorsForTests(connected)
        rearrangeWorkspacesOnMonitors()
        // The ultrawide (S) disappears: its workspace B is hidden at once, before the settle deadline,
        // so swiping on the laptop reaches it like any hidden workspace.
        setMonitorsForTests([connected[0], connected[2]])
        observer.handleScreenParametersChanged()
        await waitForDeadlines(1)
        XCTAssertFalse(spaces[1].isVisible)
        XCTAssertTrue(navigateWorkspaceBySwipe(on: connected[0], isNext: true))
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(connected[0].activeWorkspace, spaces[1])
        // S returns before the first deadline.
        setMonitorsForTests(connected)
        observer.handleScreenParametersChanged()
        await waitForDeadlines(2)

        deadlines.waiting[0].resume()
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(settledRefreshes(), 0, "The stale deadline schedules nothing")
        deadlines.waiting[1].resume()
        while settledRefreshes() == 0 { await Task.yield() }
        Workspace.reconcileWorkspaceState()
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
        XCTAssertEqual(connected[0].activeWorkspace, spaces[1], "The user showed B on the laptop, so it stays there")
        XCTAssertTrue(connected[1].activeWorkspace.isEffectivelyEmpty, "The ultrawide gets a fallback")
        XCTAssertEqual(connected[2].activeWorkspace, spaces[4])
        XCTAssertEqual(focus.workspace, spaces[1])
    }

    func testDisplaysThatSwapPositionsKeepTheirOwnWorkspaces() {
        let connected = identifiedDisplays()
        setMonitorsForTests(connected)
        rearrangeWorkspacesOnMonitors()
        var swapped = connected
        for (index, other) in [(0, 1), (1, 0)] {
            let rect = connected[other].rect
            swapped[index] = TestMonitor(monitorAppKitNsScreenScreensId: connected[index].monitorAppKitNsScreenScreensId,
                                         name: connected[index].name, rect: rect, visibleRect: rect, isMain: connected[index].isMain)
            swapped[index].displayUUID = connected[index].displayUUID
        }
        setMonitorsForTests(swapped)
        rearrangeWorkspacesOnMonitors()
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
        XCTAssertEqual(swapped.map { $0.activeWorkspace.id }, [spaces[0], spaces[1], spaces[4]].map(\.id))
    }

    func testReconnectedDisplayLeavesItsWorkspaceWhereTheUserShowedItMeanwhile() {
        let connected = identifiedDisplays()
        setMonitorsForTests(connected)
        rearrangeWorkspacesOnMonitors()
        setMonitorsForTests([connected[0], connected[2]])
        rearrangeWorkspacesOnMonitors()
        XCTAssertTrue(activateWorkspaceForUser(spaces[1], on: connected[0]))
        setMonitorsForTests(connected)
        rearrangeWorkspacesOnMonitors()
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
        XCTAssertEqual(connected[0].activeWorkspace, spaces[1])
        XCTAssertNotEqual(connected[1].activeWorkspace, spaces[1])
        XCTAssertEqual(connected[2].activeWorkspace, spaces[4])
    }

    func testDisconnectAndReconnectPreservesSurvivingDisplayHistory() async throws {
        try await run("workspace --name 3")
        setMonitorsForTests([displays[0]])
        rearrangeWorkspacesOnMonitors()
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
        setMonitorsForTests(displays)
        rearrangeWorkspacesOnMonitors()
        checkWorkspaceHierarchyInvariants(requireActiveMonitorViewports: true)
        XCTAssertEqual(runtime.workspaces.monitorViewportsById[MonitorViewportId(displays[0])]?.previousWorkspaceId, spaces[0].id)
        try await run("workspace-back-and-forth")
        XCTAssertEqual(displays[0].activeWorkspace, spaces[0])
    }
    func testSidebarOverrideBringsWorkspaceToDestinationWithoutSwapping() {
        XCTAssertTrue(activateWorkspaceOnMonitorPreservingSourceViewport(spaces[0], targetMonitor: displays[1]))
        XCTAssertNotEqual(displays[0].activeWorkspace, spaces[1])
        XCTAssertTrue(displays[0].activeWorkspace.isEffectivelyEmpty)
        XCTAssertEqual(spaces[1].workspaceMonitor.rect.topLeftCorner, displays[0].rect.topLeftCorner)
        XCTAssertFalse(spaces[1].isVisible)
        XCTAssertEqual(displays[1].activeWorkspace, spaces[0])
        XCTAssertEqual(displays[2].activeWorkspace, spaces[4])
        XCTAssertTrue(focusWorkspaceFromSidebar(spaces[0], targetMonitorScopeId: workspaceSidebarMonitorScopeId(for: displays[1])))
        XCTAssertEqual(focus.workspace, spaces[0])
    }

    func testOverrideRefusesToMoveAWorkspaceAssignedElsewhere() {
        config.workspaceToMonitorForceAssignment = ["1": [.sequenceNumber(1)]]
        let before = displays.map(\.activeWorkspace)
        XCTAssertFalse(activateWorkspaceOnMonitorPreservingSourceViewport(spaces[0], targetMonitor: displays[2]))
        XCTAssertEqual(displays.map(\.activeWorkspace), before)
        XCTAssertEqual(spaces[4].workspaceMonitor.rect.topLeftCorner, displays[2].rect.topLeftCorner)
        XCTAssertTrue(activateWorkspaceOnMonitorPreservingSourceViewport(spaces[1], targetMonitor: displays[2]),
                      "Unassigned workspaces still move")
    }

}
