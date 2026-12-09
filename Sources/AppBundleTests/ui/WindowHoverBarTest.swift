@testable import AppBundle
import AppKit
import Common
import XCTest

@MainActor
final class WindowHoverBarTest: WorkspaceTestCase {
    func testWindowActionHoldMatchesOnlyTheConfiguredChord() {
        XCTAssertTrue(WindowActionsHold.optionShift.matches([.option, .shift]))
        XCTAssertTrue(WindowActionsHold.controlShift.matches([.control, .shift]))
        XCTAssertTrue(WindowActionsHold.commandShift.matches([.command, .shift]))
        XCTAssertFalse(WindowActionsHold.optionShift.matches([.option]))
        XCTAssertFalse(WindowActionsHold.optionShift.matches([.option, .shift, .command]))
        XCTAssertFalse(WindowActionsHold.off.matches([.option, .shift]))
    }

    func testZoneIsTheTopEdgeWithoutItsCorners() {
        let frame = Rect(topLeftX: 100, topLeftY: 50, width: 900, height: 600)
        let zone = WindowHoverBar.triggerZone(for: frame)
        XCTAssertEqual(zone.minX, 180)
        XCTAssertEqual(zone.width, 740)
        XCTAssertEqual(zone.minY, frame.minY)
        XCTAssertEqual(zone.height, 8)
        let narrow = WindowHoverBar.triggerZone(for: Rect(topLeftX: 0, topLeftY: 0, width: 200, height: 400))
        XCTAssertEqual(narrow.minX, 50, "Narrow windows keep a quarter at each corner")
        XCTAssertEqual(narrow.width, 100)
    }

    func testBarAppearsAtThePointerAndStaysInsideTheWindow() {
        let frame = Rect(topLeftX: 100, topLeftY: 50, width: 900, height: 600)
        let size = CGSize(width: 180, height: 26)
        let atPointer = WindowHoverBar.barFrame(for: frame, size: size, pointerX: 300)
        XCTAssertEqual(atPointer.minX + atPointer.width / 2, 300, accuracy: 0.01)
        XCTAssertGreaterThan(atPointer.minY, frame.minY)
        XCTAssertEqual(WindowHoverBar.barFrame(for: frame, size: size, pointerX: 105).minX, 104, "Kept inside the left edge")
        XCTAssertEqual(WindowHoverBar.barFrame(for: frame, size: size, pointerX: 995).maxX, 996, "Kept inside the right edge")
        let tight = WindowHoverBar.barFrame(for: Rect(topLeftX: 0, topLeftY: 0, width: 150, height: 300), size: size, pointerX: 75)
        XCTAssertEqual(tight.minX, 4, "A bar wider than the window starts at its left edge")
    }

    func testOffersMainOnlyInMasterAndTargetsTheWindow() async throws {
        let workspace = focus.workspace
        let a = TestWindow.new(id: 9601, parent: workspace.rootTilingContainer)
        _ = TestWindow.new(id: 9602, parent: workspace.rootTilingContainer)
        XCTAssertEqual(WindowHoverBar.actions(for: a).map(\.title), ["Focus", "Float", "Swap", "Send to"])
        XCTAssertEqual(WindowHoverBar.actions(for: a).filter { $0.choices.isEmpty }.map(\.command), ["fullscreen --window-id 9601", "layout floating tiling --window-id 9601"])
        workspace.arrangement = .master
        XCTAssertEqual(WindowHoverBar.actions(for: a).first?.command, "swap-with-master --window-id 9601")
        let floating = TestWindow.new(id: 9603, parent: workspace)
        XCTAssertEqual(WindowHoverBar.actions(for: floating).dropLast().map(\.command), ["layout tiling --window-id 9603"],
                       "A floated window offers Tile, so Float can be undone from the bar")
        for action in WindowHoverBar.actions(for: a) where action.choices.isEmpty {
            guard case .cmd = parseCommand(action.command) else { return XCTFail(action.command) }
        }
    }

    func testSwapMenuTargetsHoveredWindow() throws {
        let window = TestWindow.new(id: 9650, parent: focus.workspace.rootTilingContainer)
        let action = try XCTUnwrap(WindowHoverBar.actions(for: window).first { $0.title == "Swap" })
        XCTAssertEqual(action.choices.map(\.title), ["Left", "Down", "Up", "Right"])
        for choice in action.choices {
            let command = try XCTUnwrap(parseCommand(choice.commands[0]).cmdOrNil as? SwapCommand)
            XCTAssertEqual(command.args.windowId, window.windowId)
        }
    }

