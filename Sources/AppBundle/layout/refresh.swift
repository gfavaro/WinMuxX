import AppKit
import PrivateApi
import Common
import os

@MainActor
private var activeRefreshTask: Task<(), any Error>? { runtime.refresh.activeRefreshTask }

@MainActor
private var activeScheduledRefreshEvent: RefreshSessionEvent? { runtime.refresh.activeScheduledRefreshEvent }

@MainActor
private var activeScheduledRefreshGeneration: UInt64 {
    get { runtime.refresh.activeScheduledRefreshGeneration }
    set { runtime.refresh.activeScheduledRefreshGeneration = newValue }
}

@MainActor
private var scheduledRefreshOverrideForTests: (@MainActor @Sendable (RefreshSessionEvent, Bool) async throws -> Void)? {
    get { runtime.refresh.scheduledRefreshOverrideForTests }
    set { runtime.refresh.scheduledRefreshOverrideForTests = newValue }
}

@MainActor
private var refreshOverrideForTests: (@MainActor @Sendable () async throws -> Void)? {
    get { runtime.refresh.refreshOverrideForTests }
    set { runtime.refresh.refreshOverrideForTests = newValue }
}

@MainActor
private var normalizeLayoutReasonOverrideForTests: (@MainActor @Sendable () async throws -> Void)? {
    get { runtime.refresh.normalizeLayoutReasonOverrideForTests }
    set { runtime.refresh.normalizeLayoutReasonOverrideForTests = newValue }
}

/// Activation survives event coalescing and cancelled sessions until focus is reconciled.
struct RefreshActivationContext: Equatable, Sendable {
    let generation: Generation
    let workspaceName: String
    let pid: Int32
    var selectionGeneration: Generation = .initial

    func shouldRaise(currentWorkspace: String, nativeWindowId: UInt32?, logicalWindowId: UInt32?,
                     frontmostPid: Int32?, targetPid: Int32?,
                     currentSelectionGeneration: Generation) -> Bool {
        // A later explicit workspace selection must win over an older Cmd-Tab raise.
        selectionGeneration == currentSelectionGeneration &&
            workspaceName != currentWorkspace && nativeWindowId != nil && nativeWindowId == logicalWindowId &&
            frontmostPid == pid && targetPid == pid
    }
}

@MainActor
private var activationGeneration: UInt64 {
    get { runtime.refresh.activationGeneration }
    set { runtime.refresh.activationGeneration = newValue }
}
@MainActor
private var pendingActivation: RefreshActivationContext? {
    get { runtime.refresh.pendingActivation }
    set { runtime.refresh.pendingActivation = newValue }
}

private struct WorkspaceLayoutStateSnapshot: Equatable {
    let workspaceTreeHashes: [Int]
    let focusedWorkspace: ObjectIdentifier
    let focusedWindowId: UInt32?
    let selectionGeneration: Generation

    @MainActor
    static func capture() -> Self {
        // Hash combine instead of building one large String per node: this runs
        // twice per AX event over every workspace, and equality within this
        // process is all the comparison at the call site needs.
        func hashTree(_ node: TreeNode, _ hasher: inout Hasher) {
            if let window = node as? Window {
                hasher.combine("w")
                hasher.combine(window.windowId)
                hasher.combine(window.isInactiveWindowTab)
                hasher.combine(window.minimumLayoutSize.width)
                hasher.combine(window.minimumLayoutSize.height)
                return
            }
            guard let container = node as? TilingContainer else {
                hasher.combine("n")
                hasher.combine(node.children.count)
                for child in node.children { hashTree(child, &hasher) }
                return
            }
            hasher.combine("c")
            hasher.combine(container.layout.rawValue)
            hasher.combine(container.orientation.rawValue)
            hasher.combine(container.isMasterStack)
            hasher.combine(container.masterRatio ?? -1)
            hasher.combine(String(describing: container.appliedMasterConfig))
            hasher.combine(container.dwindleOrientation?.rawValue ?? "nil")
            for ratio in container.dwindleChildRatios { hasher.combine(ratio) }
            for child in container.children {
                hasher.combine(child.getWeight(container.orientation))
                hasher.combine(child.scrollingColumnWidth ?? -1)
                hashTree(child, &hasher)
            }
        }

        let hashes = Workspace.all.map { workspace in
            var hasher = Hasher()
            hasher.combine(ObjectIdentifier(workspace))
            hasher.combine(workspace.arrangement.rawValue)
            let monitor = workspace.workspaceMonitor
            hasher.combine(monitor.displayUUID ?? monitor.name)
            hasher.combine(monitor.visibleRect.width)
            hasher.combine(monitor.visibleRect.height)
            hashTree(workspace.rootTilingContainer, &hasher)
            for floating in workspace.floatingWindows {
                hasher.combine(floating.windowId)
                hasher.combine(floating.lastKnownActualRect?.width ?? -1)
                hasher.combine(floating.lastKnownActualRect?.height ?? -1)
                hasher.combine(floating.lastKnownActualRect?.topLeftX ?? -1)
                hasher.combine(floating.lastKnownActualRect?.topLeftY ?? -1)
            }
            return hasher.finalize()
        }
        return Self(workspaceTreeHashes: hashes,
                    focusedWorkspace: ObjectIdentifier(focus.workspace),
                    focusedWindowId: focus.windowOrNil?.windowId,
                    selectionGeneration: runtime.refresh.currentSelectionGeneration)
    }
}

