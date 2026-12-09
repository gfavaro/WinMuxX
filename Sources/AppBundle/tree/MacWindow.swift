import AppKit
import Common
import PrivateApi
import os

/// A native window may disappear while Accessibility and binding discovery suspend.
/// Recheck immediately before inserting a new managed node.
func canCommitWindowRegistration(windowStillExists: Bool, appTerminated: Bool) -> Bool {
    windowStillExists && !appTerminated
}

/// WindowServer IDs are not permanent identities. A delayed cleanup may only
/// mutate the registry entry that still points at the same window object.
func isCurrentWindowRegistration(_ registered: AnyObject?, candidate: AnyObject) -> Bool {
    registered === candidate
}

final class MacWindow: Window {
    let macApp: any WindowApplication
    @MainActor override var minimumLayoutSize: CGSize { learnedMinimum.size }

    @MainActor private(set) var learnedMinimum = LearnedWindowMinimum()
    @MainActor private var minimumObservation: Task<Void, Never>?
    @MainActor private var frameRequestCounter = GenerationCounter()
    @MainActor private var minimumRequest: (point: CGPoint?, size: CGSize?)?

    @MainActor
    func resetLearnedMinimum() {
        frameRequestCounter.advance()
        minimumObservation?.cancel()
        minimumObservation = nil
        minimumRequest = nil
        learnedMinimum = LearnedWindowMinimum()
    }

    @MainActor
    func forgetProvisionalMinimumEvidence() { learnedMinimum.forgetProvisionalEvidence() }

    @MainActor
    func restoreLearnedMinimum(_ size: CGSize?, savedBundleId: String?, generation: MinimumEvidenceGeneration) {
        guard let size, size.width.isFinite, size.height.isFinite,
              size.width >= 0, size.height >= 0, size != .zero,
              PersistedAppMinimums.shared.acceptsEvidence(generation, for: macApp.rawAppBundleId,
                                                           savedBundleId: savedBundleId) else { return }
        learnedMinimum = LearnedWindowMinimum(size: size)
    }
    private var prevUnhiddenProportionalPositionInsideWorkspaceRect: CGPoint?
    private var workspaceReveal = WorkspaceWindowRevealState()
    /// The corner the window is parked in, together with the monitor rect it was parked
    /// against: when the monitor's geometry changes (or the workspace moves to another
    /// monitor), the old corner position is wrong and the window must be re-parked even
    /// though the corner still matches. One value so the two can't desync.
    private var hiddenInCorner: (corner: OptimalHideCorner, monitorVisibleRect: Rect)?
    /// Re-parking tries for an app that keeps moving its parked window back.
    private var reparkBudget = FrameRecoveryBudget()