    func testStashTargetsTheHoveredWindowWhenEnabled() throws {
        let workspace = focus.workspace
        let floating = TestWindow.new(id: 9611, parent: workspace)
        let tiled = TestWindow.new(id: 9612, parent: workspace.rootTilingContainer)
        let original = config.scratchpadEnabled
        defer { config.scratchpadEnabled = original }

        config.scratchpadEnabled = false
        XCTAssertFalse(WindowHoverBar.actions(for: floating).contains { $0.title == "Stash" })

        config.scratchpadEnabled = true
        for window in [floating, tiled] {
            let action = try XCTUnwrap(WindowHoverBar.actions(for: window).first { $0.title == "Stash" })
            let command = try XCTUnwrap(parseCommand(action.command).cmdOrNil as? ScratchpadCommand)
            XCTAssertEqual(command.args.windowId, window.windowId)
        }
        workspace.arrangement = .tabbed
        XCTAssertFalse(WindowHoverBar.actions(for: tiled).contains { $0.title == "Stash" })
    }

    func testSendToListsTheWorkspacesAndTilesAFloatingWindowWhereItLands() async throws {
        let workspace = focus.workspace
        let tiled = TestWindow.new(id: 9621, parent: workspace.rootTilingContainer)
        let floating = TestWindow.new(id: 9622, parent: workspace)
        _ = TestWindow.new(id: 9623, parent: Workspace.get(byName: "send-target").rootTilingContainer)
        let tiledChoices = WindowHoverBar.sendToAction(for: tiled).choices.filter { !$0.isSeparator }
        let target = try XCTUnwrap(tiledChoices.first { $0.title == menuWorkspaceTitle(Workspace.get(byName: "send-target")) })
        XCTAssertEqual(target.commands, ["move-node-to-workspace --window-id 9621 \"send-target\""], "A tiled window is only moved")
        XCTAssertTrue(try XCTUnwrap(tiledChoices.first { $0.title == menuWorkspaceTitle(workspace) }).isCurrent, "Its own workspace is marked")
        let floatingTarget = try XCTUnwrap(WindowHoverBar.sendToAction(for: floating).choices
            .first { $0.title == menuWorkspaceTitle(Workspace.get(byName: "send-target")) })
        XCTAssertEqual(floatingTarget.commands, ["move-node-to-workspace --window-id 9622 \"send-target\"", "layout tiling --window-id 9622"],
                       "A floating window is tiled where it lands")
        for choice in WindowHoverBar.sendToAction(for: floating).choices where !choice.isSeparator {
            for command in choice.commands {
                guard case .cmd = parseCommand(command) else { return XCTFail(command) }
            }
        }
    }

    func testScrollingHoverUsesTheNativeFrameRatherThanTheLayoutTarget() throws {
        let workspace = focus.workspace
        workspace.arrangement = .scrolling
        let window = TestWindow.new(id: 9641, parent: workspace.rootTilingContainer)
        window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 100, topLeftY: 40, width: 800, height: 600)
        let nativeFrame = CGRect(x: 100, y: 90, width: 800, height: 600)

        let target = try XCTUnwrap(WindowHoverBar.target(window, at: CGPoint(x: 500, y: 92), nativeFrame: nativeFrame))
        XCTAssertEqual(target.minY, 90)
        XCTAssertNil(WindowHoverBar.target(window, at: CGPoint(x: 500, y: 99), nativeFrame: nativeFrame),
                      "The top-edge trigger is only eight points deep")
        XCTAssertNil(WindowHoverBar.target(window, at: CGPoint(x: 500, y: 58), nativeFrame: nativeFrame))
        XCTAssertNil(WindowHoverBar.target(window, at: CGPoint(x: 500, y: 290), nativeFrame: nativeFrame))
        XCTAssertNil(WindowHoverBar.target(window, at: CGPoint(x: 102, y: 92), nativeFrame: nativeFrame))
        window.isConcealedByScrolling = true
        XCTAssertNil(WindowHoverBar.target(window, at: CGPoint(x: 500, y: 108), nativeFrame: nativeFrame))
    }
}