func shouldRunWorkspaceLayoutAfterRefresh(event: RefreshSessionEvent, layoutStateChanged: Bool) -> Bool {
    switch event {
    case .ax(let notification)
        where notification == kAXMovedNotification as String || notification == kAXResizedNotification as String
            || notification == kAXUIElementDestroyedNotification as String:
        // Native frames can drift, and destruction can remove a tile before the snapshot.
        return true
    case .ax:
        return layoutStateChanged
    default:
        return true
    }
}

@MainActor
func recordRefreshActivation(workspaceName: String, pid: Int32) {
    activationGeneration += 1
    pendingActivation = RefreshActivationContext(generation: Generation(raw: activationGeneration), workspaceName: workspaceName, pid: pid,
                                                 selectionGeneration: runtime.refresh.currentSelectionGeneration)
    if runtime.events.isRecording {
        runtime.events.record(.activationRecorded, source: .refresh, generation: activationGeneration,
                              workspaceID: Workspace.existing(byName: workspaceName)?.id, reason: "pid:\(pid)")
    }
    if runtime.refresh.windowlessActivationPid != pid { runtime.refresh.windowlessActivationPid = nil }
}

@MainActor
func pendingRefreshActivationForTests() -> RefreshActivationContext? { pendingActivation }

@MainActor
func shouldSyncFocusBackToMacOs(
    nativeFocused: Window?,
    frontmostActivationPolicy: NSApplication.ActivationPolicy?,
    frontmostPid: pid_t? = nil,
    windowlessActivationPid: pid_t? = runtime.refresh.windowlessActivationPid,
) -> Bool {
    if ignoresCrossWorkspaceActivation(nativeFocused) {
        switch refreshSessionEvent {
            case .socketServer, .hotkeyBinding, .menuBarButton: break
            case .globalObserver(let name) where name == "workspaceSwipe": break
            default: return false
        }
    }
    if nativeFocused?.participatesInWorkspaceFocus == false {
        return false
    }
    if nativeFocused == nil && frontmostActivationPolicy == .accessory {
        return false
    }
    // Another app was activated before it had a window, as when it launches: taking focus back
    // would open its window behind the old one, and its window's own event focuses it once known.
    // An app that has just closed its last window had windows when it was activated, so focus
    // still returns to the window WinMux keeps focused.
    if nativeFocused == nil, let frontmostPid, frontmostPid == windowlessActivationPid, frontmostPid != focus.windowOrNil?.app.pid {
        return false
    }
    return true
}