    @MainActor
    private init(_ id: UInt32, _ actor: any WindowApplication, lastFloatingSize: CGSize?, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.macApp = actor
        if !isUnitTest, let size = PersistedAppMinimums.shared.size(for: actor.rawAppBundleId) {
            learnedMinimum = LearnedWindowMinimum(size: size)
        }
        super.init(id: id, actor, lastFloatingSize: lastFloatingSize, parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static var allWindowsMap: [UInt32: MacWindow] = [:]
    @MainActor private static var cachedAllWindows: [MacWindow]?
    @MainActor static var allWindows: [MacWindow] {
        // Hot loops read this per refresh; the map only mutates at registration
        // and garbageCollect, which both invalidate the cache.
        if let cachedAllWindows { return cachedAllWindows }
        let all = Array(allWindowsMap.values)
        cachedAllWindows = all
        return all
    }

    @MainActor
    @discardableResult
    static func getOrRegister(windowId: UInt32, macApp: any WindowApplication) async throws -> MacWindow? {
        // Focus/main-window AX attributes can continue reporting a closed id.
        // Never let the fast focus path recreate its layout node.
        if !runtime.windowServer.exists(windowId) {
            allWindowsMap[windowId]?.garbageCollect(skipClosedWindowsCache: false)
            // WindowServer confirms it is gone: closed, not missing.
            invalidateClosedWindowsCacheForNativeClosure(windowId)
            return nil
        }
        if let existing = allWindowsMap[windowId] {
            // No AX round-trip for known windows: this runs for every window on every refresh
            // barrier, and lastKnownActualRect stays correct without polling because moved /
            // resized AX events invalidate it and consumers re-fetch on demand.
            return existing
        }
        let creationWorkspace = isStartup ? nil : focus.workspace
        let rect = try await macApp.getAxRect(windowId)
        try checkCancellation()
        guard canCommitWindowRegistration(windowStillExists: runtime.windowServer.exists(windowId),
                                          appTerminated: macApp.isTerminated) else { return nil }
        let data = try await unbindAndGetBindingDataForNewWindow(
            windowId,
            macApp,
            isStartup
                ? (rect?.center.monitorApproximation ?? mainMonitor).activeWorkspace
                : creationWorkspace ?? focus.workspace,
            window: nil,
            newlyOpened: !isStartup,
        )

        // The AX/binding awaits can outlive this native window. Never insert its
        // stale layout node or stage a recovery frame after confirmed closure.
        try checkCancellation()
        guard canCommitWindowRegistration(windowStillExists: runtime.windowServer.exists(windowId),
                                          appTerminated: macApp.isTerminated) else { return nil }
        // atomic synchronous section
        if let existing = allWindowsMap[windowId] { return existing }
        let window = MacWindow(windowId, macApp, lastFloatingSize: rect?.size, parent: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        window.recordAuthoritativeActualRect(rect)
        allWindowsMap[windowId] = window
        cachedAllWindows = nil
        WindowRecoveryController.shared.stageOriginalFrame(window, originalRect: rect)

        try await WindowDetectionOperations.shared.run(window) {
            window.restartIdentity = try? await macApp.getRestartWindowIdentity(windowId)
            try WindowDetectionOperations.current?.check()
            if window.restartIdentity == nil, let bundleId = macApp.rawAppBundleId {
                window.restartIdentity = RestartWindowIdentity(bundleId: bundleId, pid: macApp.pid,
                    launchDate: macApp.launchDate, title: "")
            }
            if isStartup, await WindowRecoveryController.shared.restoreParkedOrphanBeforeRestartMatching(window),
               let restoredIdentity = try? await macApp.getRestartWindowIdentity(windowId) {
                window.restartIdentity = restoredIdentity
            }
            try WindowDetectionOperations.current?.check()
            try await debugWindowsIfRecording(window)
            try WindowDetectionOperations.current?.check()
            let didRestorePersistedFrozenWorld = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: window)
            try WindowDetectionOperations.current?.check()
            let didRestoreClosedWindowsCache = didRestorePersistedFrozenWorld ? false : try await restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: window)
            try WindowDetectionOperations.current?.check()
            if !didRestorePersistedFrozenWorld && !didRestoreClosedWindowsCache {
                try await tryOnWindowDetected(window)
                try WindowDetectionOperations.current?.check()
            }
            if window.parent is TilingContainer { forgetWindowsClosedByRunningApp(pid: macApp.pid) }
            if !didRestorePersistedFrozenWorld {
                trackPendingRestartWindow(window)
                if window.parent is TilingContainer || window.parent is Workspace {
                    invalidateLateRestartTreeRestoration()
                }
            }
        }
        // A cancelled detection must not schedule popup work for a recycled ID.
        guard allWindowsMap[windowId] === window else { return nil }
        if window.parent is MacosPopupWindowsContainer { WindowDetectionOperations.shared.schedulePopupChecks(window) }
        return window
    }

    func isWindowHeuristic(_ windowLevel: MacOsWindowLevel?) async throws -> Bool { // todo cache
        try await macApp.isWindowHeuristic(windowId, windowLevel)
    }

    func isDialogHeuristic(_ windowLevel: MacOsWindowLevel?) async throws -> Bool { // todo cache
        try await macApp.isDialogHeuristic(windowId, windowLevel)
    }

    func dumpAxInfo() async throws -> [String: Json] {
        try await macApp.dumpWindowAxInfo(windowId: windowId)
    }

    @MainActor
    override func readNativeState() async throws -> (fullscreen: Bool, minimized: Bool)? {
        do { return try await macApp.readNativeState(windowId) }
        catch let failure as AXReadFailure where failure.code == .cannotComplete { return nil }
    }

    func setNativeFullscreen(_ value: Bool) {
        macApp.setNativeFullscreen(windowId, value)
    }

    func setNativeMinimized(_ value: Bool) {
        macApp.setNativeMinimized(windowId, value)
    }

    // skipClosedWindowsCache is an optimization when it's definitely not necessary to cache closed window.
    //                        If you are unsure, it's better to pass `false`
    @MainActor
    func garbageCollect(skipClosedWindowsCache: Bool) {
        // The same WindowServer ID may already belong to a newly registered window.
        // Do not cancel its jobs, erase its recovery state, or remove its border.
        guard isCurrentWindowRegistration(MacWindow.allWindowsMap[windowId], candidate: self) else { return }
        WindowDetectionOperations.shared.cancel(self)
        forgetPendingRestartWindow(windowId)
        if MacWindow.allWindowsMap[windowId] != nil {
            if macApp.isTerminated {
                rememberRestartWindowBeforeAppTermination(self)
            } else if !skipClosedWindowsCache {
                // A native closure, not a WinMuxX close command or project deletion.
                rememberWindowClosedByRunningApp(self, pid: macApp.pid)
            }
        }
        runtime.windowMotion.forget(windowId)
        runtime.frameRecovery.forget(windowId)
        reportedUnmovableWindows.remove(windowId)
        WindowBorderController.shared.remove(windowId: windowId)
        // macOS reuses window IDs; a later window must not inherit this one's corner radius.
        MacWindow.cachedAllWindows = nil
        if MacWindow.allWindowsMap.removeValue(forKey: windowId) == nil {
            return
        }
        WindowRecoveryController.shared.forget(self)
        resetLearnedMinimum()
        if !skipClosedWindowsCache { cacheClosedWindowIfNeeded() }
        // A quit app's windows are closed, not missing; relaunch placement is the restart snapshot's job.
        if macApp.isTerminated { invalidateClosedWindowsCacheForNativeClosure(windowId) }
        // Read before unbinding, which drops this window out of `focus`. A refresh session's
        // snapshot predates macOS' own post-close focus change, so it wins when there is one.
        let focusedWindowIdBeforeClosure = refreshSessionFocusSnapshot?.focus.windowId ?? focus.windowOrNil?.windowId
        let parent = unbindFromParent().parent
        let deadWindowWorkspace = parent.nodeWorkspace
        let currentFocus = focus
        let previousFocus = prevFocus
        let previousPreviousFocus = prevPrevFocus
        let refreshSnapshot = refreshSessionFocusSnapshot
        let refreshSnapshotCloseFallback = refreshSnapshot?.fallbackWhenFocusedWindowCloses?.liveOrNil
        let refreshSnapshotPreviousFocus = refreshSessionFocusSnapshot?.prevFocus?.liveOrNil
        let refreshSnapshotPreviousPreviousFocus = refreshSessionFocusSnapshot?.prevPrevFocus?.liveOrNil
        debugLog(.focus, "MacWindow.garbageCollect closing=\(windowId) currentFocus=\(debugDescribe(currentFocus)) prev=\(debugDescribe(previousFocus)) prevPrev=\(debugDescribe(previousPreviousFocus)) snapshot=\(debugDescribe(refreshSnapshot))"
        )
        if let replacementFocus = focusAfterWindowClosure(
            closingWindow: self,
            focusedWindowIdBeforeClosure: focusedWindowIdBeforeClosure,
            deadWindowWorkspace: deadWindowWorkspace,
            currentFocus: currentFocus,
            previousFocus: previousFocus,
            previousPreviousFocus: previousPreviousFocus,
            refreshSnapshotCloseFallback: refreshSnapshotCloseFallback,
            refreshSnapshotPreviousFocus: refreshSnapshotPreviousFocus,
            refreshSnapshotPreviousPreviousFocus: refreshSnapshotPreviousPreviousFocus,
            previousFocusedWorkspace: prevFocusedWorkspace,
            previousFocusedWorkspaceDate: prevFocusedWorkspaceDate,
        ) {
            switch parent.cases {
                case .tilingContainer, .workspace, .macosHiddenAppsWindowsContainer, .macosFullscreenWindowsContainer:
                    debugLog(.focus, "MacWindow.garbageCollect replacement closing=\(windowId) replacement=\(debugDescribe(replacementFocus))")
                    _ = setFocus(to: replacementFocus)
                    if replacementFocus.windowOrNil == nil, replacementFocus.workspace === deadWindowWorkspace {
                        holdFocusAfterLastWindowClosure(on: replacementFocus.workspace, appPid: macApp.pid)
                    }
                    if replacementFocus.windowOrNil != currentFocus.windowOrNil {
                        replacementFocus.windowOrNil?.nativeFocus()
                    }
                case .macosPopupWindowsContainer, .macosMinimizedWindowsContainer:
                    break // Don't switch back on popup destruction
            }
        }
    }

    @MainActor override var title: String { get async throws { try await macApp.getAxTitle(windowId) ?? "" } }
    @MainActor override var isMacosFullscreen: Bool { get async throws { try await macApp.isMacosNativeFullscreen(windowId) == true } }
    @MainActor override var isMacosMinimized: Bool { get async throws { try await macApp.isMacosNativeMinimized(windowId) == true } }

    @MainActor
    override func nativeFocus() {
        guard !isHiddenInCorner else { return }
        WorkspaceTransitionDiagnostics.record("focus", window: self, generation: workspaceReveal.generation)
        macApp.nativeFocus(windowId, forceRaise: false)
    }

    @MainActor
    func requestCloseForProjectDeletion(timeout: TimeInterval = 1.5) async -> Bool {
        guard (try? await macApp.pressCloseButton(windowId)) == true else { return false }
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            if (try? await macApp.containsAxWindow(windowId)) == false {
                garbageCollect(skipClosedWindowsCache: true)
                return true
            }
            // Woken by the window's destruction; the backstop covers a missed AX notification.
            await windowLifecycleChanges.nextChange(before: min(deadline, .now + .milliseconds(250)))
        }
        return false
    }

