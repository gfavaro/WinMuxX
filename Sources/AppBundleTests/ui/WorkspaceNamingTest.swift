@testable import AppBundle
import AppKit
import Common
import XCTest

struct WorkspaceNamingTestMonitor: Monitor {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool

    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
}

@MainActor
final class WorkspaceNamingTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testAutomaticWorkspacesUsePresentationIndexAndExplicitNamesShowVerbatim() async {
        let first = Workspace.get(byName: "1")
        first.markAsAutomaticallyNamed()
        let second = Workspace.get(byName: "2")
        let third = Workspace.get(byName: "legacy-name")
        for (index, workspace) in [first, second, third].enumerated() {
            _ = TestWindow.new(id: UInt32(9700 + index), parent: workspace.rootTilingContainer)
        }
        _ = first.focusWorkspace()
        XCTAssertEqual([first, second, third].map { workspaceDisplayName($0.name) },
            ["Workspace 1", "2", "legacy-name"])
        let rows = await buildWorkspaceSidebarWorkspaceViewModels(currentFocus: focus, workspaceLabels: [:], availableMonitors: monitors)
        let ids = Set([first.name, second.name, third.name])
        XCTAssertEqual(rows.filter { ids.contains($0.name) }.map(\.displayName),
            ["Workspace 1", "Workspace 2", "legacy-name"])
        XCTAssertTrue(rows.filter { ids.contains($0.name) }.allSatisfy(\.isGeneratedName))
        let paletteItem = await makeSwitcherPaletteItem(window: second.allLeafWindowsRecursive[0],
            workspaceName: second.name, focusedWindowId: nil)
        XCTAssertEqual(paletteItem.workspaceTitle, "Workspace 2")
        config.workspaceSidebar.workspaceLabels[second.name] = "2"
        // Numeric-only labels are ignored: explicit names still show verbatim.
        XCTAssertEqual(workspaceDisplayName(second.name), "2")
        let empty = Workspace.get(byName: "empty-legacy")
        XCTAssertEqual(workspaceDefaultDisplayName(empty.name), "empty-legacy")
    }

    func testExplicitLetterWorkspaceKeepsItsIdentity() async throws {
        let source = focus.workspace
        let letter = Workspace.get(byName: "B")
        let window = TestWindow.new(id: 9714, parent: source.rootTilingContainer)
        _ = TestWindow.new(id: 9715, parent: letter.rootTilingContainer)
        _ = window.focusWindow()

        XCTAssertEqual(workspaceTitle(workspaceDisplayName(letter.name)), "Workspace B")
        XCTAssertNil(automaticWorkspaceDisplayIndex(letter, focusedWorkspace: source))

        let sent = try await parseCommand("move-node-to-workspace B").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(sent.exitCode, 0)
        XCTAssertTrue(window.nodeWorkspace === letter)
        let went = try await parseCommand("workspace B").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(went.exitCode, 0)
        XCTAssertTrue(focus.workspace === letter)
    }

    func testExplicitNameUntilCustomLabelIsSet() async {
        let workspace = Workspace.get(byName: "5")
        _ = TestWindow.new(id: 9713, parent: workspace.rootTilingContainer)
        let (shortcutConfig, errors) = parseConfig(
            """
            [mode.main.binding]
                alt-b = 'workspace 5'
                alt-shift-m = 'move-node-to-workspace 5'
            """,
        )
        XCTAssertTrue(errors.descriptions.isEmpty)
        config.modes = shortcutConfig.modes

        XCTAssertEqual(workspaceDisplayName(workspace.name), "5") // Explicit names show verbatim; bindings never rename.
        XCTAssertEqual(sidebarWorkspaceDisplayName(workspace.name, labels: [:], displayIndex: 5), "Workspace 5")
        XCTAssertEqual(workspaceNavigationShortcut(workspace)?.notation, "alt-b")
        config.workspaceSidebar.workspaceLabels[workspace.name] = "Browser"
        XCTAssertEqual(workspaceDisplayName(workspace.name), "Browser")
        XCTAssertEqual(sidebarWorkspaceDisplayName(workspace.name, labels: [workspace.name: "Browser"], displayIndex: 5), "Browser")
    }

    func testRenamedWorkspaceRetainsTomlLabelWhileFallbackTracksRemovalAndOrder() throws {
        let first = Workspace.get(byName: "1")
        let second = Workspace.get(byName: "2")
        let third = Workspace.get(byName: "legacy-name")
        let oldWindow = TestWindow.new(id: 9710, parent: first.rootTilingContainer)
        _ = TestWindow.new(id: 9711, parent: second.rootTilingContainer)
        _ = TestWindow.new(id: 9712, parent: third.rootTilingContainer)
        _ = second.focusWorkspace()
        try renameWorkspaceForSidebar(workspaceName: third.name, displayName: "Browser")
        oldWindow.unbindFromParent()
        removeWorkspaceFromRegistry(first, forgetLabel: true)
        XCTAssertEqual(workspaceDisplayName(second.name), "2")
        XCTAssertEqual(workspaceDefaultDisplayName(third.name), "legacy-name")
        XCTAssertEqual(workspaceDisplayName(third.name), "Browser")
        runtime.workspaces.projectsById[third.projectId]?.workspaceOrder = [third.id, second.id]
        XCTAssertEqual(workspaceDefaultDisplayName(third.name), "legacy-name")
        XCTAssertEqual(workspaceDisplayName(third.name), "Browser")
        try resetWorkspaceSidebarName(workspaceName: third.name)
        XCTAssertEqual(workspaceDisplayName(third.name), "legacy-name")
        XCTAssertEqual(second.name, "2")
        XCTAssertEqual(third.name, "legacy-name")
    }

    func testFixedWorkspacesAllowOnlyOneAdjacentTransientBlank() throws {
        config.persistentWorkspaces = ["1", "2", "3", "4", "5"]
        materializePersistedWorkspaces()
        let fixed = Workspace.get(byName: "5")
        _ = fixed.focusWorkspace()
        let blank = try XCTUnwrap(createAdjacentTransientBlankWorkspaceIfAllowed(named: "6", from: fixed))
        _ = blank.focusWorkspace()
        // Automatic numbering counts automatics only: the blank is the
        // sole automatic workspace, so it displays as 1 (upstream model).
        XCTAssertEqual(workspaceDefaultDisplayName(blank.name), "Workspace 1")
        XCTAssertNil(createAdjacentTransientBlankWorkspaceIfAllowed(named: "7", from: blank))
        _ = fixed.focusWorkspace()
        Workspace.reconcileWorkspaceState()
        XCTAssertNil(Workspace.existing(byName: blank.name))
        XCTAssertEqual(userFacingWorkspaces(Workspace.all).map(\.name).sorted(), ["1", "2", "3", "4", "5"])
    }

    func testFixedWorkspaceNumbersRemainStableAlongsideAutomaticWorkspaces() {
        config.persistentWorkspaces = ["1", "2", "3", "4", "5"]
        materializePersistedWorkspaces()
        Workspace.get(byName: "2").markAsAutomaticallyNamed()
        let extra = Workspace.get(byName: "7")
        extra.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 900, parent: extra.rootTilingContainer)
        _ = Workspace.get(byName: "1").focusWorkspace()
        for number in 1...5 {
            let workspace = Workspace.get(byName: String(number))
            XCTAssertEqual(workspaceDefaultDisplayName(workspace.name), "Workspace \(number)")
        }
        // Automatic numbering counts automatics only ("2" and extra here).
        XCTAssertEqual(workspaceDefaultDisplayName(extra.name), "Workspace 2")
        Workspace.reconcileWorkspaceState()
        XCTAssertTrue((1...5).allSatisfy { Workspace.existing(byName: String($0)) != nil })
    }

    func testSidebarNumbersIncludeEmptyPersistentWorkspaces() {
        config.persistentWorkspaces = ["1", "2"]
        materializePersistedWorkspaces()
        let first = Workspace.get(byName: "1")
        let second = Workspace.get(byName: "2")
        let third = Workspace.get(byName: "4")
        for workspace in [first, second, third] { workspace.markAsAutomaticallyNamed() }
        _ = TestWindow.new(id: 9001, parent: third.rootTilingContainer)
        _ = first.focusWorkspace()
        Workspace.reconcileWorkspaceState()

        XCTAssertTrue(isUserFacingWorkspace(first, focusedWorkspace: focus.workspace))
        XCTAssertTrue(isUserFacingWorkspace(second, focusedWorkspace: focus.workspace))
        XCTAssertEqual([first, second, third].map {
            sidebarWorkspaceDisplayName(
                $0.name, labels: [:],
                displayIndex: automaticWorkspaceDisplayIndex($0, focusedWorkspace: focus.workspace)
            )
        }, ["Workspace 1", "Workspace 2", "Workspace 3"])
        XCTAssertTrue(first.isConfiguredPersistent)
        XCTAssertTrue(second.isConfiguredPersistent)
    }

    func testSanitizedWorkspaceSidebarHoveredWorkspaceNameClearsDeadWorkspaceReferences() {
        let sanitized = sanitizedWorkspaceSidebarHoveredWorkspaceName(
            visibleWorkspaceNames: ["live"],
            hoveredWorkspaceName: "dead",
        )

        XCTAssertNil(sanitized)
    }

    func testSanitizedWorkspaceSidebarHoveredWorkspaceNameKeepsLiveHoverState() {
        let sanitized = sanitizedWorkspaceSidebarHoveredWorkspaceName(
            visibleWorkspaceNames: ["live"],
            hoveredWorkspaceName: "live",
        )

        XCTAssertEqual(sanitized, "live")
    }

    func testAutomaticNumericWorkspaceDisplayNamesCompactLiveWorkspaceSet() {
        let first = Workspace.get(byName: "3")
        first.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 1, parent: first.rootTilingContainer)
        let second = Workspace.get(byName: "7")
        second.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 2, parent: second.rootTilingContainer)

        _ = first.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(first.name), "Workspace 1")
        XCTAssertEqual(workspaceDisplayName(second.name), "Workspace 2")
    }

    func testAutomaticWorkspaceDisplayNamesFollowProjectOrderInsteadOfRawNameSort() {
        let first = Workspace.get(byName: "10")
        first.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 201, parent: first.rootTilingContainer)
        let second = Workspace.get(byName: "2")
        second.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 202, parent: second.rootTilingContainer)

        XCTAssertEqual(
            orderedUserFacingWorkspaces(in: first.projectId, focusedWorkspace: focus.workspace)
                .filter(\.usesAutomaticDisplayName)
                .map(\.name),
            ["10", "2"],
        )
        _ = first.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(first.name), "Workspace 1")
        XCTAssertEqual(workspaceDisplayName(second.name), "Workspace 2")
    }

    func testReconcileRepairsMissingProjectWorkspaceIndex() {
        let first = Workspace.get(byName: "1")
        first.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 211, parent: first.rootTilingContainer)
        let second = Workspace.get(byName: "2")
        second.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 212, parent: second.rootTilingContainer)

        var project = runtime.workspaces.projectsById[first.projectId].orDie()
        project.workspaceOrder = [first.id]
        runtime.workspaces.projectsById[first.projectId] = project

        Workspace.reconcileWorkspaceState()

        XCTAssertEqual(
            orderedUserFacingWorkspaces(in: first.projectId, focusedWorkspace: focus.workspace)
                .filter(\.usesAutomaticDisplayName)
                .map(\.name),
            ["1", "2"],
        )
        XCTAssertEqual(workspaceDisplayName(second.name), "Workspace 2")
    }

    func testNextAutomaticWorkspaceRawNameReusesLowestNumericGap() {
        let first = Workspace.get(byName: "1")
        first.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 208, parent: first.rootTilingContainer)
        let thirdRaw = Workspace.get(byName: "3")
        thirdRaw.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 209, parent: thirdRaw.rootTilingContainer)

        XCTAssertEqual(nextAutomaticWorkspaceName(for: mainMonitor), "2")
    }

    func testAnAssignmentReservesItsNameOnlyForOtherDisplaysWhileItsDisplayIsConnected() {
        config.workspaceToMonitorForceAssignment["1"] = [.sequenceNumber(2)]
        XCTAssertEqual(nextAutomaticWorkspaceName(for: mainMonitor), "1", "Its display is not connected")
        let main = WorkspaceNamingTestMonitor(
            monitorAppKitNsScreenScreensId: 1,
            name: "Left",
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            isMain: true,
        )
        let secondary = WorkspaceNamingTestMonitor(
            monitorAppKitNsScreenScreensId: 2,
            name: "Right",
            rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            isMain: false,
        )
        setMonitorsForTests([main, secondary])
        defer { setMonitorsForTests(nil) }
        XCTAssertEqual(nextAutomaticWorkspaceName(for: main), "2", "A fallback named 1 could not show on main")
        XCTAssertEqual(nextAutomaticWorkspaceName(for: secondary), "1")
    }

    func testAutomaticNumericWorkspaceDisplayNamesCompactWithoutRenamingWorkspaceIds() {
        let first = Workspace.get(byName: "1")
        first.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 6, parent: first.rootTilingContainer)
        let second = Workspace.get(byName: "3")
        second.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 7, parent: second.rootTilingContainer)

        Workspace.reconcileWorkspaceState()

        XCTAssertEqual(first.name, "1")
        XCTAssertEqual(second.name, "3")
        _ = first.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(first.name), "Workspace 1")
        XCTAssertEqual(workspaceDisplayName(second.name), "Workspace 2")
        XCTAssertTrue(Workspace.existing(byName: "3") === second)
    }

    func testDeletingAWorkspaceNeverFallsBackToOneShowingOnAnotherDisplay() throws {
        // WinMux issue #45: two displays, workspace 2 on the secondary, delete 3 on the main.
        let main = WorkspaceNamingTestMonitor(monitorAppKitNsScreenScreensId: 1, name: "Main",
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080), isMain: true)
        let secondary = WorkspaceNamingTestMonitor(monitorAppKitNsScreenScreensId: 2, name: "Secondary",
            rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080), isMain: false)
        setMonitorsForTests([main, secondary])
        let two = Workspace.get(byName: "2")
        _ = TestWindow.new(id: 211, parent: two.rootTilingContainer)
        let three = Workspace.get(byName: "3")
        XCTAssertTrue(secondary.setActiveWorkspace(two))
        XCTAssertTrue(main.setActiveWorkspace(three))
        _ = three.focusWorkspace()

        let fallback = workspaceFallbackForDeletion(excluding: three, projectId: three.projectId, monitor: main)
        XCTAssertFalse(fallback === two, "2 is showing on the secondary display")
        try deleteWorkspaceForSidebar(workspaceName: three.name)

        XCTAssertNil(Workspace.existing(byName: "3"))
        XCTAssertTrue(runtime.workspaces.visibleWorkspace(for: secondary) === two, "The secondary keeps showing 2")
    }

    func testDeletingMiddleAutomaticWorkspaceRenumbersSurvivorsPositionally() throws {
        let first = Workspace.get(byName: "10")
        first.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 203, parent: first.rootTilingContainer)
        let deleted = Workspace.get(byName: "2")
        deleted.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 204, parent: deleted.rootTilingContainer)
        let third = Workspace.get(byName: "7")
        third.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 205, parent: third.rootTilingContainer)

        try deleteWorkspaceForSidebar(workspaceName: deleted.name)

        XCTAssertNil(Workspace.existing(byName: deleted.name))
        XCTAssertEqual(
            orderedUserFacingWorkspaces(in: first.projectId, focusedWorkspace: focus.workspace)
                .filter(\.usesAutomaticDisplayName)
                .map(\.name),
            ["10", "7"],
        )
        _ = first.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(first.name), "Workspace 1")
        XCTAssertEqual(workspaceDisplayName(third.name), "Workspace 2")
    }

    func testDeletingRestoredWorkspaceFiveRenumbersSixToFiveInSidebar() async throws {
        config.persistentWorkspaces = []
        let workspaces = (1...6).map { number in
            let workspace = Workspace.get(byName: String(number))
            workspace.markAsAutomaticallyNamed()
            workspace.restoredDisplayIndex = number
            _ = TestWindow.new(id: UInt32(9500 + number), parent: workspace.rootTilingContainer)
            return workspace
        }
        _ = workspaces[0].focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(workspaces[5].name), "Workspace 6")

        try deleteWorkspaceForSidebar(workspaceName: workspaces[4].name)

        let rows = await buildWorkspaceSidebarWorkspaceViewModels(
            currentFocus: focus, workspaceLabels: [:], availableMonitors: monitors
        )
        let survivingNames = Set(workspaces.filter { $0 !== workspaces[4] }.map(\.name))
        XCTAssertEqual(rows.filter { survivingNames.contains($0.name) }.map(\.displayName),
                       ["Workspace 1", "Workspace 2", "Workspace 3", "Workspace 4", "Workspace 5"])
        XCTAssertEqual(workspaceDisplayName(workspaces[5].name), "Workspace 5")
        XCTAssertTrue(Workspace.existing(byName: "6") === workspaces[5])
    }

    func testDeletingWorkspaceRenumbersSurvivorPositionally() throws {
        let deleted = Workspace.get(byName: "10")
        deleted.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 206, parent: deleted.rootTilingContainer)
        let survivor = Workspace.get(byName: "2")
        survivor.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 207, parent: survivor.rootTilingContainer)
        try deleteWorkspaceForSidebar(workspaceName: deleted.name)

        XCTAssertEqual(survivor.name, "2")
        _ = survivor.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(survivor.name), "Workspace 1")
        XCTAssertNil(config.workspaceSidebar.workspaceLabels[survivor.name])
    }

    func testAutomaticWorkspaceDisplayNameCompactionPreservesFocus() {
        let first = Workspace.get(byName: "1")
        first.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 8, parent: first.rootTilingContainer)
        let focused = Workspace.get(byName: "3")
        focused.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 9, parent: focused.rootTilingContainer)
        _ = focused.focusWorkspace()

        Workspace.reconcileWorkspaceState()

        XCTAssertEqual(focused.name, "3")
        XCTAssertEqual(workspaceDisplayName(focused.name), "Workspace 2")
        XCTAssertTrue(focus.workspace === focused)
    }

    func testAutomaticDraftWorkspaceDisplayNamesCompactLiveWorkspaceSet() {
        let first = Workspace.get(byName: "__sidebar_draft_workspace_1")
        first.markAsSidebarManaged()
        _ = TestWindow.new(id: 3, parent: first.rootTilingContainer)
        let second = Workspace.get(byName: "__sidebar_draft_workspace_3")
        second.markAsSidebarManaged()
        _ = TestWindow.new(id: 4, parent: second.rootTilingContainer)

        _ = first.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(first.name), "Workspace 1")
        XCTAssertEqual(workspaceDisplayName(second.name), "Workspace 2")
    }

    func testSidebarWorkspaceCreationUsesAutomaticWorkspaceName() {
        let first = Workspace.get(byName: "1")
        first.markAsAutomaticallyNamed()
        let window = TestWindow.new(id: 5, parent: first.rootTilingContainer)
        _ = first.focusWorkspace()

        XCTAssertTrue(createWorkspaceFromSidebarDrag(sourceNode: window, sourceWindow: window))
        XCTAssertNotNil(Workspace.existing(byName: "2"))
        XCTAssertNil(Workspace.existing(byName: "__sidebar_draft_workspace_1"))
        XCTAssertEqual(focus.workspace.name, "1")
    }

    func testAutomaticWorkspaceDisplayNamesAreGlobalWithinProjectAcrossDisplays() {
        let main = WorkspaceNamingTestMonitor(
            monitorAppKitNsScreenScreensId: 1,
            name: "Main",
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            isMain: true,
        )
        let secondary = WorkspaceNamingTestMonitor(
            monitorAppKitNsScreenScreensId: 2,
            name: "Secondary",
            rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            isMain: false,
        )
        setMonitorsForTests([main, secondary])

        let mainWorkspace = Workspace.get(byName: "1")
        mainWorkspace.markAsAutomaticallyNamed()
        mainWorkspace.seedMonitorIfNeeded(main)
        _ = TestWindow.new(id: 10, parent: mainWorkspace.rootTilingContainer)
        let secondaryWorkspace = Workspace.get(byName: "2")
        secondaryWorkspace.markAsAutomaticallyNamed()
        secondaryWorkspace.seedMonitorIfNeeded(secondary)
        _ = TestWindow.new(id: 11, parent: secondaryWorkspace.rootTilingContainer)

        _ = mainWorkspace.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(mainWorkspace.name), "Workspace 1")
        XCTAssertEqual(workspaceDisplayName(secondaryWorkspace.name), "Workspace 2")
        XCTAssertEqual(mainWorkspace.projectId, workspaceProjectDefaultId)
        XCTAssertEqual(secondaryWorkspace.projectId, workspaceProjectDefaultId)
    }

    func testProjectsOwnSeparateWorkspaceSetsOnTheSameDisplay() {
        let defaultWorkspace = Workspace.get(byName: "1")
        defaultWorkspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 12, parent: defaultWorkspace.rootTilingContainer)
        let project = createWorkspaceProject()
        let projectWorkspace = Workspace.get(byName: nextAutomaticWorkspaceName(for: mainMonitor))
        projectWorkspace.markAsAutomaticallyNamed()
        projectWorkspace.assignProject(project.id)
        projectWorkspace.seedMonitorIfNeeded(mainMonitor)
        _ = TestWindow.new(id: 13, parent: projectWorkspace.rootTilingContainer)

        XCTAssertNotEqual(defaultWorkspace.projectId, projectWorkspace.projectId)
        _ = defaultWorkspace.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(defaultWorkspace.name), "Workspace 1")
        XCTAssertEqual(workspaceDisplayName(projectWorkspace.name), "Workspace 1")
    }

    func testWorkspaceSidebarRenameUsesDisplayLabelWithoutRenamingWorkspaceIdentity() throws {
        let workspace = Workspace.get(byName: "1")
        workspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 14, parent: workspace.rootTilingContainer)

        try renameWorkspaceForSidebar(workspaceName: workspace.name, displayName: "Code")

        XCTAssertEqual(workspace.name, "1")
        XCTAssertEqual(workspaceDisplayName(workspace.name), "Code")
        XCTAssertEqual(config.workspaceSidebar.workspaceLabels[workspace.name], "Code")
        XCTAssertTrue(Workspace.existing(byName: "1") === workspace)
        XCTAssertNil(Workspace.existing(byName: "Code"))
    }

    func testResettingWorkspaceNameFromSidebarUsesDefaultDisplayName() throws {
        let workspace = Workspace.get(byName: "1")
        workspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 114, parent: workspace.rootTilingContainer)
        try renameWorkspaceForSidebar(workspaceName: workspace.name, displayName: "Code")

        try resetWorkspaceSidebarName(workspaceName: workspace.name)

        XCTAssertEqual(workspace.name, "1")
        _ = workspace.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(workspace.name), "Workspace 1")
        XCTAssertNil(config.workspaceSidebar.workspaceLabels[workspace.name])
    }

    func testRenamingWorkspaceToDefaultDisplayNameClearsLabel() throws {
        let workspace = Workspace.get(byName: "1")
        workspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 214, parent: workspace.rootTilingContainer)
        _ = workspace.focusWorkspace()
        try renameWorkspaceForSidebar(workspaceName: workspace.name, displayName: "Code")

        try renameWorkspaceForSidebar(workspaceName: workspace.name, displayName: "Workspace 1")

        XCTAssertEqual(workspace.name, "1")
        XCTAssertEqual(workspaceDisplayName(workspace.name), "Workspace 1")
        XCTAssertNil(config.workspaceSidebar.workspaceLabels[workspace.name])
    }

    // Regression: an unchanged-number rename commit (outside click with the
    // editor text untouched, or stray digits captured by the editor) stored
    // a numeric label like "7" on an automatic workspace. Numeric-only text
    // is a reset in the rename writer, and a numeric label that reaches the
    // config by hand is ignored at display — numbers alone never label.
    func testRenamingAutomaticWorkspacesToNumericTextClearsLabelsAndStoredNumericLabelIsIgnored() throws {
        for name in ["1", "2", "3"] {
            let workspace = Workspace.get(byName: name)
            workspace.markAsAutomaticallyNamed()
            _ = TestWindow.new(id: UInt32(300 + (Int(name) ?? 0)), parent: workspace.rootTilingContainer)
            _ = workspace.focusWorkspace()

            try renameWorkspaceForSidebar(workspaceName: name, displayName: "7")
            XCTAssertNil(config.workspaceSidebar.workspaceLabels[name], "numeric rename must not store a label for \(name)")
            XCTAssertEqual(workspaceDisplayName(name), "Workspace \(name)")

            // A stored numeric label (hand-edited configs) is ignored at display.
            config.workspaceSidebar.workspaceLabels[name] = "9"
            XCTAssertEqual(workspaceDisplayName(name), "Workspace \(name)")
            XCTAssertEqual(sidebarWorkspaceDisplayName(name, labels: config.workspaceSidebar.workspaceLabels), "Workspace \(name)")
            config.workspaceSidebar.workspaceLabels[name] = nil
        }
    }

    func testRenamingAutomaticWorkspaceToItsOwnNameClearsLabel() throws {
        let workspace = Workspace.get(byName: "1")
        workspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 214, parent: workspace.rootTilingContainer)
        _ = workspace.focusWorkspace()
        try renameWorkspaceForSidebar(workspaceName: workspace.name, displayName: "Code")
        XCTAssertEqual(config.workspaceSidebar.workspaceLabels[workspace.name], "Code")

        try renameWorkspaceForSidebar(workspaceName: workspace.name, displayName: workspace.name)

        XCTAssertNil(config.workspaceSidebar.workspaceLabels[workspace.name])
        XCTAssertEqual(workspaceDisplayName(workspace.name), "Workspace 1")
    }

    func testWorkspaceRenameRejectsEmptyDisplayName() throws {
        let workspace = Workspace.get(byName: "1")
        workspace.markAsAutomaticallyNamed()

        XCTAssertThrowsError(try renameWorkspaceForSidebar(workspaceName: workspace.name, displayName: "  "))
        XCTAssertNil(config.workspaceSidebar.workspaceLabels[workspace.name])
    }

    func testDeletingWorkspaceKeepsStableWorkspaceIdsAndRenumbersPositionally() throws {
        let first = Workspace.get(byName: "1")
        first.markAsAutomaticallyNamed()
        let firstWindow = TestWindow.new(id: 15, parent: first.rootTilingContainer)
        let second = Workspace.get(byName: "2")
        second.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 16, parent: second.rootTilingContainer)
        try renameWorkspaceForSidebar(workspaceName: first.name, displayName: "Code")

        try deleteWorkspaceForSidebar(workspaceName: first.name)

        XCTAssertNil(Workspace.existing(byName: "1"))
        XCTAssertTrue(Workspace.existing(byName: "2") === second)
        XCTAssertTrue(firstWindow.nodeWorkspace === second)
        _ = second.focusWorkspace()
        XCTAssertEqual(workspaceDisplayName(second.name), "Workspace 1")
        XCTAssertNil(config.workspaceSidebar.workspaceLabels[first.name])
    }

    func testDeletingFocusedWorkspaceFocusesNextClosestWorkspace() throws {
        let first = Workspace.get(byName: "1")
        first.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 115, parent: first.rootTilingContainer)
        let deleted = Workspace.get(byName: "2")
        deleted.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 116, parent: deleted.rootTilingContainer)
        let next = Workspace.get(byName: "3")
        next.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 117, parent: next.rootTilingContainer)
        _ = deleted.focusWorkspace()

        try deleteWorkspaceForSidebar(workspaceName: deleted.name)

        XCTAssertTrue(focus.workspace === next)
        XCTAssertTrue(Workspace.existing(byName: "3") === next)
    }

    func testDeletingLastFocusedWorkspaceFocusesPreviousClosestWorkspace() throws {
        let previous = Workspace.get(byName: "1")
        previous.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 118, parent: previous.rootTilingContainer)
        let deleted = Workspace.get(byName: "2")
        deleted.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 119, parent: deleted.rootTilingContainer)
        _ = deleted.focusWorkspace()

        try deleteWorkspaceForSidebar(workspaceName: deleted.name)

        XCTAssertTrue(focus.workspace === previous)
        XCTAssertTrue(Workspace.existing(byName: "1") === previous)
    }

    func testRenamingAndDeletingProjectKeepsFallbackWorkspaces() throws {
        let defaultWorkspace = Workspace.get(byName: "1")
        defaultWorkspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 17, parent: defaultWorkspace.rootTilingContainer)
        _ = defaultWorkspace.focusWorkspace()
        Workspace.reconcileWorkspaceState()
        let project = createWorkspaceProject()
        let projectWorkspace = Workspace.get(byName: "2")
        projectWorkspace.markAsAutomaticallyNamed()
        projectWorkspace.assignProject(project.id)
        projectWorkspace.seedMonitorIfNeeded(mainMonitor)
        let projectWindow = TestWindow.new(id: 18, parent: projectWorkspace.rootTilingContainer)

        try renameWorkspaceProject(project.id, displayName: "Work")
        try deleteWorkspaceProject(project.id)

        XCTAssertFalse(workspaceProjects().contains { $0.id == project.id })
        XCTAssertNil(Workspace.existing(byName: projectWorkspace.name))
        XCTAssertTrue(projectWindow.nodeWorkspace === defaultWorkspace)
        XCTAssertEqual(defaultWorkspace.projectId, workspaceProjectDefaultId)
    }

    func testClosingProjectWindowsDeletesProjectWithoutMovingWindowsToFallback() async throws {
        let defaultWorkspace = Workspace.get(byName: "1")
        defaultWorkspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 217, parent: defaultWorkspace.rootTilingContainer)
        let project = createWorkspaceProject()
        let projectWorkspace = Workspace.get(byName: "2")
        projectWorkspace.markAsAutomaticallyNamed()
        projectWorkspace.assignProject(project.id)
        projectWorkspace.seedMonitorIfNeeded(mainMonitor)
        let projectWindow = TestWindow.new(id: 218, parent: projectWorkspace.rootTilingContainer)
        config.workspaceSidebar.projectLabels[project.id.rawValue] = "Temporary"
        config.workspaceSidebar.projectColors[project.id.rawValue] = "#60A5FA"

        try await deleteWorkspaceProjectFromSidebar(project.id)

        XCTAssertFalse(workspaceProjects().contains { $0.id == project.id })
        XCTAssertNil(Workspace.existing(byName: projectWorkspace.name))
        XCTAssertNil(projectWindow.nodeWorkspace)
        XCTAssertFalse(defaultWorkspace.allLeafWindowsRecursive.contains(projectWindow))
        XCTAssertNil(config.workspaceSidebar.projectLabels[project.id.rawValue])
        XCTAssertNil(config.workspaceSidebar.projectColors[project.id.rawValue])
    }

    func testCreatedProjectPersistsIdentityAndDeleteRemovesPersistedIdentity() throws {
        let project = createWorkspaceProject()

        XCTAssertEqual(config.workspaceSidebar.projectLabels[project.id.rawValue], project.id.rawValue)
        try renameWorkspaceProject(project.id, displayName: "Work")
        XCTAssertEqual(config.workspaceSidebar.projectLabels[project.id.rawValue], "Work")
        config.workspaceSidebar.projectColors[project.id.rawValue] = "#60A5FA"
        try deleteWorkspaceProject(project.id)

        XCTAssertNil(config.workspaceSidebar.projectLabels[project.id.rawValue])
        XCTAssertNil(config.workspaceSidebar.projectColors[project.id.rawValue])
        XCTAssertFalse(workspaceProjects().contains { $0.id == project.id })
        XCTAssertNil(runtime.workspaces.projectsById[WorkspaceProjectId("Work")])
    }

    func testPersistedProjectLabelMaterializesProject() {
        config.workspaceSidebar.projectLabels["project-7"] = "Research"

        let project = workspaceProjects().first { $0.id == "project-7" }

        XCTAssertEqual(project?.name, "Research")
        XCTAssertTrue(canDeleteWorkspaceProject("project-7"))
    }

    func testPersistedProjectMaterializesWithEmptyWorkspace() {
        let originalFocus = focus.workspace
        let projectId = WorkspaceProjectId("project-empty")
        config.workspaceSidebar.projectLabels[projectId.rawValue] = "Empty Project"

        _ = workspaceProjects()

        let projectWorkspaces = Workspace.all.filter { $0.projectId == projectId }
        XCTAssertEqual(projectWorkspaces.count, 1)
        XCTAssertTrue(projectWorkspaces[0].isEffectivelyEmpty)
        XCTAssertEqual(focus.workspace, originalFocus)
    }

    func testCreatedProjectStartsWithEmptyWorkspace() {
        let originalFocus = focus.workspace

        let project = createWorkspaceProject()

        let projectWorkspaces = Workspace.all.filter { $0.projectId == project.id }
        XCTAssertEqual(projectWorkspaces.count, 1)
        XCTAssertTrue(projectWorkspaces[0].isEffectivelyEmpty)
        XCTAssertEqual(focus.workspace, originalFocus)
    }

    func testProjectCreationUsesUniqueIds() throws {
        let first = createWorkspaceProject()
        let second = createWorkspaceProject()

        XCTAssertEqual(first.id, "project-1")
        XCTAssertEqual(second.id, "project-2")
        XCTAssertEqual(workspaceProjects().map(\.id).filter { $0.hasPrefix("project-") }.sorted(), ["project-1", "project-2"])
    }

    func testProjectCreationAppendsAfterDeletedMiddleProject() throws {
        let first = createWorkspaceProject()
        let second = createWorkspaceProject()
        let third = createWorkspaceProject()

        try deleteWorkspaceProject(second.id)
        let fourth = createWorkspaceProject()

        XCTAssertEqual(first.id, "project-1")
        XCTAssertEqual(second.id, "project-2")
        XCTAssertEqual(third.id, "project-3")
        XCTAssertEqual(fourth.id, "project-4")
        XCTAssertEqual(
            workspaceProjects().map(\.id).filter { $0.hasPrefix("project-") },
            ["project-1", "project-3", "project-4"],
        )
    }

    func testProjectNamesFollowStableInsertionOrder() throws {
        let first = createWorkspaceProject()
        let second = createWorkspaceProject()
        let third = createWorkspaceProject()

        XCTAssertEqual(
            workspaceProjects().map(\.id).filter { $0.hasPrefix("project-") },
            [first.id, second.id, third.id],
        )
        XCTAssertEqual(
            workspaceProjects().filter { $0.id.hasPrefix("project-") }.map(\.name),
            ["Project 1", "Project 2", "Project 3"],
        )
    }

    func testDeletingProjectFallsBackToClosestProject() throws {
        let first = createWorkspaceProject()
        let second = createWorkspaceProject()

        XCTAssertEqual(workspaceProjectFallbackForDeletion(excluding: first.id), second.id)
        XCTAssertEqual(workspaceProjectFallbackForDeletion(excluding: second.id), first.id)
    }

    func testDeletingActiveProjectSwitchesToClosestProject() throws {
        let first = createWorkspaceProject()
        let second = createWorkspaceProject()
        XCTAssertNotNil(switchWorkspaceProject(first.id, on: mainMonitor))

        try deleteWorkspaceProject(first.id)

        XCTAssertEqual(activeWorkspaceProjectId(for: mainMonitor), second.id)
        XCTAssertFalse(workspaceProjects().contains { $0.id == first.id })
    }

    func testSameProjectCanStayActiveOnMultipleDisplays() {
        let main = WorkspaceNamingTestMonitor(
            monitorAppKitNsScreenScreensId: 1,
            name: "Left",
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            isMain: false,
        )
        let secondary = WorkspaceNamingTestMonitor(
            monitorAppKitNsScreenScreensId: 2,
            name: "Main",
            rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            isMain: true,
        )
        setMonitorsForTests([main, secondary])
        let project = createWorkspaceProject()

        let mainWorkspace = switchWorkspaceProject(project.id, on: main)
        let secondaryWorkspace = switchWorkspaceProject(project.id, on: secondary)

        XCTAssertNotNil(mainWorkspace)
        XCTAssertNotNil(secondaryWorkspace)
        XCTAssertFalse(mainWorkspace === secondaryWorkspace)
        XCTAssertEqual(activeWorkspaceProjectId(for: main), project.id)
        XCTAssertEqual(activeWorkspaceProjectId(for: secondary), project.id)
        XCTAssertEqual(main.activeWorkspace.projectId, project.id)
        XCTAssertEqual(secondary.activeWorkspace.projectId, project.id)
        XCTAssertFalse(main.activeWorkspace === secondary.activeWorkspace)
    }

    func testProjectSwitchCanReturnToDefaultOnSameMonitor() throws {
        let defaultWorkspace = Workspace.get(byName: "1")
        defaultWorkspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 401, parent: defaultWorkspace.rootTilingContainer)
        XCTAssertTrue(mainMonitor.setActiveWorkspace(defaultWorkspace))
        let project = createWorkspaceProject()
        let projectWorkspace = try XCTUnwrap(switchWorkspaceProject(project.id, on: mainMonitor))

        XCTAssertTrue(mainMonitor.activeWorkspace === projectWorkspace)

        let returnedWorkspace = try XCTUnwrap(switchWorkspaceProject(workspaceProjectDefaultId, on: mainMonitor))

        XCTAssertTrue(mainMonitor.activeWorkspace === returnedWorkspace)
        XCTAssertEqual(returnedWorkspace.projectId, workspaceProjectDefaultId)
        XCTAssertTrue(returnedWorkspace === defaultWorkspace)
    }

    // MARK: - Sidebar Go shortcut

    private func goShortcutFixture(_ text: String) -> (ShortcutSettingsModel, () -> String) {
        var text = text
        config = parseConfig(text).config
        let model = ShortcutSettingsModel(configAccess: SettingsConfigAccess(edit: { transform in
            let edited = try transform(text)
            text = edited
            return URL(filePath: "/unused-go-shortcut-test-config")
        }, reload: { _ in
            config = parseConfig(text).config
            return true
        }), drafts: SettingsDraftStore())
        return (model, { text })
    }

    private func drainGoShortcutSaves(_ model: ShortcutSettingsModel) async {
        let done = expectation(description: "go shortcut saves drained")
        model.saveQueue.enqueue { done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
    }

    func testSidebarGoShortcutRecordsReplacesAndClears() async throws {
        let (model, text) = goShortcutFixture("[mode.main.binding]\nalt-2 = \"workspace 2\"\n")
        let workspace = Workspace.get(byName: "5")
        workspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 501, parent: workspace.rootTilingContainer)

        setWorkspaceGoShortcut(workspaceName: "5", notation: "alt-w", model: model)
        await drainGoShortcutSaves(model)
        XCTAssertTrue(parseConfig(text()).errors.isEmpty, "\(parseConfig(text()).errors)")
        XCTAssertTrue(text().contains("alt-w = \"workspace --name 5\""), text())
        XCTAssertEqual(workspaceOwnedGoShortcutNotation(workspaceName: "5", model: model), "alt-w")
        // The recorded binding pins the internal name, bypassing positional resolution.
        let namedResult = try await parseCommand("workspace --name 5").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(namedResult.exitCode, 0)
        XCTAssertTrue(focus.workspace === workspace)
        XCTAssertTrue(text().contains("workspace --name 5"), text())

        setWorkspaceGoShortcut(workspaceName: "5", notation: "alt-k", model: model)
        await drainGoShortcutSaves(model)
        XCTAssertTrue(text().contains("alt-k = \"workspace --name 5\""), text())
        XCTAssertFalse(text().contains("alt-w"), text())
        XCTAssertEqual(workspaceOwnedGoShortcutNotation(workspaceName: "5", model: model), "alt-k")

        setWorkspaceGoShortcut(workspaceName: "5", notation: nil, model: model)
        await drainGoShortcutSaves(model)
        // The custom --name binding is gone; the positional template for
        // the slot (alt-N = "workspace N") is what remains.
        XCTAssertFalse(text().contains("--name 5"), text())
        XCTAssertNil(workspaceOwnedGoShortcutNotation(workspaceName: "5", model: model))
        XCTAssertNil(model.errorMessage)
    }

    func testSidebarGoShortcutClearRestoresPositionalTemplate() async throws {
        // No alt-2 template in the fixture config: recording a custom
        // shortcut must not invent/delete positional bindings, and clearing
        // it must restore the positional template for the workspace's slot.
        let (model, text) = goShortcutFixture("[mode.main.binding]\nalt-1 = \"workspace 1\"\n")
        let workspace = Workspace.get(byName: "5")
        workspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 503, parent: workspace.rootTilingContainer)

        setWorkspaceGoShortcut(workspaceName: "5", notation: "alt-w", model: model)
        await drainGoShortcutSaves(model)
        XCTAssertTrue(text().contains("alt-w = \"workspace --name 5\""), text())
        XCTAssertTrue(text().contains("alt-1 = \"workspace 1\""), text())

        // Position at clear time (fixture reloads may materialize slots).
        let position = try XCTUnwrap(automaticWorkspaceDisplayIndex(workspace, focusedWorkspace: focus.workspace))
        setWorkspaceGoShortcut(workspaceName: "5", notation: nil, model: model)
        await drainGoShortcutSaves(model)
        XCTAssertFalse(text().contains("--name 5"), text())
        XCTAssertTrue(text().contains("alt-\(position) = \"workspace \(position)\""), text())
        XCTAssertEqual(workspaceEffectiveGoShortcutNotation(workspaceName: "5", model: model), "alt-\(position)")
        XCTAssertNil(workspaceOwnedGoShortcutNotation(workspaceName: "5", model: model))
    }

    func testModeBindingEditReplaceClearLeavesMainUntouched() async throws {
        let (model, text) = goShortcutFixture("""
            [mode.main.binding]
                alt-1 = "workspace 1"
            [mode.leader]
                timeout-ms = 1500
            [mode.leader.binding]
                q = "close"
            """)
        let leader = try XCTUnwrap(model.modeInfos().first { $0.name == "leader" })
        XCTAssertEqual(leader.timeoutMs, 1500)
        XCTAssertEqual(leader.chords.map(\.notation), ["q"])

        let quit = try XCTUnwrap(leader.chords.first)
        model.setModeBindingCommand(modeName: "leader", summary: quit, command: "focus left", kind: .chord)
        await drainGoShortcutSaves(model)
        XCTAssertTrue(text().contains("[mode.leader.binding]"), text())
        XCTAssertTrue(text().contains("q = \"focus left\""), text())
        XCTAssertTrue(text().contains("alt-1 = \"workspace 1\""), text())

        model.addModeBinding(modeName: "leader", notation: "alt-k", command: "focus up", kind: .chord)
        await drainGoShortcutSaves(model)
        XCTAssertTrue(text().contains("alt-k = \"focus up\""), text())
        let hits = settingsCustomShortcutSearchResults("alt-k", model: model)
        XCTAssertEqual(hits.first?.modeName, "leader")

        let added = try XCTUnwrap(model.modeInfos().first { $0.name == "leader" }?.chords.first { $0.notation == "alt-k" })
        model.deleteModeBinding(modeName: "leader", summary: added, kind: .chord)
        await drainGoShortcutSaves(model)
        XCTAssertFalse(text().contains("alt-k"), text())
        XCTAssertNil(model.errorMessage)
    }

    func testSidebarGoShortcutRefusesNotationBoundElsewhere() async {
        let (model, text) = goShortcutFixture("[mode.main.binding]\nalt-2 = \"workspace 2\"\n")
        let workspace = Workspace.get(byName: "5")
        workspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 502, parent: workspace.rootTilingContainer)

        setWorkspaceGoShortcut(workspaceName: "5", notation: "alt-2", model: model)
        await drainGoShortcutSaves(model)

        XCTAssertTrue(text().contains("alt-2 = \"workspace 2\""), text())
        XCTAssertFalse(text().contains("workspace 5"), text())
        XCTAssertNil(workspaceOwnedGoShortcutNotation(workspaceName: "5", model: model))
    }

}
