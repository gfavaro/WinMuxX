@testable import AppBundle
import AppKit
import Common
import CoreGraphics
import XCTest

@MainActor extension WindowTabsTest {
    func testWorkspaceRevealLeavesFloatingWindowParkedDuringFullscreenLayout() {
        setUpWorkspacesForTests()
        let workspace = focus.workspace
        let tile = TestWindow.new(id: 9401, parent: workspace.rootTilingContainer)
        let floating = TestWindow.new(id: 9402, parent: workspace)
        tile.markAsMostRecentChild()
        tile.isFullscreen = true

        XCTAssertTrue(WindowPresentation(tile).revealsWithWorkspace(fullscreenTarget: workspace.fullscreenLayoutTarget))
        XCTAssertFalse(WindowPresentation(floating).revealsWithWorkspace(fullscreenTarget: workspace.fullscreenLayoutTarget))

        tile.isFullscreen = false
        XCTAssertTrue(WindowPresentation(floating).revealsWithWorkspace(fullscreenTarget: workspace.fullscreenLayoutTarget))
    }

    func testDialogsRevealDespiteFullscreenAndModalsNeverParkWithWorkspace() {
        setUpWorkspacesForTests()
        let workspace = focus.workspace
        let tile = TestWindow.new(id: 9406, parent: workspace.rootTilingContainer)
        let dialog = TestWindow.new(id: 9407, parent: workspace)
        let modal = TestWindow.new(id: 9408, parent: workspace)
        tile.markAsMostRecentChild()
        tile.isFullscreen = true
        dialog.axClassification = .dialog
        modal.axClassification = .modalDialog

        // Unlike the regular floating window above, dialogs/modals reveal even
        // while a fullscreen sibling is up: their apps are blocked on them.
        XCTAssertTrue(WindowPresentation(dialog).revealsWithWorkspace(fullscreenTarget: workspace.fullscreenLayoutTarget))
        XCTAssertTrue(WindowPresentation(modal).revealsWithWorkspace(fullscreenTarget: workspace.fullscreenLayoutTarget))

        let hidden = Workspace.get(byName: "other")
        XCTAssertFalse(hidden.isVisible)
        let hiddenModal = TestWindow.new(id: 9409, parent: hidden)
        hiddenModal.axClassification = .modalDialog
        let hiddenDialog = TestWindow.new(id: 9410, parent: hidden)
        hiddenDialog.axClassification = .dialog
        XCTAssertFalse(WindowPresentation(hiddenModal).parksWithWorkspace)
        XCTAssertTrue(WindowPresentation(hiddenDialog).parksWithWorkspace)
    }

    func testWorkspaceRevealSkipsInactiveTabsAndWindowsOutsideFullscreenTabGroup() {
        setUpWorkspacesForTests()
        let workspace = focus.workspace
        let tabs = TilingContainer(parent: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        let active = TestWindow.new(id: 9403, parent: tabs)
        let inactive = TestWindow.new(id: 9404, parent: tabs)
        let floating = TestWindow.new(id: 9405, parent: workspace)
        active.markAsMostRecentChild()
        active.isFullscreen = true

        let target = workspace.fullscreenLayoutTarget
        XCTAssertTrue(target === tabs)
        XCTAssertTrue(WindowPresentation(active).revealsWithWorkspace(fullscreenTarget: target))
        XCTAssertFalse(WindowPresentation(inactive).revealsWithWorkspace(fullscreenTarget: target))
        XCTAssertFalse(WindowPresentation(floating).revealsWithWorkspace(fullscreenTarget: target))
    }

    func testBlockingDialogRevealActivatesHiddenOwnerWorkspace() {
        setUpWorkspacesForTests()
        let hidden = Workspace.get(byName: "other")
        XCTAssertFalse(hidden.isVisible)
        let owner = TestWindow.new(id: 9411, parent: hidden.rootTilingContainer)

        revealWorkspaceForBlockingDialog(owner)

        XCTAssertTrue(hidden.isVisible)
        // Already visible: revealing again is a no-op, not a re-activation.
        revealWorkspaceForBlockingDialog(owner)
        XCTAssertTrue(hidden.isVisible)
    }

    func testMovedObservationRoutingForDragOriginsAndSubjects() {
        let cases: [(String, WindowDragSubject, TabDetachOrigin, Bool, Bool)] = [
            ("sidebar", .window, .window, true, true),
            ("detached tab", .window, .tabStrip, false, true),
            ("group body", .group, .window, false, true),
            ("window body", .window, .window, false, false),
        ]
        for (label, subject, origin, sidebar, ignored) in cases {
            XCTAssertEqual(shouldIgnoreMovedObsForManagedWindowDragSession(
                observedWindowId: 10, currentWindowId: 10, kind: .move,
                subject: subject, detachOrigin: origin, startedInSidebar: sidebar
            ), ignored, label)
        }
    }

    @MainActor
    func testSwapDestinationIsSuppressedForFloatingWindowSource() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let source = TestWindow.new(id: 1, parent: workspace)

        XCTAssertTrue(shouldSuppressSwapDestination(sourceWindow: source, subject: .window))
    }