    override func closeAxWindow() {
        // Recovery forgets the window only once the close is confirmed (native notification or
        // WindowServer): a cancelled save dialog leaves it open.
        garbageCollect(skipClosedWindowsCache: true)
        macApp.closeAndUnregisterAxWindow(windowId)
    }

    // todo it's part of the window layout and should be moved to layoutRecursive.swift
    @MainActor
    func hideInCorner(_ corner: OptimalHideCorner, force: Bool = false) async throws {
                guard let nodeMonitor else { return }
        let wasHiddenInCorner = isHiddenInCorner
        // Don't accidentally override prevUnhiddenEmulationPosition in case of subsequent `hideInCorner` calls
        if !isHiddenInCorner {
            guard let windowRect = try await getAxRect() else { return }
            // Check for isHiddenInCorner for the second time because of the suspension point above
            if !isHiddenInCorner {
                let topLeftCorner = windowRect.topLeftCorner
                let monitorRect = windowRect.center.monitorApproximation.rect // Similar to layoutFloatingWindow. Non idempotent
                if !preserveRestoredWorkspacePreview, let preview = normalizedWorkspacePreviewFrame(
                    CGRect(origin: windowRect.topLeftCorner, size: windowRect.size),
                    origin: monitorRect.topLeftCorner, desktopSize: monitorRect.size)
                {
                    workspacePreviewFrame = preview
                }
                let absolutePoint = topLeftCorner - monitorRect.topLeftCorner
                // Startup cleanup may have moved native windows to a safe location.
                // Floating reveal must use the same saved position as its preview.
                prevUnhiddenProportionalPositionInsideWorkspaceRect = preserveRestoredWorkspacePreview
                    ? workspacePreviewFrame?.origin
                    : CGPoint(x: absolutePoint.x / monitorRect.width, y: absolutePoint.y / monitorRect.height)
            }
        }
        // A parking flag is only a hint: apps may reposition without AX events.
        // Query WindowServer before skipping the write, without paying an AX round-trip.
        var parkedFrame: CGRect?
        if !force, isHiddenInCorner, hiddenInCorner?.corner == corner,
           hiddenInCorner?.monitorVisibleRect == nodeMonitor.visibleRect {
            parkedFrame = runtime.windowServer.frame(windowId)
        }
        var effectiveCorner = corner
        var windowSize = parkedFrame?.size ?? .zero
        if corner == .bottomLeftCorner, parkedFrame == nil {
            if let size = try await getAxSize() { windowSize = size }
            else { effectiveCorner = .bottomRightCorner }
        }
        let p = workspaceParkingPoint(corner: effectiveCorner,
            visibleRect: CGRect(origin: nodeMonitor.visibleRect.topLeftCorner, size: nodeMonitor.visibleRect.size),
            windowSize: windowSize, zeroOffset: macApp.appId == .zoom)
        guard !WindowRecoveryController.shared.suppressAutomaticFrameWrites else {
            // No write was attempted: don't leave the window logically hidden.
            if !wasHiddenInCorner { prevUnhiddenProportionalPositionInsideWorkspaceRect = nil }
            return
        }
        // A queued animation must not write its visible destination after parking.
        runtime.windowMotion.cancel(windowId)
        guard workspaceShouldRepark(parked: parkedFrame, requested: p,
            displays: monitors.map { CGRect(origin: $0.rect.topLeftCorner, size: $0.rect.size) }, budget: &reparkBudget) else {
            if !wasHiddenInCorner { prevUnhiddenProportionalPositionInsideWorkspaceRect = nil }
            return
        }
        // Complete parking before another workspace is revealed. AX frame writes
        // are otherwise queued, allowing outgoing windows to overlap the destination.
        workspaceReveal.park()
        WindowBorderController.shared.remove(windowId: windowId)
        let parkingGeneration = workspaceReveal.generation
        WorkspaceTransitionDiagnostics.record("park-begin", window: self, generation: parkingGeneration,
            requested: CGRect(origin: p, size: CGSize(width: lastKnownActualRect?.width ?? 0, height: lastKnownActualRect?.height ?? 0)))
        let written = try await setAxFrameBlocking(p, nil)
        try checkCancellation()
        guard workspaceReveal.generation == parkingGeneration else { return }
        guard written else {
            // Not recording the corner keeps the window unparked, so the next refresh tries again.
            // Clear the saved un-hidden position too, or the window stays logically
            // hidden (unfocusable) while natively visible.
            if !wasHiddenInCorner { prevUnhiddenProportionalPositionInsideWorkspaceRect = nil }
            reportUnmovableWindow(self)
            return
        }
        hiddenInCorner = (corner, nodeMonitor.visibleRect)
        WorkspaceTransitionDiagnostics.record("park-end", window: self, generation: parkingGeneration)
    }

