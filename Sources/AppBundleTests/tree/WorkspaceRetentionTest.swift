@testable import AppBundle
import AppKit
import Common
import XCTest

@MainActor
final class WorkspaceRetentionTest: WorkspaceTestCase {
    func testPersistentSlotsAreStableAcrossReconciliation() {
        let focused = focus.workspace
        config.persistentWorkspaces = [focused.name, "2", "3", "4"]
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(Workspace.all.count, 4)
        XCTAssertTrue(focus.workspace === focused)
        XCTAssertTrue(Workspace.all.allSatisfy { isUserFacingWorkspace($0) })
        let identities = Set(Workspace.all.map(\.id))
        for _ in 0..<3 { Workspace.reconcileWorkspaceState() }
        XCTAssertEqual(Set(Workspace.all.map(\.id)), identities)
    }

    func testUnconfiguredHiddenEmptyWorkspacesAreCollected() {
        let occupied = focus.workspace
        _ = TestWindow.new(id: 8101, parent: occupied.rootTilingContainer)
        _ = Workspace.get(byName: "spare-one")
        _ = Workspace.get(byName: "spare-two")
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(Workspace.all, [occupied])
    }

    func testRemovingPersistenceKeepsOccupiedAndRequiredProjectSlots() {
        let occupied = focus.workspace
        _ = TestWindow.new(id: 8102, parent: occupied.rootTilingContainer)
        let project = createWorkspaceProject()
        config.persistentWorkspaces = ["spare"]
        Workspace.reconcileWorkspaceState()
        config.persistentWorkspaces = []
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(Workspace.all.count, 2)
        XCTAssertTrue(Workspace.all.contains(occupied))
        XCTAssertEqual(Workspace.all.filter { $0.projectId == project.id }.count, 1)
    }

    func testRequestedTemporaryBlankSurvivesUntilLeaving() {
        let occupied = focus.workspace
        _ = TestWindow.new(id: 8103, parent: occupied.rootTilingContainer)
        let blank = createBlankWorkspace(projectId: occupied.projectId, monitor: mainMonitor)
        _ = blank.focusWorkspace()
        Workspace.reconcileWorkspaceState()
        XCTAssertTrue(Workspace.all.contains(blank))
        _ = occupied.focusWorkspace()
        Workspace.reconcileWorkspaceState()
        XCTAssertFalse(Workspace.all.contains(blank))
    }

    func testHiddenAndMinimizedWindowsKeepTheirWorkspaces() {
        let hidden = Workspace.get(byName: "hidden")
        _ = TestWindow.new(id: 8104, parent: hidden.macOsNativeHiddenAppsWindowsContainer)
        let minimized = Workspace.get(byName: "minimized")
        let window = TestWindow.new(id: 8105, parent: macosMinimizedWindowsContainer)
        window.layoutReason = .macos(prevParentKind: .tilingContainer, prevWorkspaceName: minimized.name)
        Workspace.reconcileWorkspaceState()
        XCTAssertTrue(Workspace.all.contains(hidden))
        XCTAssertTrue(Workspace.all.contains(minimized))
    }

    func testEachDisplayHasADistinctWorkspaceWithoutPersistentSlots() {
        let rect = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        let first = TestMonitor(monitorAppKitNsScreenScreensId: 1, name: "First", rect: rect, visibleRect: rect, isMain: true)
        let secondRect = rect.copy(\.topLeftX, 1920)
        let second = TestMonitor(monitorAppKitNsScreenScreensId: 2, name: "Second", rect: secondRect, visibleRect: secondRect, isMain: false)
        setMonitorsForTests([first, second])
        Workspace.reconcileWorkspaceState()
        XCTAssertFalse(first.activeWorkspace === second.activeWorkspace)
        XCTAssertGreaterThanOrEqual(Workspace.all.count, 2)
    }

