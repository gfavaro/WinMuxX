@testable import AppBundle
import AppKit
import Common
import XCTest

@MainActor
final class MacWindowNativeOperationsTest: WorkspaceTestCase {
    private let id: UInt32 = 424242
    private var app: ScriptedWindowApplication!

    override func setUp() async throws {
        try await super.setUp()
        app = ScriptedWindowApplication()
        runtime.windowServer = WindowServerQueries(exists: { _ in true }, frame: { _ in nil })
        TrayMenuModel.shared.isEnabled = true
        config.onWindowDetected = []
    }

    override func tearDown() async throws {
        for window in MacWindow.allWindows { window.garbageCollect(skipClosedWindowsCache: true) }
        app = nil
        try await super.tearDown()
    }

    private func register() async throws -> MacWindow {
        let window = try await MacWindow.getOrRegister(windowId: id, macApp: app)
        return try XCTUnwrap(window)
    }

    func testRegistrationKeepsOneLiveNodeAndDoesNotRereadKnownWindow() async throws {
        let window = try await register()
        XCTAssertTrue(window.app === app)
        XCTAssertTrue(window.nodeWorkspace === focus.workspace)
        XCTAssertEqual(window.lastKnownActualRect, app.rect)
        let reads = app.reads
        let same = try await register()
        XCTAssertTrue(same === window)
        XCTAssertEqual(app.reads, reads)
        XCTAssertTrue(focus.workspace.allLeafWindowsRecursive.contains { $0 === window })
    }

    func testPaletteFindsMinimizedWindowAndRestoresItToItsWorkspace() async throws {
        let window = try await register()
        let home = try XCTUnwrap(window.nodeWorkspace)
        let command = try XCTUnwrap(parseCommand("macos-native-minimize --window-id \(window.windowId)").cmdOrDie)
        let result = try await command.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(result.exitCode, 0)
        let other = Workspace.get(byName: "other")
        XCTAssertTrue(other.focusWorkspace())
        Workspace.reconcileWorkspaceState()
        XCTAssertTrue(Workspace.existing(byName: home.name) === home)

        let items = await buildSwitcherPaletteItems().filter { $0.id == window.windowId }
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.workspaceName, home.name)
        XCTAssertEqual(items.first?.visibilityHint, "Minimized")
        XCTAssertEqual(items.first?.actionHint, "Restore on \(workspaceTitle(workspaceDisplayName(home.name)))")
        XCTAssertEqual(filterSwitcherPaletteItems(items, query: "minimized").map(\.id), [window.windowId])

        app.allowsMinimizedRestore = false
        let rejected = try await restoreMinimizedWindow(window)
        XCTAssertFalse(rejected)
        XCTAssertTrue(window.parent === macosMinimizedWindowsContainer)