    @MainActor var hasCompletedNativeParking: Bool { hiddenInCorner != nil }

    @MainActor func nativeFrameForRecovery() -> CGRect? {
        runtime.windowServer.frame(windowId)
    }

    @MainActor func fallbackFrameForRecovery() -> CGRect? {
        guard let monitor = nodeMonitor else { return nil }
        if let unit = workspacePreviewFrame {
            return CGRect(x: monitor.rect.minX + unit.minX * monitor.width,
                y: monitor.rect.minY + unit.minY * monitor.height,
                width: unit.width * monitor.width, height: unit.height * monitor.height)
        }
        return terminationFrame(visibleFrame: CGRect(origin: monitor.visibleRect.topLeftCorner, size: monitor.visibleRect.size),
            floatingSize: lastFloatingSize)
    }

    @MainActor func resumeFromVisibleNativeGeometry() {
        guard let frame = nativeFrameForRecovery(), monitors.contains(where: {
            let intersection = frame.intersection(CGRect(origin: $0.rect.topLeftCorner, size: $0.rect.size))
            return !intersection.isNull && intersection.width > 1 && intersection.height > 1
        }) else { return }
        prevUnhiddenProportionalPositionInsideWorkspaceRect = nil
        hiddenInCorner = nil
        workspaceReveal.resumeVisible()
        recordAuthoritativeActualRect(Rect(topLeftX: frame.minX, topLeftY: frame.minY, width: frame.width, height: frame.height))
        lastAppliedLayoutPhysicalRect = nil
        lastAppliedLayoutVirtualRect = nil
    }