    func testPendingRestartAssignmentsDoNotKeepExtraEmptyWorkspaces() {
        let occupied = focus.workspace
        _ = TestWindow.new(id: 8201, parent: occupied.rootTilingContainer)
        let stale = Workspace.get(byName: "stale")
        let old = TestWindow.new(id: 8202, parent: stale.rootTilingContainer)
        old.restartIdentity = RestartWindowIdentity(bundleId: "test.app", pid: 123,
            launchDate: Date(timeIntervalSince1970: 1), title: "Old")
        let world = snapshotCurrentFrozenWorld()
        old.unbindFromParent()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: world, pending: nil))
        isWinMuxRuntimeReady = true
        XCTAssertTrue(workspaceHasPendingRestartWindows(stale.name))
        // While apps are still exposing their windows, the workspace waits for its saved one.
        runtime.recovery.lateRestartTreeDeadline = .now.addingTimeInterval(30)
        Workspace.reconcileWorkspaceState()
        XCTAssertTrue(workspaceHasPendingRestartWindows(stale.name))
        // Once that window has closed, it no longer keeps an extra empty workspace.
        runtime.recovery.lateRestartTreeDeadline = nil
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(Workspace.all, [occupied])
        XCTAssertFalse(workspaceHasPendingRestartWindows(stale.name))
    }

    func testCollectingEmptyAutomaticWorkspaceClosesNumberGap() {
        let occupied = focus.workspace
        occupied.markAsAutomaticallyNamed()
        occupied.stableWorkspaceNumber = 1
        _ = TestWindow.new(id: 8104, parent: occupied.rootTilingContainer)
        let empty = Workspace.get(byName: "empty")
        empty.markAsAutomaticallyNamed()
        empty.stableWorkspaceNumber = 2
        let survivor = Workspace.get(byName: "survivor")
        survivor.markAsAutomaticallyNamed()
        survivor.stableWorkspaceNumber = 3
        let window = TestWindow.new(id: 8105, parent: survivor.rootTilingContainer)

        Workspace.reconcileWorkspaceState()

        XCTAssertNil(Workspace.existing(byName: empty.name))
        XCTAssertEqual(automaticWorkspaceDisplayIndex(survivor, focusedWorkspace: occupied), 2)
        XCTAssertTrue(findDirectWorkspaceTarget(named: "2", from: occupied) === survivor)
        XCTAssertTrue(window.nodeWorkspace === survivor)
    }

    func testCollectingUnnumberedAutomaticDraftLeavesOccupiedAtItsPosition() {
        let occupied = focus.workspace
        occupied.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 8106, parent: occupied.rootTilingContainer)
        let draft = Workspace.get(byName: "unused-draft")
        draft.markAsAutomaticallyNamed()

        Workspace.reconcileWorkspaceState()

        XCTAssertNil(Workspace.existing(byName: draft.name))
        // Positional: the surviving occupied workspace is first in its project.
        XCTAssertEqual(automaticWorkspaceDisplayIndex(occupied, focusedWorkspace: occupied), 1)
    }

    func testCollectingNumberedSlotInFixedProjectRenumbersOccupiedPositionally() {
        let fixed = focus.workspace
        config.persistentWorkspaces = [fixed.name]
        let occupied = Workspace.get(byName: "numbered-survivor")
        occupied.markAsAutomaticallyNamed()
        occupied.stableWorkspaceNumber = 7
        _ = TestWindow.new(id: 8107, parent: occupied.rootTilingContainer)
        let empty = Workspace.get(byName: "numbered-empty")
        empty.markAsAutomaticallyNamed()
        empty.stableWorkspaceNumber = 2

        Workspace.reconcileWorkspaceState()

        XCTAssertNil(Workspace.existing(byName: empty.name))
        // Automatic-only numbering: occupied is the sole automatic workspace.
        XCTAssertEqual(automaticWorkspaceDisplayIndex(occupied, focusedWorkspace: fixed), 1)
    }

    func testExtraEmptyWorkspaceIsCollectedAfterLeaving() {
        let occupied = focus.workspace
        _ = TestWindow.new(id: 8203, parent: occupied.rootTilingContainer)
        let empty = Workspace.get(byName: "extra")
        _ = empty.focusWorkspace()
        _ = occupied.focusWorkspace()
        Workspace.reconcileWorkspaceState()
        XCTAssertNil(Workspace.existing(byName: empty.name))
        XCTAssertTrue(focus.workspace === occupied)
        XCTAssertTrue(mainMonitor.activeWorkspace === occupied)
    }
}
