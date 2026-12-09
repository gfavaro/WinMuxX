@testable import AppBundle
import AppKit
import XCTest

final class SwitcherPaletteTest: XCTestCase {
    func testFullWorkspaceTitleAddsPrefixOnce() {
        XCTAssertEqual(workspaceTitle("5"), "Workspace 5")
        XCTAssertEqual(workspaceTitle("B"), "Workspace B")
        XCTAssertEqual(workspaceTitle("Browser"), "Workspace Browser")
        XCTAssertEqual(workspaceTitle("Workspace 5"), "Workspace 5")
    }

    func testWorkspaceTitlesSortByNumberThenLabel() {
        let titles = ["Workspace Zebra", "Workspace 10", "Workspace B", "Workspace 2", "Workspace Alpha"]
        XCTAssertEqual(titles.sorted(by: workspaceTitlePrecedes),
                       ["Workspace 2", "Workspace 10", "Workspace Alpha", "Workspace B", "Workspace Zebra"])
    }

    @MainActor
    func testRecentModeOrdersWindowsAndResetsSelection() {
        let model = SwitcherPaletteModel()
        model.items = [
            SwitcherPaletteItem(id: 1, title: "One", appName: "App", icon: nil, workspaceName: "1", isFocused: false, focusOrder: 1),
            SwitcherPaletteItem(id: 2, title: "Two", appName: "App", icon: nil, workspaceName: "2", isFocused: false, focusOrder: 3),
            SwitcherPaletteItem(id: 3, title: "Three", appName: "App", icon: nil, workspaceName: "1", isFocused: false, focusOrder: 0),
        ]
        XCTAssertEqual(model.results.map(\.id), [1, 2, 3])
        model.selection = 2
        model.recent = true
        XCTAssertEqual(model.results.map(\.id), [2, 1, 3])
        XCTAssertEqual(model.selection, 0)
        model.query = "two"
        XCTAssertEqual(model.results.map(\.id), [2])
        model.recent = false
        model.query = ""
        XCTAssertEqual(model.results.map(\.id), [1, 2, 3])
    }

    @MainActor
    func testNativeListSelectionAndSectionsPreserveFilteredWindowIdentities() {
        let model = SwitcherPaletteModel()
        model.items = [item(1, app: "A", title: "one", workspace: "6"),
            item(2, app: "B", title: "two", workspace: "1"),
            item(3, app: "A", title: "three", workspace: "6")]
        model.groupByWorkspace = true
        let sections = paletteResultSections(model.results)
        XCTAssertEqual(sections.map(\.workspace), ["1", "6"])
        XCTAssertEqual(sections.flatMap(\.items).map(\.id), [2, 1, 3])
        model.selectedResultId = 3
        XCTAssertEqual(model.selection, 2)
        model.moveSelection(-1)
        XCTAssertEqual(model.selectedResultId, 1)
        model.query = "two"
        XCTAssertEqual(model.selectedResultId, 2)
        model.selectedResultId = 1 // A stale list update cannot select an unrelated result.
        XCTAssertEqual(model.selectedResultId, 2)
        model.selectedResultId = nil
        XCTAssertEqual(model.selectedResultId, 2)
        model.query = "no matches"
        XCTAssertNil(model.selectedResultId)
        XCTAssertTrue(paletteResultSections(model.results).isEmpty)
    }

    @MainActor
    func testDismissReleasesCallbackAndHeldItemsAndIconsAfterTheHoldEvenWhenAlreadyHidden() {
        let model = SwitcherPaletteModel()
        let panel = SwitcherPalettePanel(model: model)
        defer { panel.close() }
        weak var retainedIcon: NSImage?
        weak var retainedCallbackOwner: NSObject?
        autoreleasepool {
            let icon = NSImage(size: NSSize(width: 32, height: 32))
            let owner = NSObject()
            retainedIcon = icon
            retainedCallbackOwner = owner
            model.items = [SwitcherPaletteItem(id: 1, title: "Window", appName: "App", icon: icon,
                workspaceName: "1", isFocused: false)]
            model.onSelect = { [owner] _ in _ = owner }
        }
        XCTAssertNotNil(retainedIcon)
        XCTAssertNotNil(retainedCallbackOwner)
        panel.dismiss()
        XCTAssertNil(retainedCallbackOwner)
        XCTAssertNotNil(retainedIcon, "Rows are held briefly so a reopen does not rebuild them")
        panel.releaseHeldContent()
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(retainedIcon)
        panel.dismiss()
        XCTAssertTrue(model.results.isEmpty)
    }

    func testGroupingPreservesWorkspaceOrderAndRankingWithinGroups() {
        let original = [item(1, app: "A", title: "one", workspace: "6"),
            item(2, app: "B", title: "two", workspace: "1"),
            item(3, app: "A", title: "three", workspace: "6"),
            item(4, app: "B", title: "four", workspace: "1")]
        let ranked = [original[3], original[2], original[1], original[0]]
        XCTAssertEqual(groupSwitcherPaletteItems(ranked, workspaceOrder: original).map(\.id), [3, 1, 4, 2])
        XCTAssertEqual(groupSwitcherPaletteItems([original[3]], workspaceOrder: original).map(\.id), [4])
        XCTAssertTrue(groupSwitcherPaletteItems([], workspaceOrder: original).isEmpty)
    }