    @MainActor
    func hasConfirmedNativeParkingPosition() -> Bool {
        guard isHiddenInCorner, let hiddenInCorner, let nodeMonitor,
              hiddenInCorner.monitorVisibleRect == nodeMonitor.visibleRect else { return false }
        guard let actual = runtime.windowServer.frame(windowId) else { return false }
        let requested = workspaceParkingPoint(corner: hiddenInCorner.corner,
            visibleRect: CGRect(origin: nodeMonitor.visibleRect.topLeftCorner, size: nodeMonitor.visibleRect.size),
            windowSize: actual.size, zeroOffset: macApp.appId == .zoom)
        return workspaceParkingFrameIsAcceptable(actual, requested: requested,
            displays: monitors.map { CGRect(origin: $0.rect.topLeftCorner, size: $0.rect.size) })
    }

    /// AX can accept a move before WindowServer publishes the new frame.
    /// Only explicit operations wait here. Normal workspace refreshes never poll.
    @MainActor
    func waitForConfirmedNativeParking() async throws -> Bool {
        guard hasCompletedNativeParking else { return false }
        let generation = workspaceReveal.generation
        for delay in [0, 16, 32, 64, 128] {
            if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
            try checkCancellation()
            guard workspaceReveal.generation == generation, hasCompletedNativeParking,
                  MacWindow.allWindowsMap[windowId] === self else { return false }
            if hasConfirmedNativeParkingPosition() { return true }
        }
        return false
    }