@MainActor
func scheduleRefreshSession(
    _ event: RefreshSessionEvent,
    optimisticallyPreLayoutWorkspaces: Bool = false,
    recordsActivation: Bool = true,
) {
    runtime.events.record(.refreshRequested, source: .refresh, generation: activeScheduledRefreshGeneration)
    // Startup owns the first enumeration and tree restoration. AX notifications from
    // newly subscribed apps must not start a second enumeration alongside it.
    guard isUnitTest || isWinMuxRuntimeReady else { return }
    if recordsActivation, case .globalObserver(let notification) = event,
       notification == NSWorkspace.didActivateApplicationNotification.rawValue,
       let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
        recordRefreshActivation(workspaceName: focus.workspace.name, pid: pid)
    }
    let request: RefreshRequest
    let generation: Generation
    switch runtime.refresh.admit(event, optimisticallyPreLayoutWorkspaces: optimisticallyPreLayoutWorkspaces) {
        case .dropped:
            debugLog(.focus, "scheduleRefreshSession dropped event=\(event) active=\(activeScheduledRefreshEvent?.description ?? "nil") pending=\(runtime.refresh.pendingRefreshRequest?.event.description ?? "nil")")
            return
        case .coalesced:
            runtime.events.record(.refreshCoalesced, source: .refresh, generation: activeScheduledRefreshGeneration)
            return
        case .start(let event, let optimistic, let started):
            request = RefreshRequest(event: event, optimisticallyPreLayoutWorkspaces: optimistic)
            generation = started
    }
    let override = scheduledRefreshOverrideForTests
    let task = runtime.throwingTask {
        // Capture only during explicit diagnostic collection; no steady-state clock work.
        let workMetrics = RuntimeWorkMetrics.shared
        let metricsGeneration = workMetrics.generationIfRecording()
        let started = metricsGeneration.map { _ in DispatchTime.now().uptimeNanoseconds }
        func recordDuration(failed: Bool) {
            guard let metricsGeneration, let started else { return }
            workMetrics.record(.refreshSession, failed: failed,
                               duration: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000,
                               generation: metricsGeneration)
        }
        defer {
            if let pending = runtime.refresh.finishScheduled(generation: generation) {
                if runtime.refresh.chainedSessionCount > 100 {
                    // Break a feedback chain's back-to-back saturation with a
                    // brief spacing delay; the follow-up itself is unchanged.
                    runtime.task {
                        try? await Task.sleep(for: .milliseconds(50))
                        scheduleRefreshSession(pending.event, optimisticallyPreLayoutWorkspaces: pending.optimisticallyPreLayoutWorkspaces,
                                               recordsActivation: false)
                    }
                } else {
                    scheduleRefreshSession(pending.event, optimisticallyPreLayoutWorkspaces: pending.optimisticallyPreLayoutWorkspaces,
                                           recordsActivation: false)
                }
            }
        }
        do {
            try checkCancellation()
            if let override {
                try await override(request.event, request.optimisticallyPreLayoutWorkspaces)
            } else {
                try await runRefreshSessionBlocking(request.event, optimisticallyPreLayoutWorkspaces: request.optimisticallyPreLayoutWorkspaces)
            }
            recordDuration(failed: false)
            runtime.events.record(.refreshCompleted, source: .refresh, generation: generation.raw)
        } catch is CancellationError {
            runtime.events.record(.cancelled, source: .refresh, generation: generation.raw)
            return
        } catch {
            recordDuration(failed: true)
            // Record a fixed code, never localized error text, in the opt-in trace.
            runtime.events.record(.refreshFailed, source: .refresh, generation: generation.raw,
                                  reason: "scheduled-refresh")
            recordSessionFailure(error, request.event)
            throw error
        }
    }
    runtime.refresh.active = ActiveRefresh(task: task, event: request.event)
}

@MainActor
func runRefreshSessionBlocking(_ event: RefreshSessionEvent, layoutWorkspaces: Bool = true,
                               optimisticallyPreLayoutWorkspaces: Bool = false) async throws {
    let stateStore = runtime.publicState
    if stateStore.transactionDepth == 0, hasPublicStateSubscribers { _ = publicStateSnapshot() }
    stateStore.transactionDepth += 1
    defer { stateStore.transactionDepth -= 1; requestPublicStateUpdate(structural: true) }
    let didLayoutWorkspaces = try await AXReadBudget.$current.withValue(AXReadBudget()) {
        try await performRefreshSession(event, layoutWorkspaces: layoutWorkspaces,
                                        optimisticallyPreLayoutWorkspaces: optimisticallyPreLayoutWorkspaces)
    }
    // Settled topology work can coalesce with another native event. Its pending
    // state belongs to the display owner, rather than the winning event's name.
    if didLayoutWorkspaces, event.requiresWindowRefreshBarrier { runSettledDisplayChangeHook() }
}

@MainActor
func runCommandSession<T>(_ event: RefreshSessionEvent, _ token: RunSessionGuard,
                          isQuery: Bool, shouldSchedulePostRefresh: Bool,
                          body: @MainActor () async throws -> T) async throws -> T {
    if isQuery {
        return try await AXReadBudget.$current.withValue(AXReadBudget(), operation: body)
    }
    return try await runLightSession(event, token, shouldSchedulePostRefresh: shouldSchedulePostRefresh, body: body)
}

@MainActor
func runLightSession<T>(_ event: RefreshSessionEvent, _ token: RunSessionGuard,
                       shouldSchedulePostRefresh: Bool = true,
                       body: @MainActor () async throws -> T) async throws -> T {
    let stateStore = runtime.publicState
    if stateStore.transactionDepth == 0, hasPublicStateSubscribers { _ = publicStateSnapshot() }
    stateStore.transactionDepth += 1
    defer {
        stateStore.transactionDepth -= 1
        // Command sequences mark their own changed domains. UI/gesture bodies may
        // mutate the tree directly and must invalidate structural snapshots here.
        let structural: Bool = switch event {
            case .hotkeyBinding, .socketServer, .onModeChanged: false
            default: true
        }
        requestPublicStateUpdate(structural: structural)
    }
    return try await AXReadBudget.$current.withValue(AXReadBudget()) {
        try await performLightSession(event, token, shouldSchedulePostRefresh: shouldSchedulePostRefresh, body: body)
    }
}

