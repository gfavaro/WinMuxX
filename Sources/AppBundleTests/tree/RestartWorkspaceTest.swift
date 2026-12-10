@testable import AppBundle
import Foundation
import Common
import XCTest

@MainActor
final class RestartWorkspaceTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testSnapshotAppendAndExpiryWhileRestoreIsSuspendedKeepIndicesStable() async throws {
        try await exerciseSuspendedRestore(expire: true)
    }

    func testSnapshotAppendPreservesPostAwaitMatchedWindowWrite() async throws {
        try await exerciseSuspendedRestore(expire: false)
    }

    private func exerciseSuspendedRestore(expire: Bool) async throws {
        let destination = Workspace.get(byName: "1")
        let old = TestWindow.new(id: 1, parent: destination.rootTilingContainer)
        old.restartIdentity = identity("Original")
        let saved = snapshotCurrentFrozenWorld()
        old.unbindFromParent()
        preparePersistedFrozenWorldForStartup(.init(version: 2, world: saved, pending: nil))
        let current = TestWindow.new(id: 99, parent: Workspace.get(byName: "2").rootTilingContainer)
        let liveIdentity = identity("Original")
        current.restartIdentity = liveIdentity
        let started = expectation(description: "identity query suspended")
        var continuation: CheckedContinuation<Void, Never>?
        runtime.recovery.restartIdentityQueryForTests = { _ in
            await withCheckedContinuation { continuation = $0; started.fulfill() }
            return [(99, liveIdentity)]
        }
        defer {
            continuation?.resume()
            runtime.recovery.restartIdentityQueryForTests = nil
        }
        let task = Task { try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: current) }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(runtime.recovery.restartRestorationsInFlight, 1)
        let another = TestWindow.new(id: 100, parent: Workspace.get(byName: "3").rootTilingContainer)
        another.restartIdentity = identity("Another")
        rememberRestartWindowBeforeAppTermination(another)
        XCTAssertEqual(runtime.recovery.restartSnapshots.count, 2)
        if expire { expireLateRestartTreeRestoration() }
        compactPendingRestartSnapshots()
        XCTAssertEqual(runtime.recovery.restartSnapshots.count, 2, "In-flight candidate indices must not be compacted")
        continuation?.resume()
        continuation = nil
        let restored = try await task.value
        XCTAssertTrue(restored)
        XCTAssertTrue(current.nodeWorkspace === destination)
        XCTAssertEqual(runtime.recovery.restartRestorationsInFlight, 0)
        if expire {
            XCTAssertEqual(runtime.recovery.restartSnapshots.map(\.snapshot.remainingWindowIds), [[100]])
        } else {
            XCTAssertEqual(runtime.recovery.restartSnapshots.count, 2)
            XCTAssertTrue(runtime.recovery.restartSnapshots[0].matchedWindows[1] === current)
            XCTAssertTrue(runtime.recovery.restartSnapshots[0].snapshot.remainingWindowIds.isEmpty)
            XCTAssertEqual(runtime.recovery.restartSnapshots[1].snapshot.remainingWindowIds, [100])
        }
    }

    func testRestartEnvelopeRetainsItsExactFixedFixtureEncoding() throws {
        let url = projectRoot.appendingPathComponent("resources/test-fixtures/restart-envelope-v2.json")
        let fixture = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(PersistedFrozenWorldEnvelope.self, from: fixture)
        XCTAssertEqual(decoded.world.windowIds, [1])
        let workspace = try XCTUnwrap(decoded.world.workspaces.first)
        let window = try XCTUnwrap(collectFrozenWindows(workspace)[1])
        XCTAssertEqual(window.restartIdentity?.title, "Fixture document")
        XCTAssertEqual(window.restartIdentity?.documentURL, "file:///fixture.txt")
        XCTAssertEqual(decoded.pending?.first?.remainingWindowIds, [1])
        let bytes = try JSONEncoder.winMuxDefault.encode(decoded)
        XCTAssertEqual(bytes, fixture)
    }

    func testSavedStateFromBeforeAccordionWasRemovedStillRestores() throws {
        let url = projectRoot.appendingPathComponent("resources/test-fixtures/restart-envelope-v2.json")
        var text = try String(contentsOf: url, encoding: .utf8)
        // Older builds wrote a master stack layout, which could name the accordion.
        text = text.replacingOccurrences(of: "\"masterGroupIndex\" : 0,", with: "\"masterGroupIndex\" : 0, \"masterStackLayout\" : \"accordion\",")
        let decoded = try JSONDecoder().decode(PersistedFrozenWorldEnvelope.self, from: Data(text.utf8))
        XCTAssertEqual(decoded.world.windowIds, [1])
        XCTAssertEqual(decoded.pending?.first?.remainingWindowIds, [1])
    }

    func testOneUnreadableSavedEntryDoesNotLoseTheRest() throws {
        let url = projectRoot.appendingPathComponent("resources/test-fixtures/restart-envelope-v2.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        // A newer build's workspace and pending snapshot this build cannot read.
        var world = try XCTUnwrap(json["world"] as? [String: Any])
        var workspaces = try XCTUnwrap(world["workspaces"] as? [Any])
        var unreadable = try XCTUnwrap(workspaces.first as? [String: Any])
        unreadable["name"] = "from-the-future"
        unreadable["rootTilingNode"] = ["kind": "scrollingStrip"]
        workspaces.append(unreadable)
        world["workspaces"] = workspaces
        json["world"] = world
        json["pending"] = ((json["pending"] as? [Any]) ?? []) + [["world": 42]]
        let decoded = try JSONDecoder().decode(PersistedFrozenWorldEnvelope.self,
                                               from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.world.workspaces.map(\.name), [try XCTUnwrap((workspaces.first as? [String: Any])?["name"] as? String)],
                       "The readable workspace keeps its layout")
        XCTAssertEqual(decoded.pending?.count, 1, "and the readable pending snapshot is kept")
        XCTAssertEqual(decoded.pending?.first?.remainingWindowIds, [1])
    }

    func testPowerOffHoldsSavesUntilNavigationShowsItWasCancelled() {
        XCTAssertFalse(runtime.recovery.savesHeldForPowerOff)
        persistFrozenWorldBeforePowerOff()
        XCTAssertTrue(runtime.recovery.savesHeldForPowerOff, "windows closing as apps quit must not overwrite the saved layout")
        recordUserWorkspaceSelectionForRestoration()
        XCTAssertFalse(runtime.recovery.savesHeldForPowerOff)
    }

    func testAppLaunchedAfterWorkspaceSelectionKeepsNewPlacementAcrossFurtherNavigation() async throws {
        let oldWorkspace = Workspace.get(byName: "1")
        let old = TestWindow.new(id: 1, parent: oldWorkspace.rootTilingContainer)
        old.restartIdentity = identity("Browser", launch: 10)
        let saved = snapshotCurrentFrozenWorld()
        old.unbindFromParent()
        preparePersistedFrozenWorldForStartup(.init(version: 2, world: saved, pending: nil))
        let selected = Workspace.get(byName: "2")
        XCTAssertTrue(activateWorkspaceForUser(selected, on: mainMonitor))
        let current = TestWindow.new(id: 99, parent: selected.rootTilingContainer)
        current.restartIdentity = identity("Browser", pid: 20, launch: Date.now.timeIntervalSince1970 + 1)
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: current)
        XCTAssertFalse(restored)
        XCTAssertTrue(current.nodeWorkspace === selected)
        trackPendingRestartWindow(current)
        XCTAssertNil(runtime.recovery.restartWindowAttempts[99])
        recordUserWorkspaceSelectionForRestoration(at: Date.now.addingTimeInterval(2))
        let retried = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: current)
        XCTAssertFalse(retried)
        XCTAssertTrue(current.nodeWorkspace === selected)
    }

    func testSavedPlacementNeverBindsSystemAuthenticationPromptIntoWorkspace() async throws {
        let workspace = Workspace.get(byName: "4")
        let old = TestWindow.new(id: 1, parent: workspace)
        old.restartIdentity = identity("", app: KnownBundleId.securityAgent.rawValue)
        let saved = snapshotCurrentFrozenWorld()
        old.unbindFromParent()
        preparePersistedFrozenWorldForStartup(.init(version: 2, world: saved, pending: nil))
        // Unit-test window lookup only sees workspace windows, so the prompt is detected in another workspace.
        let other = Workspace.get(byName: "2")
        let prompt = TestWindow.new(id: 1, parent: other)
        prompt.restartIdentity = identity("", app: KnownBundleId.securityAgent.rawValue)
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: prompt)
        XCTAssertFalse(restored)
        XCTAssertTrue(prompt.nodeWorkspace === other)
    }

    func testRelaunchedAppKeepsOnlyItsNewestIndistinguishablePlacement() {
        let oldWorkspace = Workspace.get(byName: "2")
        let calendar = TestWindow.new(id: 1, parent: oldWorkspace.rootTilingContainer)
        calendar.restartIdentity = identity("Calendar", app: "com.apple.iCal")
        let notes = TestWindow.new(id: 2, parent: oldWorkspace.rootTilingContainer)
        notes.restartIdentity = identity("Notes", pid: 11, app: "com.apple.Notes")
        let older = PendingRestartSnapshot(world: snapshotCurrentFrozenWorld(), remainingWindowIds: [1, 2])
        calendar.unbindFromParent()
        notes.unbindFromParent()
        let newWorkspace = Workspace.get(byName: "3")
        for id: UInt32 in [7, 8] {
            let relaunched = TestWindow.new(id: id, parent: newWorkspace.rootTilingContainer)
            relaunched.restartIdentity = identity("Calendar", pid: 20, launch: 20, app: "com.apple.iCal")
        }
        let newer = PendingRestartSnapshot(world: snapshotCurrentFrozenWorld(), remainingWindowIds: [7, 8])
        let result = discardSupersededRestartAssignments([older, newer], isRunning: { _ in false })
        XCTAssertEqual(result[0].remainingWindowIds, [2], "Only the unrelated window survives in the older snapshot")
        XCTAssertEqual(result[1].remainingWindowIds, [7, 8], "Identical windows of one snapshot are distinct windows")
        let stillRunning = discardSupersededRestartAssignments([older, newer], isRunning: { $0.pid == 10 })
        XCTAssertEqual(stillRunning[0].remainingWindowIds, [1, 2], "A running process's window may only be missing")
    }

    func testRestartSnapshotsExpireAfterAWeekAndUndatedOnesStartTheirLifetimeWhenLoaded() throws {
        let workspace = Workspace.get(byName: "2")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.restartIdentity = identity("Report", app: "com.apple.Preview")
        let world = snapshotCurrentFrozenWorld()
        window.unbindFromParent()
        let day: TimeInterval = 24 * 60 * 60
        preparePersistedFrozenWorldForStartup(.init(version: 2, world: FrozenWorld(workspaces: [], monitors: [], windowIds: []), pending: [
            PendingRestartSnapshot(world: world, remainingWindowIds: [1], savedAt: .now - 8 * day),
            PendingRestartSnapshot(world: world, remainingWindowIds: [1], savedAt: .now - 6 * day),
        ]))
        XCTAssertEqual(runtime.recovery.restartSnapshots.map { Int((Date.now.timeIntervalSince($0.snapshot.savedAt) / day).rounded()) }, [6, 0])

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(
            PendingRestartSnapshot(world: world, remainingWindowIds: [1]))) as? [String: Any])
        json.removeValue(forKey: "savedAt")
        let undated = try JSONDecoder().decode(PendingRestartSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(undated.remainingWindowIds, [1])
        XCTAssertFalse(undated.isExpired())
        XCTAssertTrue(undated.isExpired(at: .now + 8 * day))
    }

    func testWorkspaceSelectionStillRestoresExistingProcessWindowWithChangedTitle() async throws {
        let workspace = Workspace.get(byName: "4")
        let old = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        old.restartIdentity = identity("Old terminal title", launch: 10)
        let saved = snapshotCurrentFrozenWorld()
        old.unbindFromParent()
        preparePersistedFrozenWorldForStartup(.init(version: 2, world: saved, pending: nil))
        let selected = Workspace.get(byName: "2")
        XCTAssertTrue(activateWorkspaceForUser(selected, on: mainMonitor))
        let current = TestWindow.new(id: 1, parent: selected.rootTilingContainer)
        current.restartIdentity = identity("Changed terminal title", launch: 10)
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: current)
        XCTAssertTrue(restored)
        XCTAssertTrue(current.nodeWorkspace === workspace)
    }

    func testRestartPreservesNestedDwindleOrderAndRatiosWithReverseDiscovery() async throws {
        try await assertNestedDwindleRestart(delayed: false)
    }

    func testDelayedWindowRestoresNestedDwindleBranchAndRatios() async throws {
        try await assertNestedDwindleRestart(delayed: true)
    }

    private func assertNestedDwindleRestart(delayed: Bool) async throws {
        let workspace = Workspace.get(byName: "4")
        let root = workspace.rootTilingContainer
        root.layout = .dwindle
        root.dwindleOrientation = .h
        root.dwindleChildRatios = []
        let first = TestWindow.new(id: 1, parent: root)
        let branch = TilingContainer(parent: root, adaptiveWeight: 1, .v, .dwindle, index: INDEX_BIND_LAST)
        branch.dwindleOrientation = .v
        branch.dwindleChildRatios = []
        let second = TestWindow.new(id: 2, parent: branch)
        let third = TestWindow.new(id: 3, parent: branch)
        root.dwindleChildRatios = [0.65, 0.35]
        branch.dwindleChildRatios = [0.3, 0.7]
        for window in [first, second, third] { window.restartIdentity = identity("Window \(window.windowId)") }
        let envelope = try JSONDecoder().decode(PersistedFrozenWorldEnvelope.self, from: JSONEncoder().encode(makeRestartEnvelope()))
        for window in [first, second, third] { window.unbindFromParent() }
        preparePersistedFrozenWorldForStartup(envelope)
        try await $_isStartup.withValue(true) {
            for id: UInt32 in (delayed ? [3, 2] : [3, 2, 1]) {
                let window = TestWindow.new(id: id, parent: workspace.rootTilingContainer)
                window.restartIdentity = identity("Window \(id)")
                let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: window)
                XCTAssertTrue(restored)
            }
            try await finalizePersistedFrozenWorldAfterRefresh(aliveWindowIds: delayed ? [2, 3] : [1, 2, 3])
            workspace.normalizeContainers()
        }
        if delayed {
            try await $_isStartup.withValue(false) {
                let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
                window.restartIdentity = identity("Window 1")
                let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: window)
                XCTAssertTrue(restored)
                workspace.normalizeContainers()
            }
        }
        let restored = workspace.rootTilingContainer
        XCTAssertEqual(restored.allLeafWindowsRecursive.map(\.windowId), [1, 2, 3])
        XCTAssertEqual(restored.children.count, 2)
        XCTAssertEqual(restored.dwindleChildRatios, [0.65, 0.35])
        let restoredBranch = try XCTUnwrap(restored.children.last as? TilingContainer)
        XCTAssertEqual(restoredBranch.dwindleOrientation, .v)
        XCTAssertEqual(restoredBranch.dwindleChildRatios, [0.3, 0.7])
    }

    func testDelayedSameProcessWindowReturnsToItsSavedDwindleSlot() async throws {
        try await assertDelayedDwindleRestoration(preserveEdit: false)
    }

    func testAWorkspaceAwaitingASavedWindowSurvivesUntilTheLateRestoreWindowEnds() {
        let previousReady = isWinMuxRuntimeReady
        defer { isWinMuxRuntimeReady = previousReady }
        let workspace = Workspace.get(byName: "4")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.restartIdentity = identity("First")
        let envelope = makeRestartEnvelope()
        window.unbindFromParent()
        preparePersistedFrozenWorldForStartup(envelope)
        XCTAssertTrue(workspaceHasPendingRestartWindows("4"))

        isWinMuxRuntimeReady = false
        XCTAssertTrue(workspaceIsAwaitingRestoredWindows("4"))
        isWinMuxRuntimeReady = true
        runtime.recovery.lateRestartTreeDeadline = .now.addingTimeInterval(30)
        XCTAssertTrue(workspaceIsAwaitingRestoredWindows("4"), "Refreshes after startup must not prune it")
        runtime.recovery.lateRestartTreeDeadline = nil
        XCTAssertFalse(workspaceIsAwaitingRestoredWindows("4"))
    }

    func testPendingRestartSummaryNamesWorkspaceAndAppWithoutTitles() {
        let workspace = Workspace.get(byName: "4")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.restartIdentity = identity("Secret title")
        let envelope = makeRestartEnvelope()
        window.unbindFromParent()
        preparePersistedFrozenWorldForStartup(envelope)
        let lines = pendingRestartSummaryLines()
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("4:") && lines[0].hasSuffix("× 1"), lines[0])
        XCTAssertFalse(lines.joined().contains("Secret"))
    }

    func testSavingWaitsWhileSavedWindowsAreStillBeingRestored() {
        let workspace = Workspace.get(byName: "4")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.restartIdentity = identity("First")
        let envelope = makeRestartEnvelope()
        window.unbindFromParent()
        preparePersistedFrozenWorldForStartup(envelope)
        XCTAssertTrue(restartSaveWouldDropUnrestoredWindows)
        runtime.recovery.lateRestartTreeDeadline = nil
        XCTAssertFalse(restartSaveWouldDropUnrestoredWindows, "Saving resumes once the restore window ends")
    }

    func testDelayedWindowDoesNotReplayTreeAfterUserLayoutEdit() async throws {
        try await assertDelayedDwindleRestoration(preserveEdit: true)
    }

    private func assertDelayedDwindleRestoration(preserveEdit: Bool) async throws {
        let previousReady = isWinMuxRuntimeReady
        defer { isWinMuxRuntimeReady = previousReady }
        isWinMuxRuntimeReady = false
        let workspace = Workspace.get(byName: "4")
        let root = workspace.rootTilingContainer
        root.layout = .dwindle
        root.dwindleOrientation = .h
        root.dwindleChildRatios = []
        let first = TestWindow.new(id: 1, parent: root)
        let second = TestWindow.new(id: 2, parent: root)
        first.restartIdentity = identity("First")
        second.restartIdentity = identity("Second")
        root.dwindleChildRatios = [0.7, 0.3]
        let envelope = makeRestartEnvelope()
        first.unbindFromParent()
        second.unbindFromParent()
        preparePersistedFrozenWorldForStartup(envelope)
        try await $_isStartup.withValue(true) {
            let current = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
            current.restartIdentity = identity("Second")
            let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: current)
            XCTAssertTrue(restored)
            $_isStartup.withValue(false) {
                syncClosedWindowsCacheToCurrentWorld()
            }
            try await finalizePersistedFrozenWorldAfterRefresh(aliveWindowIds: [2])
            workspace.normalizeContainers()
        }
        isWinMuxRuntimeReady = true
        try await $_isStartup.withValue(false) {
            if preserveEdit {
                workspace.rootTilingContainer.dwindleOrientation = .v
                syncClosedWindowsCacheToCurrentWorld()
            }
            let delayed = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
            delayed.restartIdentity = identity("First")
            let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: delayed)
            XCTAssertTrue(restored)
            workspace.normalizeContainers()
        }
        let restored = workspace.rootTilingContainer
        XCTAssertEqual(restored.allLeafWindowsRecursive.map(\.windowId), preserveEdit ? [2, 1] : [1, 2])
        XCTAssertEqual(restored.dwindleOrientation, preserveEdit ? .v : .h)
        if !preserveEdit { XCTAssertEqual(restored.dwindleChildRatios, [0.7, 0.3]) }
    }

    func testPresentationUsesRegistryOrderWithPositionalNumbersAfterRestart() async throws {
        let workspaces = ["1", "2", "3", "6", "4"].map { Workspace.get(byName: $0) }
        for (offset, workspace) in workspaces.enumerated() {
            workspace.markAsAutomaticallyNamed()
            workspace.restoredDisplayIndex = [1, 2, 3, 5, 4][offset]
            _ = TestWindow.new(id: UInt32(offset + 1), parent: workspace.rootTilingContainer)
        }
        XCTAssertTrue(workspaces[0].focusWorkspace())
        let expected = ["1", "2", "3", "6", "4"]
        XCTAssertEqual(orderedUserFacingWorkspaces(in: workspaceProjectDefaultId).map(\.name), expected)
        let rows = await buildWorkspaceSidebarWorkspaceViewModels(currentFocus: focus, workspaceLabels: [:], availableMonitors: sortedMonitors)
        XCTAssertEqual(rows.filter { expected.contains($0.name) }.map(\.name), expected)
        XCTAssertEqual(rows.filter { expected.contains($0.name) }.map(\.displayName), (1...5).map { "Workspace \($0)" })
    }

    private func identity(_ title: String, pid: Int32 = 10, launch: TimeInterval = 10,
                          app: String = "test.editor", document: String? = nil, identifier: String? = nil,
                          frame: CGRect? = nil) -> RestartWindowIdentity {
        RestartWindowIdentity(bundleId: app, pid: pid, launchDate: Date(timeIntervalSince1970: launch), title: title,
            documentURL: document, accessibilityIdentifier: identifier, frame: frame)
    }

    func testLatestPlacementRestoresBothTerminalsDespiteOlderSnapshotsAndChangedTitles() async throws {
        let oldWorkspace = Workspace.get(byName: "2")
        let first = TestWindow.new(id: 1, parent: oldWorkspace.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: oldWorkspace.rootTilingContainer)
        first.restartIdentity = identity("Old spinner", app: "com.mitchellh.ghostty")
        second.restartIdentity = identity("Other terminal", app: "com.mitchellh.ghostty")
        let oldWorld = snapshotCurrentFrozenWorld()
        let correct = Workspace.get(byName: "4")
        first.bind(to: correct.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        second.bind(to: correct.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        first.restartIdentity = identity("New spinner", app: "com.mitchellh.ghostty")
        let latestWorld = snapshotCurrentFrozenWorld()
        first.unbindFromParent()
        second.unbindFromParent()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: latestWorld,
            pending: [PendingRestartSnapshot(world: oldWorld, remainingWindowIds: [1, 2])]))
        XCTAssertFalse(workspaceHasPendingRestartWindows("2"))
        for id: UInt32 in [1, 2] {
            let current = TestWindow.new(id: id, parent: focus.workspace.rootTilingContainer)
            current.restartIdentity = identity("Another title", app: "com.mitchellh.ghostty")
            let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: current)
            XCTAssertTrue(restored)
            XCTAssertEqual(current.nodeWorkspace?.name, "4")
        }
        XCTAssertEqual(pendingRestartWindowCount, 0)
    }

    func testSupersessionDoesNotMergeRecycledIdsFromDifferentProcessLaunches() {
        let workspace = Workspace.get(byName: "2")
        let first = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        first.restartIdentity = identity("First", launch: 10)
        let oldWorld = snapshotCurrentFrozenWorld()
        first.restartIdentity = identity("Second", launch: 20)
        let latestWorld = snapshotCurrentFrozenWorld()
        let snapshots = discardSupersededRestartAssignments([
            PendingRestartSnapshot(world: oldWorld, remainingWindowIds: [1]),
            PendingRestartSnapshot(world: latestWorld, remainingWindowIds: [1]),
        ])
        XCTAssertEqual(snapshots.map(\.remainingWindowIds), [[1], [1]])
    }

    func testSavingCurrentPlacementDropsOlderPendingCopy() {
        let oldWorkspace = Workspace.get(byName: "2")
        let window = TestWindow.new(id: 1, parent: oldWorkspace.rootTilingContainer)
        window.restartIdentity = identity("Old title")
        let oldWorld = snapshotCurrentFrozenWorld()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: oldWorld, pending: nil))
        window.bind(to: Workspace.get(byName: "4").rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        window.restartIdentity = identity("Changed title")
        let saved = makeRestartEnvelope()
        XCTAssertTrue((saved.pending ?? []).allSatisfy { !$0.remainingWindowIds.contains(1) })
        XCTAssertTrue(saved.world.workspaces.contains { $0.name == "4" && collectFrozenWindows($0)[1] != nil })
    }

    func testReopenedWindowReturnsToSameNumberedWorkspaceAndProject() async throws {
        let workspace = Workspace.get(byName: "5")
        workspace.assignProject("project-2")
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        original.restartIdentity = identity("Report")
        let world = snapshotCurrentFrozenWorld()
        original.unbindFromParent()
        removeWorkspaceFromRegistry(workspace, forgetLabel: true)
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: world, pending: nil))
        Workspace.reconcileWorkspaceState()
        XCTAssertNotNil(Workspace.existing(byName: "5"))
        let reopened = TestWindow.new(id: 99, parent: focus.workspace.rootTilingContainer)
        reopened.restartIdentity = identity("Report", pid: 20, launch: 20)
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: reopened)
        XCTAssertTrue(restored)
        XCTAssertEqual(reopened.nodeWorkspace?.name, "5")
        XCTAssertEqual(reopened.nodeWorkspace?.projectId, "project-2")
        XCTAssertFalse(workspaceHasPendingRestartWindows("5"))
    }

    func testRecycledIdDoesNotInheritAnotherAppsWorkspace() async throws {
        let workspace = Workspace.get(byName: "3")
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        original.restartIdentity = identity("Report")
        let world = snapshotCurrentFrozenWorld()
        original.unbindFromParent()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: world, pending: nil))
        let unrelated = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        unrelated.restartIdentity = identity("Report", app: "test.browser")
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: unrelated)
        XCTAssertFalse(restored)
        XCTAssertNotEqual(unrelated.nodeWorkspace?.name, "3")
    }

    /// Two windows of one app the other evidence cannot tell apart: saved ids 1 and 2 on
    /// workspaces 3 and 5, reopened under ids 90 and 91 of a new process.
    private func twoIdenticalSavedWindows(leftFrame: CGRect?, rightFrame: CGRect?) -> [FrozenWindow] {
        let first = TestWindow.new(id: 1, parent: Workspace.get(byName: "3").rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: Workspace.get(byName: "5").rootTilingContainer)
        first.restartIdentity = identity("Windows App", frame: leftFrame)
        second.restartIdentity = identity("Windows App", frame: rightFrame)
        return [FrozenWindow(first), FrozenWindow(second)]
    }

    func testIdenticalWindowsPairByFrameWhenTheyReopenInAnotherOrder() {
        let left = CGRect(x: 0, y: 0, width: 800, height: 600), right = CGRect(x: 900, y: 0, width: 800, height: 600)
        let saved = twoIdenticalSavedWindows(leftFrame: left, rightFrame: right)
        // The window now at the right edge is the lower id, so creation order alone would swap them.
        let nowRight = identity("Windows App", pid: 20, launch: 20, frame: right.offsetBy(dx: 3, dy: -2))
        let nowLeft = identity("Windows App", pid: 20, launch: 20, frame: left.offsetBy(dx: -4, dy: 1))
        let live = [(90 as UInt32, nowRight), (91 as UInt32, nowLeft)]
        XCTAssertEqual(matchRestartWindow(id: 90, identity: nowRight, saved: saved, live: live), 2)
        XCTAssertEqual(matchRestartWindow(id: 91, identity: nowLeft, saved: saved, live: live), 1)
    }

    func testIdenticalWindowsPairInCreationOrderWhenFramesDoNotDecide() {
        let saved = twoIdenticalSavedWindows(leftFrame: nil, rightFrame: nil)
        let live = [(90 as UInt32, identity("Windows App", pid: 20, launch: 20)),
                    (91 as UInt32, identity("Windows App", pid: 20, launch: 20))]
        XCTAssertEqual(matchRestartWindow(id: 90, identity: live[0].1, saved: saved, live: live), 1)
        XCTAssertEqual(matchRestartWindow(id: 91, identity: live[1].1, saved: saved, live: live), 2)
    }

    func testIdenticalWindowsWaitUntilEveryLiveWindowIsSeenAndSkipClaimedOnes() {
        let saved = twoIdenticalSavedWindows(leftFrame: nil, rightFrame: nil)
        let only = identity("Windows App", pid: 20, launch: 20)
        XCTAssertNil(matchRestartWindow(id: 90, identity: only, saved: saved, live: [(90, only)]),
            "One live window of two saved is not enough to pair")
        // Window 90 already took saved 1; the remaining saved window is the sole candidate again.
        let remaining = [saved[1]]
        XCTAssertEqual(matchRestartWindowIndex(id: 91, identity: only, saved: remaining,
            live: [(90, only), (91, only)], claimed: [90]).map { remaining[$0].id }, 2)
    }

    func testSavedFrameFieldIsOptionalWhenLoadingOlderFiles() throws {
        let old = #"{"bundleId":"a","pid":1,"title":"T"}"#
        let decoded = try JSONDecoder().decode(RestartWindowIdentity.self, from: Data(old.utf8))
        XCTAssertNil(decoded.frame)
        let withFrame = identity("T", frame: CGRect(x: 1, y: 2, width: 3, height: 4))
        let roundTrip = try JSONDecoder().decode(RestartWindowIdentity.self, from: JSONEncoder().encode(withFrame))
        XCTAssertEqual(roundTrip.frame, withFrame.frame)
    }

    func testAmbiguousSavedOrLiveTitlesAreNotGuessed() {
        let workspace = Workspace.get(byName: "3")
        let first = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        first.restartIdentity = identity("Untitled")
        second.restartIdentity = identity("Untitled")
        let liveIdentity = identity("Untitled", pid: 20, launch: 20)
        XCTAssertNil(matchRestartWindow(id: 99, identity: liveIdentity,
            saved: [FrozenWindow(first), FrozenWindow(second)], live: [(99, liveIdentity)]))
        XCTAssertNil(matchRestartWindow(id: 99, identity: liveIdentity,
            saved: [FrozenWindow(first)], live: [(99, liveIdentity), (100, liveIdentity)]))
        XCTAssertEqual(matchRestartWindow(id: 1, identity: identity("Changed title"),
            saved: [FrozenWindow(first), FrozenWindow(second)], live: [(1, identity("Changed title"))]), 1)
    }

    func testMissingFirstWindowDoesNotBlockRestoringLaterSibling() async throws {
        let workspace = Workspace.get(byName: "5")
        let missing = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let later = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let world = snapshotCurrentFrozenWorld()
        missing.unbindFromParent()
        later.unbindFromParent()
        let reopened = TestWindow.new(id: 99, parent: focus.workspace.rootTilingContainer)
        let restored = try await restoreFrozenWorldIfNeeded(world, newlyDetectedWindow: reopened,
            matchedWindows: [2: reopened], restoreVisibleWorkspaces: false)
        XCTAssertTrue(restored)
        XCTAssertEqual(reopened.nodeWorkspace?.name, "5")
        XCTAssertTrue(workspace.rootTilingContainer.allLeafWindowsRecursive.contains(reopened))
    }

    func testLateLaunchDoesNotMoveAlreadyRestoredWindowBack() async throws {
        let workspace = Workspace.get(byName: "3")
        let first = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        first.restartIdentity = identity("First")
        second.restartIdentity = identity("Second")
        let world = snapshotCurrentFrozenWorld()
        first.unbindFromParent()
        second.unbindFromParent()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: world, pending: nil))
        let reopenedFirst = TestWindow.new(id: 99, parent: focus.workspace.rootTilingContainer)
        reopenedFirst.restartIdentity = identity("First", pid: 20, launch: 20)
        let firstRestored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: reopenedFirst)
        XCTAssertTrue(firstRestored)
        reopenedFirst.bindAsFloatingWindow(to: Workspace.get(byName: "7"))
        let reopenedSecond = TestWindow.new(id: 100, parent: focus.workspace.rootTilingContainer)
        reopenedSecond.restartIdentity = identity("Second", pid: 20, launch: 20)
        let secondRestored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: reopenedSecond)
        XCTAssertTrue(secondRestored)
        XCTAssertEqual(reopenedSecond.nodeWorkspace?.name, "3")
        XCTAssertEqual(reopenedFirst.nodeWorkspace?.name, "7")
    }

    func testAutomaticWorkspaceKeepsItsSavedDisplayNumber() async throws {
        let first = Workspace.get(byName: "__internal_auto_workspace_1")
        first.markAsAutomaticallyNamed()
        let second = Workspace.get(byName: "__internal_auto_workspace_2")
        second.markAsAutomaticallyNamed()
        let one = TestWindow.new(id: 1, parent: first.rootTilingContainer)
        let two = TestWindow.new(id: 2, parent: second.rootTilingContainer)
        one.restartIdentity = identity("First")
        two.restartIdentity = identity("Second")
        let savedIndex = automaticWorkspaceDisplayIndex(second, focusedWorkspace: first)
        let world = snapshotCurrentFrozenWorld()
        one.unbindFromParent()
        two.unbindFromParent()
        removeWorkspaceFromRegistry(first, forgetLabel: true)
        removeWorkspaceFromRegistry(second, forgetLabel: true)
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: world, pending: nil))
        Workspace.reconcileWorkspaceState()
        let restored = try XCTUnwrap(Workspace.existing(byName: second.name))
        XCTAssertEqual(automaticWorkspaceDisplayIndex(restored, focusedWorkspace: focus.workspace), savedIndex)
        XCTAssertTrue(isUserFacingWorkspace(restored))
    }

    func testCorruptPrimaryFallsBackToLastReadableSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("window-state.json")
        let workspace = Workspace.get(byName: "5")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.restartIdentity = identity("Report")
        try saveRestartEnvelope(makeRestartEnvelope(), to: url)
        window.bindAsFloatingWindow(to: Workspace.get(byName: "7"))
        try saveRestartEnvelope(makeRestartEnvelope(), to: url)
        try Data("broken".utf8).write(to: url)
        let recovered = try XCTUnwrap(loadRestartEnvelope(from: url))
        XCTAssertEqual(recovered.world.workspaces.first { collectFrozenWindows($0)[1] != nil }?.name, "5")
    }

    func testPendingWindowSurvivesSavingAndAnotherRestart() async throws {
        let workspace = Workspace.get(byName: "5")
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        original.restartIdentity = identity("Report")
        rememberRestartWindowBeforeAppTermination(original)
        original.unbindFromParent()
        let persisted = try JSONDecoder().decode(PersistedFrozenWorldEnvelope.self,
            from: JSONEncoder().encode(makeRestartEnvelope()))
        resetPersistedFrozenWorldForTests()
        preparePersistedFrozenWorldForStartup(persisted)
        let reopened = TestWindow.new(id: 99, parent: focus.workspace.rootTilingContainer)
        reopened.restartIdentity = identity("Report", pid: 20, launch: 20)
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: reopened)
        XCTAssertTrue(restored)
        XCTAssertEqual(reopened.nodeWorkspace?.name, "5")
    }

    func testOldIdOnlyStateCannotMoveAnUnrelatedWindow() async throws {
        let workspace = Workspace.get(byName: "5")
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let legacy = snapshotCurrentFrozenWorld()
        original.unbindFromParent()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 1, world: legacy, pending: nil))
        let unrelated = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        unrelated.restartIdentity = identity("Other")
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: unrelated)
        XCTAssertFalse(restored)
        XCTAssertFalse(workspaceHasPendingRestartWindows("5"))
    }

    func testDocumentMatchSurvivesTitleChangeAndDistinguishesSameTitles() {
        let workspace = Workspace.get(byName: "3")
        let first = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        first.restartIdentity = identity("Report", document: "file:///one/report.txt")
        second.restartIdentity = identity("Report", document: "file:///two/report.txt")
        let reopened = identity("Report — modified", pid: 20, launch: 20, document: "file:///two/report.txt")
        let other = identity("Report", pid: 20, launch: 20, document: "file:///one/report.txt")
        XCTAssertEqual(matchRestartWindow(id: 99, identity: reopened,
            saved: [FrozenWindow(first), FrozenWindow(second)], live: [(99, reopened), (100, other)]), 2)
    }

    func testConflictingDocumentOrIdentifierCannotFallBackToSameTitle() {
        let workspace = Workspace.get(byName: "3")
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        original.restartIdentity = identity("Report", document: "file:///old.txt", identifier: "editor-one")
        for current in [identity("Report", pid: 20, launch: 20, document: "file:///different.txt"),
                        identity("Report", pid: 20, launch: 20, identifier: "editor-two")] {
            XCTAssertNil(matchRestartWindow(id: 99, identity: current,
                saved: [FrozenWindow(original)], live: [(99, current)]))
        }
    }

    func testSoleWindowOfRelaunchedAppMatchesDespiteChangedTitle() {
        let workspace = Workspace.get(byName: "2")
        let chat = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        chat.restartIdentity = identity("Chat | Alice")
        let reopened = identity("Chat | Bob", pid: 20, launch: 20)
        XCTAssertEqual(matchRestartWindow(id: 99, identity: reopened,
            saved: [FrozenWindow(chat)], live: [(99, reopened)]), 1)
        XCTAssertNil(matchRestartWindow(id: 99, identity: reopened,
            saved: [FrozenWindow(chat)], live: [(99, reopened), (100, identity("Chat | Carol", pid: 20, launch: 20))]),
            "a second live window makes the match a guess")
        let other = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        other.restartIdentity = identity("Chat | Dave")
        XCTAssertNil(matchRestartWindow(id: 99, identity: reopened,
            saved: [FrozenWindow(chat), FrozenWindow(other)], live: [(99, reopened)]))
    }

    func testWindowsClosedByQuittingAppAreRememberedOnlyWhenItTerminates() {
        let workspace = Workspace.get(byName: "3")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.restartIdentity = identity("Notes")
        rememberWindowClosedByRunningApp(window, pid: 10)
        XCTAssertTrue(runtime.recovery.restartSnapshots.isEmpty, "a running app may have closed it explicitly")
        rememberClosedWindowsOfTerminatedApp(pid: 10)
        XCTAssertEqual(runtime.recovery.restartSnapshots.map(\.snapshot.remainingWindowIds), [[1]])
        XCTAssertEqual(runtime.recovery.restartSnapshots.first?.snapshot.world.workspaces.map(\.name), ["3"])

        rememberWindowClosedByRunningApp(window, pid: 11)
        forgetWindowsClosedByRunningApp(pid: 11)
        rememberClosedWindowsOfTerminatedApp(pid: 11)
        XCTAssertEqual(runtime.recovery.restartSnapshots.count, 1, "a new window showed the app kept running")
    }

    func testIdentifierCanRestoreWithoutTitleButGenericIdentifiersRemainAmbiguous() {
        let workspace = Workspace.get(byName: "3")
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        original.restartIdentity = identity("", identifier: "editor")
        let current = identity("", pid: 20, launch: 20, identifier: "editor")
        XCTAssertEqual(matchRestartWindow(id: 99, identity: current,
            saved: [FrozenWindow(original)], live: [(99, current)]), 1)
        XCTAssertNil(matchRestartWindow(id: 99, identity: current,
            saved: [FrozenWindow(original)], live: [(99, current), (100, current)]))
    }

    func testSharedDocumentCanBeDisambiguatedByWindowIdentifier() {
        let workspace = Workspace.get(byName: "3")
        let first = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        first.restartIdentity = identity("Report", document: "file:///report.txt", identifier: "first")
        second.restartIdentity = identity("Report", document: "file:///report.txt", identifier: "second")
        let current = identity("New title", pid: 20, launch: 20, document: "file:///report.txt", identifier: "second")
        let other = identity("Report", pid: 20, launch: 20, document: "file:///report.txt", identifier: "first")
        XCTAssertEqual(matchRestartWindow(id: 99, identity: current,
            saved: [FrozenWindow(first), FrozenWindow(second)], live: [(99, current), (100, other)]), 2)
    }

    func testIdentityDecodesPreviousTitleOnlyFormat() throws {
        let old = Data(#"{"bundleId":"test.editor","pid":10,"launchDate":0,"title":"Report"}"#.utf8)
        let decoded = try JSONDecoder().decode(RestartWindowIdentity.self, from: old)
        XCTAssertNil(decoded.documentURL)
        XCTAssertNil(decoded.accessibilityIdentifier)
        XCTAssertEqual(decoded.title, "Report")
        let rich = identity("Report", document: "file:///report.txt", identifier: "editor")
        XCTAssertEqual(try JSONDecoder().decode(RestartWindowIdentity.self, from: JSONEncoder().encode(rich)), rich)
    }

    func testCollidingOldIdsSelectCorrectSnapshotByDocument() async throws {
        let firstWorkspace = Workspace.get(byName: "3")
        let first = TestWindow.new(id: 1, parent: firstWorkspace.rootTilingContainer)
        first.restartIdentity = identity("Report", document: "file:///first.txt")
        let firstWorld = snapshotCurrentFrozenWorld()
        first.unbindFromParent()
        let secondWorkspace = Workspace.get(byName: "5")
        let second = TestWindow.new(id: 1, parent: secondWorkspace.rootTilingContainer)
        // The colliding ID belongs to a different app launch. Within one verified
        // launch, a newer snapshot of that same ID supersedes the old placement.
        second.restartIdentity = identity("Report", pid: 11, launch: 11, document: "file:///second.txt")
        let secondWorld = snapshotCurrentFrozenWorld()
        second.unbindFromParent()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: secondWorld,
            pending: [PendingRestartSnapshot(world: firstWorld, remainingWindowIds: [1])]))
        let current = TestWindow.new(id: 99, parent: focus.workspace.rootTilingContainer)
        current.restartIdentity = identity("Report", pid: 20, launch: 20, document: "file:///second.txt")
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: current)
        XCTAssertTrue(restored)
        XCTAssertEqual(current.nodeWorkspace?.name, "5")
        XCTAssertTrue(workspaceHasPendingRestartWindows("3"))
    }

    private func prepareDelayedWindow(floating: Bool = false) -> TestWindow {
        let workspace = Workspace.get(byName: "5")
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        original.restartIdentity = identity("Report", document: "file:///report.txt")
        if floating {
            original.bindAsFloatingWindow(to: workspace)
            original.recordAuthoritativeActualRect(Rect(topLeftX: 0, topLeftY: 0, width: 640, height: 480))
        }
        let world = snapshotCurrentFrozenWorld()
        original.unbindFromParent()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: world, pending: nil))
        let current = TestWindow.new(id: 99, parent: focus.workspace.rootTilingContainer)
        current.restartIdentity = identity("", pid: 20, launch: 20)
        trackPendingRestartWindow(current)
        return current
    }

    func testRetryRestoresWindowAndFloatingSizeWhenDocumentBecomesAvailable() async throws {
        let current = prepareDelayedWindow(floating: true)
        current.restartIdentity = identity("Changed title", pid: 20, launch: 20, document: "file:///report.txt")
        try await retryPendingRestartWindows()
        XCTAssertEqual(current.nodeWorkspace?.name, "5")
        XCTAssertTrue(current.parent is Workspace)
        let rect = try await current.getAxRect()
        XCTAssertEqual(rect?.size, CGSize(width: 640, height: 480))
    }

    func testRetryDoesNotOverrideUserPlacement() async throws {
        let current = prepareDelayedWindow()
        current.bindAsFloatingWindow(to: Workspace.get(byName: "7"))
        current.restartIdentity = identity("Report", pid: 20, launch: 20, document: "file:///report.txt")
        try await retryPendingRestartWindows()
        XCTAssertEqual(current.nodeWorkspace?.name, "7")
        XCTAssertTrue(workspaceHasPendingRestartWindows("5"))
    }

    func testDeletingWorkspaceDiscardsItsPendingAssignments() async throws {
        let current = prepareDelayedWindow()
        removeWorkspaceFromRegistry(try XCTUnwrap(Workspace.existing(byName: "5")), forgetLabel: true)
        current.restartIdentity = identity("Report", pid: 20, launch: 20, document: "file:///report.txt")
        try await retryPendingRestartWindows()
        XCTAssertNil(Workspace.existing(byName: "5"))
        XCTAssertEqual(pendingRestartWindowCount, 0)
    }

    func testLateArrivalPreservesCurrentProjectAndNumbering() async throws {
        let current = prepareDelayedWindow()
        let destination = try XCTUnwrap(Workspace.existing(byName: "5"))
        destination.restoredDisplayIndex = 5
        destination.assignProject("project-2")
        XCTAssertNil(destination.restoredDisplayIndex)
        current.restartIdentity = identity("Report", pid: 20, launch: 20, document: "file:///report.txt")
        try await retryPendingRestartWindows()
        XCTAssertEqual(current.nodeWorkspace, destination)
        XCTAssertEqual(destination.projectId, "project-2")
        XCTAssertNil(destination.restoredDisplayIndex)
    }

    func testDisplayUuidFollowsMonitorAfterRearrangementAndRejectsReplacement() {
        let rect = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        let movedRect = Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)
        let original = TestMonitor(displayUUID: "external", monitorAppKitNsScreenScreensId: 1,
            name: "External", rect: rect, visibleRect: rect, isMain: false)
        let moved = TestMonitor(displayUUID: "external", monitorAppKitNsScreenScreensId: 2,
            name: "External", rect: movedRect, visibleRect: movedRect, isMain: false)
        let replacement = TestMonitor(displayUUID: "replacement", monitorAppKitNsScreenScreensId: 1,
            name: "Replacement", rect: rect, visibleRect: rect, isMain: true)
        let frozen = FrozenMonitor(original)
        XCTAssertEqual(frozen.resolve(in: [replacement, moved])?.displayUUID, "external")
        XCTAssertEqual(frozen.preferredPoint(in: [replacement, moved]), movedRect.topLeftCorner)
        XCTAssertNil(frozen.resolve(in: [replacement]))
    }

    func testLegacyMonitorSnapshotRetainsCoordinateFallback() throws {
        let encoded = try JSONEncoder().encode(FrozenMonitor(mainMonitor))
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        old.removeValue(forKey: "displayUUID")
        let decoded = try JSONDecoder().decode(FrozenMonitor.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(decoded.resolve(in: [mainMonitor])?.rect.topLeftCorner, mainMonitor.rect.topLeftCorner)
    }

    func testDeletedWorkspaceIsNotRecreatedFromAnotherPendingWindowSnapshot() throws {
        let firstWorkspace = Workspace.get(byName: "3")
        let first = TestWindow.new(id: 1, parent: firstWorkspace.rootTilingContainer)
        first.restartIdentity = identity("First")
        let secondWorkspace = Workspace.get(byName: "5")
        let second = TestWindow.new(id: 2, parent: secondWorkspace.rootTilingContainer)
        second.restartIdentity = identity("Second")
        let world = snapshotCurrentFrozenWorld()
        first.unbindFromParent()
        second.unbindFromParent()
        preparePersistedFrozenWorldForStartup(PersistedFrozenWorldEnvelope(version: 2, world: world, pending: nil))
        removeWorkspaceFromRegistry(firstWorkspace, forgetLabel: true)
        let saved = makeRestartEnvelope()
        resetPersistedFrozenWorldForTests()
        preparePersistedFrozenWorldForStartup(saved)
        XCTAssertNil(Workspace.existing(byName: "3"))
        XCTAssertTrue(workspaceHasPendingRestartWindows("5"))
    }

    func testFloatingSizeAndManualTileWidthSurvivePersistenceAndNewWindowIds() async throws {
        let workspace = Workspace.get(byName: "5")
        let original = TestWindow.new(id: 1, parent: workspace,
            rect: Rect(topLeftX: 50, topLeftY: 80, width: 640, height: 480))
        original.restartIdentity = identity("Report")
        original.lastFloatingSize = CGSize(width: 200, height: 100) // Older remembered size.
        original.singleWindowManualWidth = 900
        let encoded = try JSONEncoder().encode(makeRestartEnvelope())
        let saved = try JSONDecoder().decode(PersistedFrozenWorldEnvelope.self, from: encoded)
        original.unbindFromParent()
        preparePersistedFrozenWorldForStartup(saved)
        let reopened = TestWindow.new(id: 99, parent: focus.workspace.rootTilingContainer,
            rect: Rect(topLeftX: 100, topLeftY: 120, width: 300, height: 200))
        reopened.restartIdentity = identity("Report", pid: 20, launch: 20)
        let restored = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: reopened)
        XCTAssertTrue(restored)
        XCTAssertTrue(workspace.floatingWindows.contains(reopened))
        let rect = try await reopened.getAxRect()
        XCTAssertEqual(rect?.size, CGSize(width: 640, height: 480))
        XCTAssertEqual(reopened.lastFloatingSize, CGSize(width: 640, height: 480))
        XCTAssertEqual(reopened.singleWindowManualWidth, 900)
    }

    func testRememberedFloatingSizeOfTiledWindowIsNotReplacedByTileSize() {
        let workspace = Workspace.get(byName: "5")
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer,
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080))
        original.lastFloatingSize = CGSize(width: 640, height: 480)
        let frozen = FrozenWindow(original)
        XCTAssertEqual(frozen.lastFloatingSize, CGSize(width: 640, height: 480))
        original.lastFloatingSize = nil
        applyFrozenWindowState(original, frozen)
        XCTAssertEqual(original.lastFloatingSize, CGSize(width: 640, height: 480))
    }

    func testFloatingSizeFitsAvailableMonitorAndSkipsFullscreenOrMinimizedWindows() async throws {
        let workspace = Workspace.get(byName: "5")
        let original = TestWindow.new(id: 1, parent: workspace,
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 5000, height: 4000))
        let frozen = FrozenWindow(original)
        await restoreFrozenFloatingSize(original, frozen, on: workspace)
        let resized = try await original.getAxRect()
        XCTAssertEqual(resized?.size, workspace.workspaceMonitor.visibleRect.size)
        for state in 0..<3 {
            original.nativeIsMacosFullscreen = state == 0
            original.nativeIsMacosMinimized = state == 1
            original.isFullscreen = state == 2
            original.setAxFrame(nil, CGSize(width: 100, height: 100))
            await restoreFrozenFloatingSize(original, frozen, on: workspace)
            let unchanged = try await original.getAxRect()
            XCTAssertEqual(unchanged?.size, CGSize(width: 100, height: 100))
        }
    }

    func testOldSnapshotWithoutSizesPreservesCurrentDefaults() throws {
        let workspace = Workspace.get(byName: "5")
        let original = TestWindow.new(id: 1, parent: workspace)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(FrozenWindow(original))) as? [String: Any])
        old.removeValue(forKey: "lastFloatingSize")
        old.removeValue(forKey: "singleWindowManualWidth")
        let decoded = try JSONDecoder().decode(FrozenWindow.self, from: JSONSerialization.data(withJSONObject: old))
        original.lastFloatingSize = CGSize(width: 640, height: 480)
        applyFrozenWindowState(original, decoded)
        XCTAssertEqual(original.lastFloatingSize, CGSize(width: 640, height: 480))
        XCTAssertNil(decoded.singleWindowManualWidth)
        old["lastFloatingSize"] = [-1, 100]
        old["singleWindowManualWidth"] = -100
        let malformed = try JSONDecoder().decode(FrozenWindow.self, from: JSONSerialization.data(withJSONObject: old))
        original.singleWindowManualWidth = 900
        applyFrozenWindowState(original, malformed)
        XCTAssertEqual(original.lastFloatingSize, CGSize(width: 640, height: 480))
        XCTAssertEqual(original.singleWindowManualWidth, 900)
        XCTAssertFalse(validRestoredWindowSize(CGSize(width: CGFloat.infinity, height: 100)))
    }

    func testColumnWidthsSurviveARestart() throws {
        let workspace = Workspace.get(byName: "5")
        let group = TilingContainer(parent: workspace.rootTilingContainer, adaptiveWeight: 1, .v, .tiles, index: INDEX_BIND_LAST)
        let window = TestWindow.new(id: 1, parent: group)
        _ = TestWindow.new(id: 2, parent: group)
        window.scrollingColumnWidth = 0.6
        group.scrollingColumnWidth = 0.7
        let frozenWindow = try JSONDecoder().decode(FrozenWindow.self, from: JSONEncoder().encode(FrozenWindow(window)))
        let frozenGroup = try JSONDecoder().decode(FrozenContainer.self, from: JSONEncoder().encode(FrozenContainer(group)))
        window.scrollingColumnWidth = nil
        applyFrozenWindowState(window, frozenWindow)
        XCTAssertEqual(window.scrollingColumnWidth, 0.6)
        XCTAssertEqual(frozenGroup.scrollingColumnWidth, 0.7)
        XCTAssertNil(validColumnShare(.nan))
        XCTAssertNil(validColumnShare(-1))
    }
}