    @MainActor
    func unhideFromCorner() async throws {
        guard let prevUnhiddenProportionalPositionInsideWorkspaceRect else { return }
        guard let nodeWorkspace else { return } // hiding only makes sense for workspace windows
        guard let parent else { return }

        func restoreToSavedWorkspacePosition() async throws {
            let workspaceRect = nodeWorkspace.workspaceMonitor.rect
            var newX = workspaceRect.topLeftX + workspaceRect.width * prevUnhiddenProportionalPositionInsideWorkspaceRect.x
            var newY = workspaceRect.topLeftY + workspaceRect.height * prevUnhiddenProportionalPositionInsideWorkspaceRect.y
            let windowWidth = lastKnownActualRect?.width ?? lastFloatingSize?.width ?? 0
            let windowHeight = lastKnownActualRect?.height ?? lastFloatingSize?.height ?? 0
            newX = newX.coerce(in: workspaceRect.minX ... max(workspaceRect.minX, workspaceRect.maxX - windowWidth))
            newY = newY.coerce(in: workspaceRect.minY ... max(workspaceRect.minY, workspaceRect.maxY - windowHeight))
            let size = CGSize(width: windowWidth, height: windowHeight)
            _ = try await restoreFromCorner(to: CGRect(x: newX, y: newY, width: size.width, height: size.height), resize: false)
        }

        switch getChildParentRelation(child: self, parent: parent) {
            // Just a small optimization to avoid unnecessary AX calls for non floating windows
            // Tiling windows should be unhidden with layoutRecursive anyway
            case .floatingWindow:
                try await restoreToSavedWorkspacePosition()
            case .tiling:
                runtime.windowMotion.snapOnNextLayout(windowId)
            case .macosNativeFullscreenWindow, .macosNativeHiddenAppWindow, .macosNativeMinimizedWindow,
                 .macosPopupWindow, .rootTilingContainer, .shimContainerRelation: break
        }

    }