/// A light session nobody waits for, as a click or a notification starts. Its failure has no
/// caller to report to and the next refresh repairs what it left, so it is only recorded.
@MainActor
func runUnattendedLightSession<T>(_ event: RefreshSessionEvent, _ token: RunSessionGuard,
                                  shouldSchedulePostRefresh: Bool = true,
                                  body: @MainActor () async throws -> T) async {
    do {
        _ = try await runLightSession(event, token, shouldSchedulePostRefresh: shouldSchedulePostRefresh, body: body)
    } catch {
        if !(error is CancellationError) {
            runtime.events.record(.refreshFailed, source: .refresh,
                                  generation: activeScheduledRefreshGeneration, reason: "light-session")
        }
        recordSessionFailure(error, event)
    }
}

private let sessionLog = Logger(subsystem: winMuxAppId, category: "session")

/// Cancellation is how a newer session takes over, not a failure.
func recordSessionFailure(_ error: any Error, _ event: RefreshSessionEvent) {
    if error is CancellationError { return }
    sessionLog.error("\(event.description, privacy: .public) session failed: \(error.localizedDescription, privacy: .public)")
}

@MainActor
private func performRefreshSession(
    _ event: RefreshSessionEvent,
    layoutWorkspaces shouldLayoutWorkspaces: Bool = true,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) async throws -> Bool {
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    if !TrayMenuModel.shared.isEnabled { return false }
    if case .onWindowParkingDrift = event {
        guard !WindowBorderController.shared.isMissionControlActive else { return false }
        // A native window can move without an AX event. Repair placement promptly
        // while preserving logical focus and avoiding unrelated AX enumeration.
        try await $refreshSessionEvent.withValue(event) { try await layoutWorkspaces() }
        return true
    }
    let layoutStateBeforeAXRefresh: WorkspaceLayoutStateSnapshot? = {
        // Moved/resized/destroyed always relayout (shouldRunWorkspaceLayoutAfterRefresh),
        // so capturing there pays two full-tree hashes for a discarded comparison.
        if case .ax(let notification) = event,
           notification != kAXMovedNotification as String,
           notification != kAXResizedNotification as String,
           notification != kAXUIElementDestroyedNotification as String {
            return WorkspaceLayoutStateSnapshot.capture()
        }
        return nil
    }()
    let focusSnapshot = captureRefreshSessionFocusSnapshot()
    let activation = pendingActivation
    debugLog(.focus, "runRefreshSessionBlocking begin event=\(event) snapshot=\(debugDescribe(focusSnapshot))")
    return try await $refreshSessionEvent.withValue(event) {
        try await $_isStartup.withValue(event.isStartup) {
            try await $_refreshSessionFocusSnapshot.withValue(focusSnapshot) {
                var didLayoutWorkspaces = false
                let frontmostApplication = NSWorkspace.shared.frontmostApplication
                let frontmostActivationPolicy = frontmostApplication?.activationPolicy
                // Decided before this session registers new windows: a launching app has none yet.
                if let activation, activation.pid == frontmostApplication?.processIdentifier,
                   !MacWindow.allWindows.contains(where: { $0.app.pid == activation.pid }) {
                    runtime.refresh.windowlessActivationPid = activation.pid
                }
                let observation = try await observeAndRecordNativeFocusForSession()
                let nativeFocused = observation.window

                if shouldLayoutWorkspaces && optimisticallyPreLayoutWorkspaces {
                    try await layoutWorkspaces()
                    didLayoutWorkspaces = true
                }
                try checkCancellation()

                refreshModel()
                if event.requiresWindowRefreshBarrier {
                    if let refreshOverrideForTests {
                        try await refreshOverrideForTests()
                    } else {
                        try await refresh()
                    }
                    try checkCancellation()
                    gcMonitors()
                }

                if event.requiresLayoutReasonNormalization {
                    if let normalizeLayoutReasonOverrideForTests {
                        try await normalizeLayoutReasonOverrideForTests()
                    } else {
                        try await normalizeLayoutReason()
                    }
                    try checkCancellation()
                    refreshModel()
                }
                let layoutStateChanged = layoutStateBeforeAXRefresh.map { $0 != WorkspaceLayoutStateSnapshot.capture() } ?? true
                let shouldLayoutAfterAXRefresh = shouldRunWorkspaceLayoutAfterRefresh(
					event: event, layoutStateChanged: layoutStateChanged)
                updateTrayText()
                SecureInputPanel.shared.refresh()
                if shouldLayoutWorkspaces && shouldLayoutAfterAXRefresh {
                    try await layoutWorkspaces()
                    didLayoutWorkspaces = true
                    try checkCancellation()
                    if observation.known && shouldSyncFocusBackToMacOs(
                        nativeFocused: nativeFocused,
                        frontmostActivationPolicy: frontmostActivationPolicy,
                        frontmostPid: frontmostApplication?.processIdentifier,
                    ) {
                        let logicalFocused = focus.windowOrNil
                        if logicalFocused?.windowId != nativeFocused?.windowId {
                            debugLog(.focus, "runRefreshSessionBlocking syncFocus event=\(event) nativeFocused=\(nativeFocused?.windowId.description ?? "nil") logicalFocused=\(logicalFocused?.windowId.description ?? "nil")"
                            )
                            logicalFocused?.nativeFocus()
                        } else {
                            // Cmd+Tab already reports the chosen AX window as focused, but
                            // switching virtual workspaces can leave another window above it.
                            if pendingActivation == activation, let window = logicalFocused as? MacWindow, !window.isHiddenInCorner,
                               activation?.shouldRaise(
                                   currentWorkspace: focus.workspace.name,
                                   nativeWindowId: nativeFocused?.windowId, logicalWindowId: logicalFocused?.windowId,
                                   frontmostPid: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                   targetPid: window.macApp.pid,
                                   currentSelectionGeneration: runtime.refresh.currentSelectionGeneration
                               ) == true {
                                window.macApp.nativeFocus(window.windowId, forceRaise: true)
                            }
                            debugLog(.focus, "runRefreshSessionBlocking skipSyncFocus event=\(event) nativeFocused=\(nativeFocused?.windowId.description ?? "nil") logicalFocused=\(logicalFocused?.windowId.description ?? "nil")"
                            )
                        }
                    }
                }
                await updateWorkspaceSidebarModel()
                // A newer activation arriving during AX awaits belongs to the next session.
                if shouldLayoutWorkspaces, pendingActivation == activation {
                    pendingActivation = nil
                }
                await updateWindowTabModel()
                schedulePersistedFrozenWorldSave()
                debugLog(.focus, "runRefreshSessionBlocking end event=\(event) nativeFocused=\(nativeFocused?.windowId.description ?? "nil") focus=\(debugDescribe(focus))")
                return didLayoutWorkspaces
            }
        }
    }
}