        app.allowsMinimizedRestore = true
        let restored = try await restoreMinimizedWindow(window)
        XCTAssertTrue(restored)
        XCTAssertTrue(window.nodeWorkspace === home)
        XCTAssertTrue(window.parent is TilingContainer)
    }

    func testPaletteRestoreAcceptsWindowAlreadyReattachedByNativeEvent() async throws {
        let window = try await register()
        let home = try XCTUnwrap(window.nodeWorkspace)
        window.rememberMacOsLayoutOrigin(detachFromWorkspace: true)
        window.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        app.allowsMinimizedRestore = false
        app.beforeMinimizedRestoreResponse = {
            window.layoutReason = .standard
            window.bindAsFloatingWindow(to: home)
        }

        let restored = try await restoreMinimizedWindow(window)
        XCTAssertTrue(restored)
        XCTAssertTrue(window.nodeWorkspace === home)
    }

    func testCloseCommandCanQuitTheAppAndRemoveItsRealWindow() async throws {
        let window = try await register()
        let command = CloseCommand(args: CloseCmdArgs(rawArgs: []).copy(\.windowId, id).copy(\.quitIfLastWindow, true))
        let closed = try await command.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(closed.exitCode, 0)
        XCTAssertTrue(app.isTerminated)
        XCTAssertNil(MacWindow.allWindowsMap[id])
        XCTAssertNil(window.parent)
        XCTAssertFalse(Workspace.all.flatMap { $0.allLeafWindowsRecursive }.contains { $0 === window })
    }

    func testMissingNativeWindowIsNotRegistered() async throws {
        runtime.windowServer = .empty
        let result = try await MacWindow.getOrRegister(windowId: id, macApp: app)
        XCTAssertNil(result)
        XCTAssertEqual(app.reads, 0)
        XCTAssertNil(MacWindow.allWindowsMap[id])
    }

    func testUnansweredRegistrationCanRetryWithoutLeavingANode() async throws {
        app.readFailure = .cannotComplete
        do {
            _ = try await register()
            XCTFail("An unanswered read registered a window")
        } catch let failure as AXReadFailure {
            XCTAssertEqual(failure.code, .cannotComplete)
        }
        XCTAssertNil(MacWindow.allWindowsMap[id])
        app.readFailure = nil
        let window = try await register()
        XCTAssertTrue(MacWindow.allWindowsMap[id] === window)
    }

    func testParkingConfirmsNativeGeometryAndAvoidsRedundantWrites() async throws {
        let window = try await register()
        try await window.hideInCorner(.bottomRightCorner)
        XCTAssertTrue(window.isHiddenInCorner)
        XCTAssertTrue(window.hasCompletedNativeParking)
        XCTAssertEqual(app.writes.count, 1)
        let parked = CGRect(origin: app.rect.topLeftCorner, size: app.rect.size)
        runtime.windowServer = WindowServerQueries(exists: { _ in true }, frame: { _ in parked })
        XCTAssertTrue(window.hasConfirmedNativeParkingPosition())
        try await window.hideInCorner(.bottomRightCorner)
        XCTAssertEqual(app.writes.count, 1)
    }

    func testUnansweredParkingDoesNotRecordCompletionAndRetries() async throws {
        let window = try await register()
        app.writeFailure = .cannotComplete
        do {
            try await window.hideInCorner(.bottomRightCorner)
            XCTFail("An unanswered write completed parking")
        } catch let failure as AXReadFailure {
            XCTAssertEqual(failure.code, .cannotComplete)
        }
        XCTAssertFalse(window.hasCompletedNativeParking)
        app.writeFailure = nil
        try await window.hideInCorner(.bottomRightCorner)
        XCTAssertTrue(window.hasCompletedNativeParking)
    }

    func testParkingWithoutAnElementDoesNotRecordCompletion() async throws {
        let window = try await register()
        app.beforeWrite = { [app = app!] in app.hasElement = false }
        try await window.hideInCorner(.bottomRightCorner)
        XCTAssertFalse(window.hasCompletedNativeParking)
        XCTAssertTrue(app.writes.isEmpty)
        app.beforeWrite = nil
        app.hasElement = true
        try await window.hideInCorner(.bottomRightCorner)
        XCTAssertTrue(window.hasCompletedNativeParking)
    }

    func testRevealRequiresReadbackAndCanRetryAfterAnIgnoredWrite() async throws {
        let window = try await register()
        let target = CGRect(x: 100, y: 100, width: 400, height: 300)
        try await window.hideInCorner(.bottomRightCorner)
        app.acceptsWrites = false
        let ignored = try await window.restoreFromCorner(to: target)
        XCTAssertFalse(ignored)
        XCTAssertTrue(window.isHiddenInCorner)
        app.acceptsWrites = true
        let restored = try await window.restoreFromCorner(to: target)
        XCTAssertTrue(restored)
        XCTAssertFalse(window.isHiddenInCorner)
        XCTAssertEqual(app.rect.topLeftCorner, target.origin)
        XCTAssertEqual(app.writes.last?.positionFirst, true)
    }

    func testSupersededRevealReadbackCannotClearANewerLayout() async throws {
        for (fails, recovers) in [(false, false), (true, false), (false, true), (true, true)] {
            let window = try await register()
            defer { window.garbageCollect(skipClosedWindowsCache: true) }
            try await window.hideInCorner(.bottomRightCorner)
            let started = expectation(description: "Old reveal readback suspended")
            let completed = expectation(description: "Old reveal completed")
            let gate = NativeRectResponseGate(started: started)
            app.beforeRectResponse = {
                await gate.wait()
                if fails { throw AXReadFailure(code: .cannotComplete) }
            }
            var result: Result<Bool, any Error>?
            let oldReveal = Task { @MainActor in
                defer { completed.fulfill() }
                do {
                    result = .success(try await window.restoreFromCorner(
                        to: CGRect(x: 100, y: 100, width: 400, height: 300)))
                } catch { result = .failure(error) }
            }
            defer {
                app.beforeRectResponse = nil
                oldReveal.cancel()
                gate.release()
            }
            await fulfillment(of: [started], timeout: 2)
            app.beforeRectResponse = nil

            if recovers {
                let visible = CGRect(origin: app.rect.topLeftCorner, size: app.rect.size)
                runtime.windowServer = WindowServerQueries(exists: { _ in true }, frame: { _ in visible })
                window.resumeFromVisibleNativeGeometry()
                XCTAssertFalse(window.isHiddenInCorner)
                try await window.hideInCorner(.bottomRightCorner)
                runtime.windowServer = WindowServerQueries(exists: { _ in true }, frame: { _ in nil })
            }
            // A later layout reveals the same window while the old response is in flight.
            try await focus.workspace.layoutWorkspace()
            let latest = try XCTUnwrap(window.lastAppliedLayoutPhysicalRect)
            XCTAssertFalse(window.isHiddenInCorner)
            let writes = app.writes.count
            gate.release()
            await fulfillment(of: [completed], timeout: 2)

            if fails {
                guard case .failure(let error) = result else { return XCTFail("Expected the old AX failure") }
                XCTAssertEqual((error as? AXReadFailure)?.code, .cannotComplete)
            } else {
                guard case .success(let restored) = result else { return XCTFail("Expected the superseded reveal to return") }
                XCTAssertFalse(restored)
            }
            XCTAssertEqual(window.lastAppliedLayoutPhysicalRect, latest, "Old failure: \(fails), recovery: \(recovers)")
            XCTAssertFalse(window.isHiddenInCorner, "Old failure: \(fails), recovery: \(recovers)")
            XCTAssertEqual(app.writes.count, writes, "An old readback must not write another frame")
        }
    }

    func testUnansweredRevealReadbackStaysPendingUntilRetry() async throws {
        let window = try await register()
        try await window.hideInCorner(.bottomRightCorner)
        app.readFailure = .cannotComplete
        do {
            _ = try await window.restoreFromCorner(to: CGRect(x: 100, y: 100, width: 400, height: 300))
            XCTFail("An unanswered readback completed reveal")
        } catch let failure as AXReadFailure {
            XCTAssertEqual(failure.code, .cannotComplete)
        }
        XCTAssertTrue(window.isHiddenInCorner)
        app.readFailure = nil
        let restored = try await window.restoreFromCorner(to: CGRect(x: 100, y: 100, width: 400, height: 300))
        XCTAssertTrue(restored)
    }
}

@MainActor
private final class NativeRectResponseGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    let started: XCTestExpectation

    init(started: XCTestExpectation) { self.started = started }

    func wait() async {
        guard !released else { return }
        await withCheckedContinuation {
            continuation = $0
            started.fulfill()
        }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