    @MainActor
    func testSwapDestinationGateAllowsTiledWindowSource() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let source = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)

        XCTAssertFalse(shouldSuppressSwapDestination(sourceWindow: source, subject: .window))
    }

    @MainActor
    func testCrossWorkspaceBodyMovePreservesFloatingSourceLayout() {
        setUpWorkspacesForTests()
        let sourceWorkspace = Workspace.get(byName: "source")
        let source = TestWindow.new(id: 1, parent: sourceWorkspace)
        let targetWorkspace = Workspace.get(byName: "target")
        let target = TestWindow.new(id: 10, parent: targetWorkspace.rootTilingContainer)
        target.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 360, height: 240)

        applyWorkspaceMove(
            sourceNode: source,
            sourceWindow: source,
            mouseLocation: CGPoint(x: 50, y: 50),
            targetWorkspace: targetWorkspace,
        )

        XCTAssertTrue(source.parent === targetWorkspace)
        XCTAssertTrue(targetWorkspace.floatingWindows.contains(source))
        XCTAssertEqual(targetWorkspace.rootTilingContainer.children.count, 1)
        XCTAssertTrue(targetWorkspace.rootTilingContainer.children.first === target)
    }

    @MainActor
    func testWindowAndTabGroupTabInsertZonesUseSameTopBarShape() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let root = workspace.rootTilingContainer
        let window = TestWindow.new(id: 1, parent: root)
        window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 420, height: 280)

        let tabGroup = TilingContainer(parent: root, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        let tabGroupWindow = TestWindow.new(id: 2, parent: tabGroup)
        _ = TestWindow.new(id: 3, parent: tabGroup)
        tabGroup.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 420, height: 280)
        tabGroupWindow.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 34, width: 420, height: 246)

        let windowZone = window.tabDropZoneRect.orDie()
        let tabGroupZone = tabGroupWindow.tabDropZoneRect.orDie()
        let tabGroupRect = tabGroupWindow.lastAppliedLayoutPhysicalRect.orDie()

        XCTAssertEqual(windowZone.height, tabGroupZone.height)
        XCTAssertEqual(windowZone.minX, tabGroupZone.minX)
        XCTAssertEqual(windowZone.maxX, tabGroupZone.maxX)
        XCTAssertGreaterThanOrEqual(tabGroupZone.topLeftY, tabGroupRect.topLeftY)
        XCTAssertLessThanOrEqual(tabGroupZone.topLeftY, tabGroupRect.topLeftY + 6)
    }

    @MainActor
    func testTabInsertAndTopSplitIntentZonesTouchWithoutDeadBand() {
        setUpWorkspacesForTests()
        config.windowTabs.enabled = true
        let workspace = Workspace.get(byName: "tabs")
        let root = workspace.rootTilingContainer
        let window = TestWindow.new(id: 1, parent: root)
        window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 420, height: 280)

        let windowTabInteraction = window.tabDropInteractionRect.orDie()
        let windowTopSplitInteraction = window.stackSplitDropZoneRect(position: .above).orDie()

        XCTAssertEqual(windowTopSplitInteraction.minY, windowTabInteraction.maxY, accuracy: 0.001)
    }

    @MainActor
    func testTabGroupTabInsertAndTopSplitIntentZonesTouchWithoutDeadBand() {
        setUpWorkspacesForTests()
        config.windowTabs.enabled = true
        let workspace = Workspace.get(byName: "tabs")
        let root = workspace.rootTilingContainer
        let tabGroup = TilingContainer(parent: root, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        let active = TestWindow.new(id: 1, parent: tabGroup)
        let second = TestWindow.new(id: 2, parent: tabGroup)
        tabGroup.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 420, height: 280)
        active.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 34, width: 420, height: 246)
        second.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 34, width: 420, height: 246)

        let tabInteraction = tabGroup.windowTabDropInteractionRect.orDie()
        let topSplitInteraction = tabGroup.stackSplitDropZoneRect(position: .above).orDie()

        XCTAssertEqual(topSplitInteraction.minY, tabInteraction.maxY, accuracy: 0.001)
    }

    @MainActor
    func testFullscreenActiveTabHidesTabStrip() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let tabGroup = workspace.rootTilingContainer
        tabGroup.layout = .tabGroup
        let active = TestWindow.new(id: 1, parent: tabGroup)
        _ = TestWindow.new(id: 2, parent: tabGroup)
        tabGroup.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 420, height: 280)
        active.isFullscreen = true
        active.markAsMostRecentChild()

        XCTAssertTrue(tabGroup.usesWindowTabBehavior)
        XCTAssertFalse(tabGroup.showsWindowTabs)
        XCTAssertEqual(tabGroup.windowTabBarHeight, 0)
    }

    @MainActor
    func testFullscreenWindowInTabGroupHidesChromeAndCoversSiblingWindows() async throws {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let root = workspace.rootTilingContainer
        let tabGroup = TilingContainer(parent: root, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        let fullscreenWindow = TestWindow.new(id: 1, parent: tabGroup)
        let secondTab = TestWindow.new(id: 2, parent: tabGroup)
        let siblingWindow = TestWindow.new(id: 3, parent: root)

        fullscreenWindow.isFullscreen = true
        fullscreenWindow.markAsMostRecentChild()

        try await workspace.layoutWorkspace()

        XCTAssertNil(siblingWindow.lastAppliedLayoutPhysicalRect)
        XCTAssertNil(siblingWindow.lastAppliedLayoutVirtualRect)
        let groupRect = tabGroup.lastAppliedLayoutPhysicalRect.orDie()
        let expectedGroupRect = workspace.workspaceMonitor.visibleRectPaddedByOuterGaps
        XCTAssertEqual(groupRect.topLeftX, expectedGroupRect.topLeftX)
        XCTAssertEqual(groupRect.topLeftY, expectedGroupRect.topLeftY)
        XCTAssertEqual(groupRect.width, expectedGroupRect.width)
        XCTAssertEqual(groupRect.height, expectedGroupRect.height)
        XCTAssertNotNil(fullscreenWindow.lastAppliedLayoutPhysicalRect)
        let fullscreenRect = try await fullscreenWindow.getAxRect().orDie()
        let contentRect = fullscreenWindow.lastAppliedLayoutPhysicalRect.orDie()
        XCTAssertEqual(fullscreenRect.topLeftX, contentRect.topLeftX)
        XCTAssertEqual(fullscreenRect.topLeftY, contentRect.topLeftY)
        XCTAssertEqual(fullscreenRect.width, contentRect.width)
        XCTAssertEqual(fullscreenRect.height, contentRect.height)
        XCTAssertEqual(fullscreenRect.topLeftY, groupRect.topLeftY)

        secondTab.markAsMostRecentChild()
        try await workspace.layoutWorkspace()

        let secondTabRect = try await secondTab.getAxRect().orDie()
        let secondTabContentRect = secondTab.lastAppliedLayoutPhysicalRect.orDie()
        XCTAssertEqual(secondTabRect.topLeftX, secondTabContentRect.topLeftX)
        XCTAssertEqual(secondTabRect.topLeftY, secondTabContentRect.topLeftY)
        XCTAssertEqual(secondTabRect.width, secondTabContentRect.width)
        XCTAssertEqual(secondTabRect.height, secondTabContentRect.height)
        XCTAssertEqual(secondTabRect.topLeftY, groupRect.topLeftY)
        XCTAssertNil(fullscreenWindow.lastAppliedLayoutPhysicalRect)
    }

    @MainActor
    func testWorkspaceWithFullscreenWindowShowsNoTabStrips() async {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let root = workspace.rootTilingContainer
        let tabGroup = TilingContainer(parent: root, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        let fullscreenWindow = TestWindow.new(id: 1, parent: root)
        _ = TestWindow.new(id: 2, parent: tabGroup)
        _ = TestWindow.new(id: 3, parent: tabGroup)
        tabGroup.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 420, height: 280)
        fullscreenWindow.isFullscreen = true
        TrayMenuModel.shared.isEnabled = true

        await updateWindowTabModel()

        XCTAssertTrue(TrayMenuModel.shared.windowTabStrips.isEmpty)
    }

    @MainActor
    func testWorkspaceWithFullscreenTabGroupWindowShowsNoTabStrips() async {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let root = workspace.rootTilingContainer
        let tabGroup = TilingContainer(parent: root, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        let fullscreenWindow = TestWindow.new(id: 1, parent: tabGroup)
        _ = TestWindow.new(id: 2, parent: tabGroup)
        tabGroup.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 420, height: 280)
        fullscreenWindow.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 34, width: 420, height: 246)
        fullscreenWindow.isFullscreen = true
        TrayMenuModel.shared.isEnabled = true

        await updateWindowTabModel()

        XCTAssertTrue(TrayMenuModel.shared.windowTabStrips.isEmpty)
    }
}

@MainActor extension WindowTabsTest {
    func testAccordionNamesAndSavedStateBecomeTabGroups() throws {
        XCTAssertEqual("tabbed".parseLayout(), .tabGroup)
        XCTAssertEqual("accordion".parseLayout(), .tabGroup, "Configs naming the removed accordion keep loading")
        XCTAssertEqual("stacked".parseLayout(), .tabGroup)
        XCTAssertEqual(try JSONDecoder().decode(Layout.self, from: Data(#""accordion""#.utf8)), .tabGroup,
            "Saved state from before the removal restores as a tab group")
        XCTAssertEqual(try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(Layout.tabGroup)), .tabGroup)
        XCTAssertThrowsError(try JSONDecoder().decode(Layout.self, from: Data(#""diagonal""#.utf8)))
    }
}