@MainActor
private func performLightSession<T>(
    _ event: RefreshSessionEvent,
    _: RunSessionGuard,
    shouldSchedulePostRefresh: Bool = true,
    body: @MainActor () async throws -> T,
) async throws -> T {
    if case .globalObserver("workspaceSwipe") = event {
        // The swipe's own commit keeps its preview until the real layout is ready.
    } else {
        WorkspaceSwipeController.shared.cancelGesture()
    }
    let state = signposter.beginInterval(#function, "event: \(event) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    // Keep work that a native event already requested, and take priority over the running
    // session. A cheap command/swipe may skip its own follow-up, but must not lose an
    // interrupted creation/wake pass.
    let generation = runtime.refresh.beginLight()
    // Errors and cancellation must also drain interrupted native work. A newer
    // session owns its own completion and must not be disturbed by this one.
    defer {
        if let pending = runtime.refresh.owedAfterLight(generation: generation) {
            scheduleRefreshSession(pending.event,
                optimisticallyPreLayoutWorkspaces: pending.optimisticallyPreLayoutWorkspaces,
                recordsActivation: false)
        }
    }
    let focusSnapshot = captureRefreshSessionFocusSnapshot()
    debugLog(.focus, "runLightSession begin event=\(event) snapshot=\(debugDescribe(focusSnapshot))")
    return try await $refreshSessionEvent.withValue(event) {
        try await $_isStartup.withValue(event.isStartup) {
            try await $_refreshSessionFocusSnapshot.withValue(focusSnapshot) {
                let nativeFocused = try await observeAndRecordNativeFocusForSession().window
                let focusBefore = focus.windowOrNil

                refreshModel()
                let result = try await body()
                try checkCancellation()
                refreshModel()

                let focusAfter = focus.windowOrNil

                updateTrayText()
                SecureInputPanel.shared.refresh()
                try await layoutWorkspaces()
                try checkCancellation()
                if focusBefore != focusAfter {
                    focusAfter?.nativeFocus() // syncFocusToMacOs before sidebar title queries
                }
                await updateWorkspaceSidebarModel()
                await updateWindowTabModel()
                schedulePersistedFrozenWorldSave()
                if shouldSchedulePostRefresh || runtime.refresh.pendingRefreshRequest != nil {
                    scheduleRefreshSession(event)
                }
                debugLog(.focus, "runLightSession end event=\(event) nativeFocused=\(nativeFocused?.windowId.description ?? "nil") focusBefore=\(focusBefore?.windowId.description ?? "nil") focusAfter=\(focusAfter?.windowId.description ?? "nil") logicalFocus=\(debugDescribe(focus))")
                return result
            }
        }
    }
}

@MainActor
func setScheduledRefreshOverrideForTests(
    _ override: (@MainActor @Sendable (RefreshSessionEvent, Bool) async throws -> Void)?
) {
    runtime.refresh.stopActive()
    runtime.refresh.pendingRefreshRequest = nil
    pendingActivation = nil
    scheduledRefreshOverrideForTests = override
}

@MainActor
func setBlockingRefreshOverridesForTests(
    refresh: (@MainActor @Sendable () async throws -> Void)? = nil,
    normalizeLayoutReason: (@MainActor @Sendable () async throws -> Void)? = nil,
) {
    runtime.refresh.stopActive()
    runtime.refresh.pendingRefreshRequest = nil
    pendingActivation = nil
    refreshOverrideForTests = refresh
    normalizeLayoutReasonOverrideForTests = normalizeLayoutReason
}

@MainActor
func waitForScheduledRefreshForTests() async throws {
    // A completing session may schedule a coalesced follow-up session; drain until quiet.
    for _ in 0 ..< 100 {
        guard let task = activeRefreshTask else { return }
        try await task.value
    }
}

struct RunSessionGuard: Sendable {
    @MainActor
    static var isServerEnabled: RunSessionGuard? { TrayMenuModel.shared.isEnabled ? forceRun : nil }
    @MainActor
    static func isServerEnabled(orIsEnableCommand command: (any Command)?) -> RunSessionGuard? {
        (command is EnableCommand || command is StateCommand) ? .forceRun : .isServerEnabled
    }
    @MainActor
    static func checkServerIsEnabledOrDie(
        file: StaticString = #fileID,
        line: Int = #line,
        column: Int = #column,
        function: String = #function,
    ) -> RunSessionGuard {
        .isServerEnabled ?? dieT("server is disabled", file: file, line: line, column: column, function: function)
    }
    static let forceRun = RunSessionGuard()
    private init() {}
}

@MainActor
func refreshModel() {
    // Focus-only sessions skip AX enumeration, but must still free layout slots
    // for closed native windows. Hidden/minimized windows remain valid here.
    if !isUnitTest {
        let windowIds = Array(Set(MacWindow.allWindowsMap.keys).union(WindowBorderController.shared.missionControlWindowIds))
        windowIds.withUnsafeBufferPointer {
            winmux_watch_windows($0.baseAddress, Int32($0.count))
        }
    }
    for window in MacWindow.allWindows where !runtime.windowServer.exists(window.windowId) {
        window.garbageCollect(skipClosedWindowsCache: false)
        // WindowServer confirms it is gone, as when the native close notification was missed.
        invalidateClosedWindowsCacheForNativeClosure(window.windowId)
    }
    Workspace.reconcileWorkspaceState()
    checkOnFocusChangedCallbacks()
    normalizeContainers()
    if !isUnitTest { WorkspaceScrollingMinimap.shared.modelDidChange() }
}

@MainActor
private func refresh() async throws {
    // Garbage collect terminated apps and windows before working with all windows
    let mapping = try await MacApp.refreshAllAndGetAliveWindowIds(
        frontmostAppBundleId: isLockScreenApp(NSWorkspace.shared.frontmostApplication) ? lockScreenAppBundleId : nil)
    let aliveWindowIds = mapping.values.flatMap { $0 }.toSet()

    for window in MacWindow.allWindows {
        if !aliveWindowIds.contains(window.windowId) {
            window.garbageCollect(skipClosedWindowsCache: false)
        }
    }
    // One task per app so the per-window AX round-trips of different apps overlap;
    // a single slow app no longer delays every other app's window registration.
    try await withThrowingTaskGroup(of: Void.self) { group in
        for (app, windowIds) in mapping {
            group.addTask { @Sendable @MainActor in
                try await skippingUnansweredApp {
                    for windowId in windowIds {
                        try await MacWindow.getOrRegister(windowId: windowId, macApp: app)
                    }
                }
            }
        }
        try await group.waitForAll()
    }
    // Floating windows are the only windows whose real frame can't be derived from the applied
    // layout, and some synchronous consumers (interaction-opacity parking, agent pane info)
    // read the cached rect directly. Re-warm just the ones invalidated by move/resize events —
    // typically none — instead of polling every window's frame each barrier.
    let staleFloatingWindows = Workspace.all.flatMap { workspace in
        workspace.floatingWindows.filter { $0.lastKnownActualRect == nil }
    }
    if !staleFloatingWindows.isEmpty {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for window in staleFloatingWindows {
                group.addTask { @Sendable @MainActor in
                    _ = try? await window.getAxRect()
                }
            }
            try await group.waitForAll()
        }
    }
    try await skippingUnansweredApp { try await retryPendingRestartWindows() }
    try await finalizePersistedFrozenWorldAfterRefresh(aliveWindowIds: aliveWindowIds)

    // Garbage collect workspaces after apps, because workspaces contain apps.
    Workspace.reconcileWorkspaceState()
}