    @MainActor
    @discardableResult
    func restoreFromCorner(to target: CGRect, resize: Bool = true, fittingWithin bounds: CGRect? = nil) async throws -> Bool {
        guard isHiddenInCorner, let workspace = WindowPresentation(self).workspace else { return false }
        let token = workspaceReveal.begin()
        WindowBorderController.shared.remove(windowId: windowId)
        // Once a reveal starts, the old parking coordinates no longer describe
        // the native window. A later outgoing transition must park it again.
        hiddenInCorner = nil
        WorkspaceTransitionDiagnostics.record("restore-begin", window: self, generation: token, requested: target)
        do {
            // Elapsed times include waiting for the app's AX thread, not only the AX call.
            let writeStarted = CACurrentMediaTime()
            try await setAxFrameBlocking(target.origin, resize ? target.size : nil, positionFirst: true)
            let readStarted = CACurrentMediaTime()
            WorkspaceMotionDiagnostics.record("Restore write elapsed", milliseconds: (readStarted - writeStarted) * 1000)
            try checkCancellation()
            // AX success alone does not mean the app accepted the requested position.
            let actual = try await macApp.getAxRect(windowId)
            WorkspaceMotionDiagnostics.record("Restore readback elapsed", milliseconds: (CACurrentMediaTime() - readStarted) * 1000)
            try checkCancellation()
            // A newer reveal or park owns the layout cache now. Even failure cleanup
            // from this response must not invalidate its completed placement.
            guard workspaceReveal.generation == token else { return false }
            let matches = actual.map {
                guard abs($0.topLeftX - target.minX) <= 2, abs($0.topLeftY - target.minY) <= 2 else { return false }
                guard let bounds else { return true }
                return bounds.contains(CGRect(origin: $0.topLeftCorner, size: $0.size))
            } ?? false
            let presentation = WindowPresentation(self)
            let current = presentation.workspace === workspace && (!presentation.parksWithWorkspace || !TrayMenuModel.shared.isEnabled)
            guard workspaceReveal.finish(token, succeeded: matches && current) else {
                lastAppliedLayoutPhysicalRect = nil
                WorkspaceTransitionDiagnostics.record("restore-pending", window: self, generation: token, requested: target)
                return false
            }
            preserveRestoredWorkspacePreview = false
            prevUnhiddenProportionalPositionInsideWorkspaceRect = nil
            hiddenInCorner = nil
            WorkspaceTransitionDiagnostics.record("restore-end", window: self, generation: token, requested: target)
            return true
        } catch {
            if workspaceReveal.generation == token {
                _ = workspaceReveal.finish(token, succeeded: false)
                lastAppliedLayoutPhysicalRect = nil
            }
            WorkspaceTransitionDiagnostics.record("restore-cancelled-or-failed", window: self, generation: token, requested: target)
            throw error
        }
    }

    override var isHiddenInCorner: Bool {
        prevUnhiddenProportionalPositionInsideWorkspaceRect != nil
    }

    override func getAxSize() async throws -> CGSize? {
        try await macApp.getAxSize(windowId)
    }

    /// One step of a strip pan: no glide, readback or minimum-size learning.
    @MainActor
    func setScrollingGestureFrame(_ frame: CGRect) {
        guard let workspace = nodeWorkspace, workspace.scrollingState.gestureMotionActive,
              let session = workspace.scrollingState.gestureSessionID else { return }
        suspendMinimumObservationForMotion()
        guard !WindowRecoveryController.shared.suppressAutomaticFrameWrites else { return }
        WindowRecoveryController.shared.recordBeforeMutation(self, originalRect: lastKnownActualRect)
        macApp.setAnimatedAxFrame(windowId, frame, session: session)
    }