    @MainActor
    func testGroupedSelectionAndQuickSelectOnlyCountWindows() {
        let model = SwitcherPaletteModel()
        model.items = [item(1, app: "A", title: "one", workspace: "6"),
            item(2, app: "B", title: "two", workspace: "1"),
            item(3, app: "A", title: "three", workspace: "6")]
        var selected: [UInt32] = []
        model.onSelect = { selected.append($0) }
        model.groupByWorkspace = true
        XCTAssertEqual(model.results.map(\.id), [2, 1, 3])
        model.moveSelection(1); model.selectCurrent()
        model.select(at: 2)
        XCTAssertEqual(selected, [1, 3])
        model.query = "two"
        XCTAssertEqual(model.selection, 0)
        XCTAssertEqual(model.results.map(\.id), [2])
        model.query = ""; model.groupByWorkspace = false
        XCTAssertEqual(model.results.map(\.id), [1, 2, 3])
    }

    func testWorkspaceAndProjectDisplayNamesAreSearchable() {
        var candidate = item(1, app: "Safari", title: "Docs", workspace: "6")
        candidate.workspaceTitle = "Research"
        candidate.projectName = "WinMuxX"
        XCTAssertEqual(filterSwitcherPaletteItems([candidate], query: "research").map(\.id), [1])
        XCTAssertEqual(filterSwitcherPaletteItems([candidate], query: "winmuxx").map(\.id), [1])
    }

    @MainActor
    func testPaletteGroupingFlagIsOptionalAndRejectsUnknownFlags() {
        XCTAssertEqual((parseCommand("palette").cmdOrDie as? PaletteCommand)?.args.groupByWorkspace, false)
        XCTAssertEqual((parseCommand("palette --group-by-workspace").cmdOrDie as? PaletteCommand)?.args.groupByWorkspace, true)
        XCTAssertNotNil(parseCommand("palette --unknown").errorOrNil)
    }
    private func item(_ id: UInt32, app: String, title: String, workspace: String = "1") -> SwitcherPaletteItem {
        SwitcherPaletteItem(id: id, title: title, appName: app, icon: nil, workspaceName: workspace, isFocused: false)
    }

    func testEmptyQueryKeepsOriginalOrder() {
        let items = [item(1, app: "Safari", title: "Docs"), item(2, app: "Ghostty", title: "zsh")]
        XCTAssertEqual(filterSwitcherPaletteItems(items, query: "  ").map(\.id), [1, 2])
    }

    func testNonMatchingItemsAreDropped() {
        let items = [item(1, app: "Safari", title: "Docs"), item(2, app: "Ghostty", title: "zsh")]
        XCTAssertEqual(filterSwitcherPaletteItems(items, query: "ghos").map(\.id), [2])
    }

    func testWordStartAndConsecutiveMatchesRankAboveScattered() {
        let items = [
            item(1, app: "Calendar", title: "June"), // scattered "cal" not at word start? it is prefix
            item(2, app: "Books", title: "local archive"), // "cal" inside "local"
        ]
        XCTAssertEqual(filterSwitcherPaletteItems(items, query: "cal").first?.id, 1)
    }

    func testSubsequenceMatchesAcrossFields() {
        let items = [item(7, app: "Zed", title: "refresh.swift", workspace: "code")]
        XCTAssertEqual(filterSwitcherPaletteItems(items, query: "zed refresh").map(\.id), [7])
        XCTAssertEqual(filterSwitcherPaletteItems(items, query: "xyzzy").map(\.id), [])
    }

    func testFuzzyScoreRejectsNonSubsequence() {
        XCTAssertNil(switcherPaletteFuzzyScore("ba", in: "ab"))
        XCTAssertNotNil(switcherPaletteFuzzyScore("ab", in: "a-b"))
    }

    func testWorkspaceDestinationMatchesNumberShortcutAndLabel() {
        let destination = SwitcherPaletteItem(id: 1, title: "Browser", appName: "", icon: nil,
            workspaceName: "internal", isFocused: false, searchAliases: "5 B External Display")
        for query in ["5", "B", "Browser", "External Display"] {
            XCTAssertEqual(filterSwitcherPaletteItems([destination], query: query).map(\.id), [1])
        }
    }

    @MainActor
    func testWorkspaceDestinationShowsOwningDisplayAndGoShortcut() {
        let fixture = WorkspaceNavigationFixture()
        defer { fixture.cleanUp() }
        let (settings, errors) = parseConfig("""
            [mode.main.binding]
                alt-b = 'workspace 5'
            """)
        XCTAssertTrue(errors.descriptions.isEmpty)
        config.modes = settings.modes
        config.workspaceSidebar.workspaceLabels[fixture.spaces[4].name] = "Browser"

        let row = makeWorkspaceDestinationItem(fixture.spaces[4], index: 0, source: fixture.spaces[0])
        XCTAssertEqual(row.title, "Workspace Browser")
        XCTAssertEqual(row.actionHint, "Display3 · ⌥B")
        XCTAssertEqual(filterSwitcherPaletteItems([row], query: "5").map(\.id), [0])
    }

    func testFinderFolderTitleIsSearchable() {
        let items = [item(8, app: "Finder", title: "Quarterly Planning")]
        XCTAssertEqual(filterSwitcherPaletteItems(items, query: "quarterly").map(\.id), [8])
    }

    @MainActor
    func testColdPaletteItemFetchesWindowTitleBeforeIndexing() async {
        setUpWorkspacesForTests()
        resetCachedWindowTitles()
        let workspace = Workspace.get(byName: "finder-palette-test")
        let window = TestWindow.new(id: 88, parent: workspace.rootTilingContainer)

        let item = await makeSwitcherPaletteItem(
            window: window,
            workspaceName: workspace.name,
            focusedWindowId: nil,
        )

        XCTAssertEqual(item.title, "TestWindow(88)")
        XCTAssertEqual(filterSwitcherPaletteItems([item], query: "testwindow").map(\.id), [88])
    }
}