/// AX callbacks can outlive the registration that created them, including after PID reuse.
/// Only a callback from the currently registered app may mutate a managed window.
func isSameAXNotificationOwner(emittingApp: AnyObject?, managedApp: AnyObject?) -> Bool {
    guard let emittingApp, let managedApp else { return false }
    return emittingApp === managedApp
}

/// An untracked ID may belong to a newly opened window. Only retire that AX entry
/// without a managed owner if WindowServer confirms the ID is no longer present.
func shouldRetireAXWindowEntry(emittingApp: AnyObject?, managedApp: AnyObject?,
                              windowStillExists: Bool) -> Bool {
    guard let emittingApp else { return false }
    if let managedApp { return emittingApp === managedApp }
    return !windowStillExists
}

func refreshObs(_: AXObserver, _ ax: AXUIElement, notif: CFString, _ context: UnsafeMutableRawPointer?) {
    let notif = notif as String
    let destroyedWindowId = notif == kAXUIElementDestroyedNotification as String
        ? context?.assumingMemoryBound(to: UInt32.self).pointee ?? ax.containingWindowId()
        : nil
    let emittingAppPid = axTaskLocalAppThreadToken?.pid
    if notif == kAXFocusedWindowChangedNotification as String || notif == kAXUIElementDestroyedNotification as String {
        debugLog(.focus, "refreshObs notif=\(notif)")
    }
    // Minimize state changed: drop the event-invalidated native-state cache for this window so
    // the next normalizeLayoutReason pass fetches it live. containingWindowId runs here on the
    // app's AX thread, not on the main thread.
    let isMinimizeStateNotif =
        notif == kAXWindowMiniaturizedNotification as String || notif == kAXWindowDeminiaturizedNotification as String
    let invalidateNativeStateWindowId: UInt32? = isMinimizeStateNotif
        ? (context?.assumingMemoryBound(to: UInt32.self).pointee ?? ax.containingWindowId()) : nil
    let sheetOwnerWindowId: UInt32? = notif == kAXSheetCreatedNotification as String
        ? (context?.assumingMemoryBound(to: UInt32.self).pointee ?? ax.containingWindowId()) : nil
    // A busy app can time out the windowId resolution. Losing this invalidation would poison
    // the cache permanently (a minimized window emits no further geometry events), so fall
    // back to invalidating every window of the emitting app.
    let invalidateNativeStateAppPid: pid_t? =
        isMinimizeStateNotif && invalidateNativeStateWindowId == nil ? axTaskLocalAppThreadToken?.pid : nil
    Task { @MainActor in
        if destroyedWindowId != nil { windowLifecycleChanges.notify() }
        if let destroyedWindowId, let emittingAppPid,
           let app = MacApp.allAppsMap[emittingAppPid] {
            let managed = Window.get(byId: destroyedWindowId) as? MacWindow
            // A delayed notification from an old app must not remove a window
            // whose WindowServer ID has been reused by another app or process.
            if shouldRetireAXWindowEntry(emittingApp: app, managedApp: managed?.macApp as? MacApp,
                                         windowStillExists: runtime.windowServer.exists(destroyedWindowId)) {
                if managed != nil { WindowBorderController.shared.remove(windowId: destroyedWindowId) }
                managed?.garbageCollect(skipClosedWindowsCache: false)
                try? await app.unregisterDestroyedWindow(destroyedWindowId)
            }
        }
        if let invalidateNativeStateWindowId,
           let managed = Window.get(byId: invalidateNativeStateWindowId) as? MacWindow,
           let emittingAppPid, let app = MacApp.allAppsMap[emittingAppPid],
           isSameAXNotificationOwner(emittingApp: app, managedApp: managed.macApp as? MacApp) {
            managed.invalidateLastKnownNativeState()
        } else if invalidateNativeStateWindowId == nil, let invalidateNativeStateAppPid {
            for window in MacWindow.allWindows where window.macApp.pid == invalidateNativeStateAppPid {
                window.invalidateLastKnownNativeState()
            }
        }
        if let sheetOwnerWindowId, let owner = Window.get(byId: sheetOwnerWindowId) {
            revealWorkspaceForBlockingDialog(owner)
        }
        if !TrayMenuModel.shared.isEnabled { return }
        scheduleRefreshSession(.ax(notif))
    }
}