    @MainActor
    override func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?) {
        if nodeWorkspace?.scrollingState.gestureMotionActive == true, let topLeft, let size {
            setScrollingGestureFrame(CGRect(origin: topLeft, size: size))
            return
        }
        runtime.windowMotion.cancel(windowId)
        guard !WindowRecoveryController.shared.suppressAutomaticFrameWrites else { return }
        WindowRecoveryController.shared.recordBeforeMutation(self, originalRect: lastKnownActualRect)
        macApp.setAxFrame(windowId, topLeft, size)
        // Reasserting an unchanged layout must neither flood AX with observations nor
        // continually cancel the confirmation already waiting for that same request.
        if let previous = minimumRequest, previous.point == topLeft, previous.size == size { return }
        minimumRequest = (topLeft, size)
        frameRequestCounter.advance()
        minimumObservation?.cancel()
        guard let topLeft, let size, parent is TilingContainer, !isFullscreen, !isConcealedByScrolling,
              TrayMenuModel.shared.isEnabled, lastKnownActualRect?.size != size else { return }
        let generation = frameRequestCounter.current
        minimumObservation = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 150_000_000)
                guard let self, self.canObserveMinimum(generation) else { return }
                let fullscreen = try await self.isMacosFullscreen
                let minimized = try await self.isMacosMinimized
                guard shouldLearnWindowMinimum(nativeFullscreen: fullscreen, nativeMinimized: minimized,
                                               animating: runtime.windowMotion.isAnimating(self.windowId)),
                      let first = try await self.macApp.getAxRectForLayoutConfirmation(self.windowId) else { return }
                try await Task.sleep(nanoseconds: 150_000_000)
                guard self.canObserveMinimum(generation),
                      let confirmed = try await self.macApp.getAxRectForLayoutConfirmation(self.windowId),
                      self.canObserveMinimum(generation),
                      abs(first.topLeftCorner.x - topLeft.x) <= 2,
                      abs(first.topLeftCorner.y - topLeft.y) <= 2,
                      abs(confirmed.topLeftCorner.x - topLeft.x) <= 2,
                      abs(confirmed.topLeftCorner.y - topLeft.y) <= 2 else { return }
                // Native fullscreen/minimize can start between the two samples.
                let confirmedFullscreen = try await self.isMacosFullscreen
                let confirmedMinimized = try await self.isMacosMinimized
                guard self.canObserveMinimum(generation),
                      shouldLearnWindowMinimum(nativeFullscreen: confirmedFullscreen, nativeMinimized: confirmedMinimized,
                                               animating: runtime.windowMotion.isAnimating(self.windowId)) else { return }
                self.learnedMinimum.observe(requested: size, first: first.size, confirmed: confirmed.size)
                if !isUnitTest { PersistedAppMinimums.shared.remember(self.learnedMinimum.size, for: self.macApp.rawAppBundleId) }
                runtime.windowMotion.noteLanded(self.windowId,
                    asked: CGRect(origin: topLeft, size: size),
                    got: CGRect(origin: confirmed.topLeftCorner, size: confirmed.size))
            } catch {
                // Cancellation, closed windows and failed AX reads are not minimum-size evidence.
            }
        }
    }

    @MainActor
    private func canObserveMinimum(_ generation: Generation) -> Bool {
        !Task.isCancelled && frameRequestCounter.current == generation &&
            MacWindow.allWindowsMap[windowId] === self && parent is TilingContainer &&
            !isFullscreen && !isConcealedByScrolling && nodeWorkspace?.scrollingState.gestureMotionActive != true &&
            !runtime.windowMotion.isAnimating(windowId) && TrayMenuModel.shared.isEnabled &&
            !runtime.windowMotion.screensChanging &&
            !WindowRecoveryController.shared.isRecovering &&
            !WindowRecoveryController.shared.suppressAutomaticFrameWrites
    }

    @MainActor
    func suspendMinimumObservationForMotion() {
        frameRequestCounter.advance()
        minimumObservation?.cancel()
        minimumObservation = nil
        minimumRequest = nil
    }

    @MainActor
    @discardableResult
    func setAxFrameBlocking(_ topLeft: CGPoint?, _ size: CGSize?, positionFirst: Bool = false) async throws -> Bool {
        runtime.windowMotion.cancel(windowId)
        frameRequestCounter.advance()
        minimumObservation?.cancel()
        minimumRequest = nil
        WindowRecoveryController.shared.recordBeforeMutation(self, originalRect: lastKnownActualRect)
        return try await macApp.setAxFrameBlocking(windowId, topLeft, size, positionFirst: positionFirst)
    }

    @MainActor
    override func getAxRect() async throws -> Rect? {
        let observationToken = nativeStateObservationToken()
        let rect = try await macApp.getAxRect(windowId)
        Window.get(byId: windowId)?.recordObservedActualRect(rect, token: observationToken)
        return rect
    }
}

private let accessibilityLog = Logger(subsystem: winMuxAppId, category: "accessibility")
@MainActor private var reportedUnmovableWindows: Set<UInt32> = []

/// Logs once per window that a frame write reached no AX element, instead of failing silently.
@MainActor
private func reportUnmovableWindow(_ window: MacWindow) {
    guard reportedUnmovableWindows.insert(window.windowId).inserted else { return }
    let reason = window.macApp.isRetired ? "its app object was destroyed while the app runs" : "it has no Accessibility element"
    accessibilityLog.error("window \(window.windowId, privacy: .public) could not be parked: \(reason, privacy: .public)")
}