@MainActor
private func layoutWorkspaces() async throws {
    if WindowRecoveryController.shared.suppressAutomaticFrameWrites { return }
    try await skippingUnansweredApp { try await runtime.scratchpad.reconcile() }
    let monitors = monitors
    var monitorToOptimalHideCorner: [CGPoint: OptimalHideCorner] = [:]
    for monitor in monitors {
        monitorToOptimalHideCorner[monitor.rect.topLeftCorner] = optimalWorkspaceHideCorner(
            for: monitor.rect, displays: monitors.map(\.rect))
    }

    // Stage timings count only refreshes that park or reveal something, as workspace switches do.
    let parkingStarted = CACurrentMediaTime()
    var parked = 0
    for workspace in Workspace.all where !workspace.isVisible {
        let corner = monitorToOptimalHideCorner[workspace.workspaceMonitor.rect.topLeftCorner] ?? .bottomRightCorner
        let shouldReassertHiddenWindows = refreshSessionEvent?.requiresHiddenWindowsReassertion == true
        for window in workspace.allLeafWindowsRecursive {
            try checkCancellation()
            guard let macWindow = window as? MacWindow, WindowPresentation(window).parksWithWorkspace else { continue }
            macWindow.lastAppliedLayoutPhysicalRect = nil
            macWindow.lastAppliedLayoutVirtualRect = nil
            // A nil cached rect means a geometry event arrived since the window was last
            // observed — including our own parking move, but also an app repositioning its
            // parked window (document restore, [NSWindow center], ...). Re-observe and
            // re-park exactly those windows: this keeps the drift self-heal the old
            // reassert-everything-on-every-event behavior provided, while windows with a
            // confirmed parked position cost nothing.
            let geometryUnconfirmed = macWindow.lastKnownActualRect == nil
            if geometryUnconfirmed {
                _ = try? await macWindow.getAxRect()
            }
            // Geometry invalidation also follows our own parking notifications. Let
            // hideInCorner confirm native placement, including safe OS clamping,
            // instead of forcing the same rejected position on every refresh.
            if !macWindow.isHiddenInCorner { parked += 1 }
            try await skippingUnansweredApp { try await macWindow.hideInCorner(corner, force: shouldReassertHiddenWindows) }
        }
    }
    if parked > 0 { WorkspaceMotionDiagnostics.record("Park outgoing windows", milliseconds: (CACurrentMediaTime() - parkingStarted) * 1000) }
    // Reveal incoming windows only after outgoing workspaces are parked.
    let revealStarted = CACurrentMediaTime()
    var revealed = 0
    defer {
        if revealed > 0 { WorkspaceMotionDiagnostics.record("Reveal and lay out visible workspaces", milliseconds: (CACurrentMediaTime() - revealStarted) * 1000) }
    }
    for monitor in monitors {
        let workspace = monitor.activeWorkspace
        let fullscreenTarget = workspace.fullscreenLayoutTarget
        for window in workspace.allLeafWindowsRecursive {
            try checkCancellation()
            guard let macWindow = window as? MacWindow else { continue }
            guard WindowPresentation(window).revealsWithWorkspace(fullscreenTarget: fullscreenTarget) else { continue }
            if macWindow.isHiddenInCorner { revealed += 1 }
            try await skippingUnansweredApp { try await macWindow.unhideFromCorner() }
        }
        try await workspace.layoutWorkspace()
        try checkCancellation()
        if monitor.activeWorkspace === workspace { WorkspaceMotionDiagnostics.layoutReady(workspace) }
    }
}

@MainActor
private func normalizeContainers() {
    // Can't do it only for visible workspace because most of the commands support --window-id and --workspace flags
    for workspace in Workspace.all {
        workspace.normalizeContainers()
    }
}

/// Reads native focus and, when it is known, records it in the focus cache and
/// fullscreen chrome state. Shared preamble of full and light refresh sessions.
@MainActor
private func observeAndRecordNativeFocusForSession() async throws -> (window: Window?, known: Bool) {
    let observation = try await observeNativeFocusForSession()
    let nativeFocused = observation.window
    try checkCancellation()
    if let nativeFocused { try await debugWindowsIfRecording(nativeFocused) }
    if observation.known {
        updateNativeFullscreenChromeSuppression()
        updateFocusCache(nativeFocused)
    }
    try checkCancellation()
    return observation
}
