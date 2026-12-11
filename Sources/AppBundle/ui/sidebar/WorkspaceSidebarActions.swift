import AppKit
import Common
import SwiftUI

@MainActor
func focusWorkspaceFromSidebar(_ workspaceName: String, targetMonitorScopeId: String? = nil) {
    WorkspaceSidebarPanel.suppressEdgeTrapForWorkspaceActivation()
    optimisticallyMarkWorkspaceFocusedInSidebar(workspaceName, targetMonitorScopeId: targetMonitorScopeId)
    runWorkspaceSidebarSession {
        guard let workspace = Workspace.existing(byName: workspaceName) else { return }
        if !focusWorkspaceFromSidebar(workspace, targetMonitorScopeId: targetMonitorScopeId) {
            let assigned = workspace.forceAssignedMonitor.map { " to \($0.name)" } ?? ""
            showWorkspaceSidebarError("This workspace is assigned\(assigned) to a display in Settings, so it stays there.")
        }
    }
}

/// Perceived responsiveness: flip the sidebar's focused/visible highlight to the clicked
/// workspace on the same frame as the click. The session that follows rebuilds the real model
/// (after an AX round-trip and title fetches) and corrects any difference.
@MainActor
private func optimisticallyMarkWorkspaceFocusedInSidebar(_ workspaceName: String, targetMonitorScopeId: String?) {
    let workspaces = TrayMenuModel.shared.workspaceSidebarWorkspaces
    guard let workspace = Workspace.existing(byName: workspaceName) else { return }
    let requestedMonitor = targetMonitorScopeId.flatMap(workspaceSidebarMonitor(forScopeId:)) ?? focus.workspace.workspaceMonitor
    let monitor = workspaceMonitorForUserActivation(workspace, on: requestedMonitor)
    let outgoing = monitor.activeWorkspace
    var visibleNames = Set(monitors.map { $0.activeWorkspace.name })
    if !workspace.isVisible { visibleNames.remove(outgoing.name) }
    visibleNames.insert(workspaceName)
    TrayMenuModel.shared.workspaceSidebarWorkspaces = workspaces.map { w in
        let isFocused = w.name == workspaceName
        let isVisible = visibleNames.contains(w.name)
        let destination: Monitor? = w.name == workspaceName ? monitor : nil
        return WorkspaceSidebarWorkspaceViewModel(
            name: w.name,
            projectId: w.projectId,
            displayName: w.displayName,
            sidebarLabel: w.sidebarLabel,
            isGeneratedName: w.isGeneratedName,
            monitorScopeId: destination.map { workspaceSidebarMonitorScopeId(for: $0) } ?? w.monitorScopeId,
            monitorName: destination?.name ?? w.monitorName,
            isFocused: isFocused,
            isVisible: isVisible,
            items: w.items,
        )
    }
    WorkspaceSidebarPanel.syncVisiblePanelModelsFromShared()
}

@MainActor
func focusWorkspaceFromSidebar(_ workspace: Workspace, targetMonitorScopeId: String? = nil) -> Bool {
    let targetMonitor: Monitor
    if let targetMonitorScopeId {
        guard let monitor = workspaceSidebarMonitor(forScopeId: targetMonitorScopeId) else { return false }
        targetMonitor = monitor
    } else { targetMonitor = focus.workspace.workspaceMonitor }
    return activateWorkspaceForUser(workspace, on: targetMonitor)
}

@MainActor
func overrideWorkspaceInUseFromSidebar(_ workspaceName: String, targetMonitorScopeId: String? = nil) {
    WorkspaceSidebarPanel.suppressEdgeTrapForWorkspaceActivation()
    runWorkspaceSidebarSession {
        guard let workspace = Workspace.existing(byName: workspaceName),
              let targetMonitorScopeId,
              let targetMonitor = workspaceSidebarMonitor(forScopeId: targetMonitorScopeId)
        else { return }
        if !activateWorkspaceOnMonitorPreservingSourceViewport(workspace, targetMonitor: targetMonitor) {
            let assigned = workspace.forceAssignedMonitor.map { " to \($0.name)" } ?? ""
            showWorkspaceSidebarError("This workspace is assigned\(assigned) to a display in Settings, so it stays there.")
        } else {
            _ = workspace.focusWorkspace()
        }
    }
}

/// Resolve at execution time: screen coordinates may have changed since the menu opened.
@MainActor
func moveWorkspaceToDisplayFromSidebar(_ workspaceName: String, displayUUID: String?) {
    WorkspaceSidebarPanel.suppressEdgeTrapForWorkspaceActivation()
    runWorkspaceSidebarSession {
        guard let target = workspaceSidebarMonitor(forDisplayUUID: displayUUID) else {
            showWorkspaceSidebarError("The selected display is no longer available. Reopen Move to Display and try again.")
            return
        }
        guard let workspace = Workspace.existing(byName: workspaceName) else {
            showWorkspaceSidebarError("This workspace is no longer available.")
            return
        }
        if activateWorkspaceOnMonitorPreservingSourceViewport(workspace, targetMonitor: target) {
            _ = workspace.focusWorkspace()
        } else {
            let assigned = workspace.forceAssignedMonitor.map { " to \($0.name)" } ?? ""
            showWorkspaceSidebarError("This workspace is assigned\(assigned) to a display in Settings, so it stays there.")
        }
    }
}

@MainActor
func runWorkspaceSidebarSession(_ body: @escaping @MainActor () async throws -> Void) {
    guard let token: RunSessionGuard = .isServerEnabled else { return }
    Task { @MainActor in
        do {
            try await runLightSession(.menuBarButton, token) {
                try await body()
            }
        } catch {
            showWorkspaceSidebarError(error.localizedDescription)
        }
    }
}

@MainActor
func showWorkspaceSidebarError(_ body: String) {
    MessageModel.shared.message = Message(
        description: "Workspace Sidebar Error",
        body: body,
    )
}

@MainActor
func sidebarWorkspaceTargetMonitor(fallbackWindow: Window? = nil, fallbackPoint: CGPoint? = nil) -> Monitor {
    workspaceSidebarTargetMonitor(
        selectedMonitor: nil,
        fallbackPoint: fallbackPoint,
        fallbackWindowMonitor: fallbackWindow?.nodeMonitor,
        focusedMonitor: focus.workspace.workspaceMonitor,
    )
}

@MainActor
func workspaceSidebarTargetMonitor(
    selectedMonitor: Monitor?,
    fallbackPoint: CGPoint?,
    fallbackWindowMonitor: Monitor?,
    focusedMonitor: Monitor,
) -> Monitor {
    selectedMonitor ??
        fallbackPoint?.monitorApproximation ??
        fallbackWindowMonitor ??
        focusedMonitor
}

@MainActor
func workspaceSidebarTargetMonitor(
    scopeId: String,
    fallbackWindow: Window? = nil,
    fallbackPoint: CGPoint? = nil,
) -> Monitor {
    let selectedMonitor = workspaceSidebarMonitorForScopeId(scopeId)
    return workspaceSidebarTargetMonitor(
        selectedMonitor: selectedMonitor,
        fallbackPoint: fallbackPoint,
        fallbackWindowMonitor: fallbackWindow?.nodeMonitor,
        focusedMonitor: focus.workspace.workspaceMonitor,
    )
}

@MainActor
private func workspaceSidebarMonitorForScopeId(_ scopeId: String) -> Monitor? {
    guard scopeId != workspaceSidebarDefaultScopeId,
          scopeId != workspaceSidebarFocusedScopeId
    else {
        return nil
    }
    return sortedMonitors.first { workspaceSidebarMonitorScopeId(for: $0) == scopeId }
}

func workspaceSidebarWorkspaceCreateScope(
    selectedScopeId: String,
    targetMonitorScopeId: String,
    focusedScopeId: String,
) -> String {
    switch selectedScopeId {
        case workspaceSidebarDefaultScopeId:
            targetMonitorScopeId
        case workspaceSidebarFocusedScopeId:
            focusedScopeId
        default:
            selectedScopeId
    }
}

@MainActor
func selectWorkspaceSidebarMonitorScope(_ scopeId: String, state: WorkspaceSidebarPanelState) {
    guard TrayMenuModel.shared.workspaceSidebarMonitorScopes.contains(where: { $0.id == scopeId }) else { return }
    state.selectedMonitorScopeId = scopeId
}

@MainActor
func createWorkspaceFromSidebarButton(projectId: WorkspaceProjectId, monitorScopeId: String) {
    runWorkspaceSidebarSession {
        let targetMonitor = workspaceSidebarTargetMonitor(scopeId: monitorScopeId)
        let workspace = getOrCreateAdjacentBlankWorkspace(projectId: projectId, monitor: targetMonitor)
        _ = workspace.focusWorkspace()
    }
}

@MainActor
func createWorkspaceFromSidebarDrag(sourceNode: TreeNode, sourceWindow: Window) -> Bool {
    createWorkspaceFromSidebarDrag(sourceNode: sourceNode, sourceWindow: sourceWindow, projectId: nil, monitorScopeId: nil)
}

@MainActor
func createWorkspaceFromSidebarDrag(
    sourceNode: TreeNode,
    sourceWindow: Window,
    projectId: WorkspaceProjectId?,
    monitorScopeId: String?,
) -> Bool {
    let targetMonitor = monitorScopeId.map {
        workspaceSidebarTargetMonitor(
            scopeId: $0,
            fallbackWindow: sourceWindow,
            fallbackPoint: mouseLocation,
        )
    } ?? sidebarWorkspaceTargetMonitor(fallbackWindow: sourceWindow, fallbackPoint: mouseLocation)
    let projectId = projectId ?? activeWorkspaceProjectId(for: targetMonitor)
    let workspace = getOrCreateAdjacentBlankWorkspace(projectId: projectId, monitor: targetMonitor)
    let targetContainer: NonLeafTreeNodeObject
    if sourceNode is Window, sourceWindow.isFloating {
        targetContainer = workspace
    } else {
        targetContainer = workspace.rootTilingContainer
    }
    sourceNode.bind(to: targetContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    return true
}

@MainActor
func moveWindowFromSidebar(_ windowId: UInt32, toWorkspace workspaceName: String) {
    moveSidebarSource(windowId, subject: .window, toWorkspace: workspaceName)
}

@MainActor
func moveTabGroupFromSidebar(_ windowId: UInt32, toWorkspace workspaceName: String) {
    moveSidebarSource(windowId, subject: .group, toWorkspace: workspaceName)
}

@MainActor
func moveWindowToNewWorkspaceFromSidebar(_ windowId: UInt32, projectId: WorkspaceProjectId, monitorScopeId: String) {
    moveSidebarSourceToNewWorkspace(windowId, subject: .window, projectId: projectId, monitorScopeId: monitorScopeId)
}

@MainActor
func moveTabGroupToNewWorkspaceFromSidebar(_ windowId: UInt32, projectId: WorkspaceProjectId, monitorScopeId: String) {
    moveSidebarSourceToNewWorkspace(windowId, subject: .group, projectId: projectId, monitorScopeId: monitorScopeId)
}

@MainActor
private func moveSidebarSource(_ windowId: UInt32, subject: WindowDragSubject, toWorkspace workspaceName: String) {
    runWorkspaceSidebarSession {
        guard let sourceWindow = Window.get(byId: windowId),
              let targetWorkspace = Workspace.existing(byName: workspaceName)
        else { return }
        let sourceNode = dragSubjectNode(for: sourceWindow, subject: subject)
        syncClosedWindowsCacheToCurrentWorld()
        suppressPostDragAxObserverEvents(for: sourceNode.allLeafWindowsRecursive.map(\.windowId))
        applySidebarWorkspaceMove(sourceNode: sourceNode, sourceWindow: sourceWindow, targetWorkspace: targetWorkspace)
        await updateWorkspaceSidebarModel()
    }
}

@MainActor
private func moveSidebarSourceToNewWorkspace(
    _ windowId: UInt32,
    subject: WindowDragSubject,
    projectId: WorkspaceProjectId,
    monitorScopeId: String,
) {
    runWorkspaceSidebarSession {
        guard let sourceWindow = Window.get(byId: windowId) else { return }
        let sourceNode = dragSubjectNode(for: sourceWindow, subject: subject)
        let targetMonitor = workspaceSidebarTargetMonitor(
            scopeId: monitorScopeId,
            fallbackWindow: sourceWindow,
            fallbackPoint: mouseLocation,
        )
        let workspace = getOrCreateAdjacentBlankWorkspace(projectId: projectId, monitor: targetMonitor)
        let targetContainer: NonLeafTreeNodeObject = sourceNode is Window && sourceWindow.isFloating
            ? workspace
            : workspace.rootTilingContainer
        syncClosedWindowsCacheToCurrentWorld()
        suppressPostDragAxObserverEvents(for: sourceNode.allLeafWindowsRecursive.map(\.windowId))
        sourceNode.bind(to: targetContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        await updateWorkspaceSidebarModel()
    }
}

@MainActor
func previewWorkspaceSidebarDrop(_ windowId: UInt32, subject: WindowDragSubject, target: WorkspaceSidebarDropTargetKind) {
    guard let sourceWindow = Window.get(byId: windowId) else {
        clearWorkspaceSidebarDropPreview()
        return
    }
    guard isActionableSidebarDropTarget(sourceWindow: sourceWindow, subject: subject, target: target) else {
        clearWorkspaceSidebarDropPreview()
        return
    }
    guard case .workspace(let workspaceName) = target else {
        if case .newWorkspace(let projectId, let monitorScopeId) = target {
            setWorkspaceSidebarDropPreviewIfChanged(workspaceSidebarDropPreview(
                sourceWindow: sourceWindow,
                subject: subject,
                targetWorkspaceName: nil,
                targetsNewWorkspace: true,
                targetProjectId: projectId,
                targetMonitorScopeId: monitorScopeId,
            ))
        } else {
            clearWorkspaceSidebarDropPreview()
        }
        return
    }
    setWorkspaceSidebarDropPreviewIfChanged(workspaceSidebarDropPreview(
        sourceWindow: sourceWindow,
        subject: subject,
        targetWorkspaceName: workspaceName,
        targetsNewWorkspace: false,
        targetProjectId: nil,
    ))
}

@MainActor
func clearWorkspaceSidebarDropPreview() {
    setWorkspaceSidebarDropPreviewIfChanged(nil)
}

@MainActor
func workspaceSidebarSourcePreview(sourceWindow: Window, subject: WindowDragSubject) -> WorkspaceSidebarDropPreviewViewModel {
    workspaceSidebarDropPreview(
        sourceWindow: sourceWindow,
        subject: subject,
        targetWorkspaceName: nil,
        targetsNewWorkspace: false,
    )
}

@MainActor
func showWorkspaceSidebarDragCursorPreview(sourceWindow: Window, subject: WindowDragSubject, point: CGPoint) {
    WindowDragCursorProxyPanel.shared.show(
        preview: workspaceSidebarSourcePreview(sourceWindow: sourceWindow, subject: subject),
        mouseScreenPoint: denormalizedAppKitScreenPoint(point),
    )
}

func denormalizedAppKitScreenPoint(_ point: CGPoint) -> CGPoint {
    normalizeAppKitScreenPoint(point)
}

@MainActor
private func isActionableSidebarDropTarget(
    sourceWindow: Window,
    subject: WindowDragSubject,
    target: WorkspaceSidebarDropTargetKind,
) -> Bool {
    let sourceWorkspaceName = dragSubjectNode(for: sourceWindow, subject: subject).nodeWorkspace?.name
    return isActionableSidebarWorkspaceDropTarget(sourceWorkspaceName: sourceWorkspaceName, targetKind: target)
}

@MainActor
func workspaceSidebarDropPreview(
    sourceWindow: Window,
    subject: WindowDragSubject,
    targetWorkspaceName: String?,
    targetsNewWorkspace: Bool,
    targetProjectId: WorkspaceProjectId? = nil,
    targetMonitorScopeId: String? = nil,
) -> WorkspaceSidebarDropPreviewViewModel {
    let moveNode = dragSubjectNode(for: sourceWindow, subject: subject)
    let isTabGroup = moveNode is TilingContainer
    let sourceLabel = sidebarDragSourceTitle(for: sourceWindow, subject: subject)
    let appName = sourceWindow.app.name ?? sourceWindow.app.rawAppBundleId ?? "Window"
    return WorkspaceSidebarDropPreviewViewModel(
        sourceWindowId: sourceWindow.windowId,
        label: sourceLabel,
        appName: appName,
        appBundleIdentifier: sourceWindow.app.rawAppBundleId,
        appBundlePath: sourceWindow.app.bundlePath,
        targetWorkspaceName: targetWorkspaceName,
        targetsNewWorkspace: targetsNewWorkspace,
        targetProjectId: targetProjectId,
        targetMonitorScopeId: targetMonitorScopeId,
        isTabGroup: isTabGroup,
        windowCount: max(moveNode.allLeafWindowsRecursive.count, 1),
        tabItems: workspaceSidebarDropPreviewTabs(for: moveNode, isTabGroup: isTabGroup),
    )
}

@MainActor
private func workspaceSidebarDropPreviewTabs(
    for moveNode: TreeNode,
    isTabGroup: Bool,
) -> [WorkspaceSidebarDropPreviewTabItem] {
    guard isTabGroup else { return [] }
    return moveNode.allLeafWindowsRecursive.map { window in
        let appName = window.app.name ?? window.app.rawAppBundleId ?? "Window"
        return WorkspaceSidebarDropPreviewTabItem(
            title: cachedWindowTitle(for: window)?.takeIf { $0 != appName } ?? appName,
            appName: appName,
            appBundleIdentifier: window.app.rawAppBundleId,
            appBundlePath: window.app.bundlePath,
        )
    }
}

/// The Go commands a sidebar shortcut for this workspace may run, canonical.
/// The primary form pins the internal name (`--name` bypasses positional
/// resolution, so `workspace --name 3` means the workspace named 3 even when
/// it is not the third space); the plain form is the legacy variant bindings
/// recorded before it, still recognised as owned so they replace cleanly.
@MainActor
private func workspaceGoCommands(_ workspaceName: String) -> [String] {
    let plain = workspaceCommand(workspaceName, kind: .switchTo)
    let named = "workspace --name " + String(plain.dropFirst("workspace ".count))
    return [named, plain].map { canonicalConfigCommandScript($0) ?? $0 }
}

@MainActor
private func workspaceGoCommand(_ workspaceName: String) -> String {
    workspaceGoCommands(workspaceName)[0]
}

/// Positional template binding (`alt-N = "workspace N"`): owned by the
/// position, not by any one workspace. Recording or clearing a custom Go
/// shortcut must never delete it — it serves whoever sits at position N.
private func isPositionalTemplateBinding(notation: String, canonicalCommand: String) -> Bool {
    guard notation.hasPrefix("alt-"), canonicalCommand.hasPrefix("workspace ") else { return false }
    let target = String(canonicalCommand.dropFirst("workspace ".count))
    return parsePositiveWorkspaceDisplayIndex(target) != nil && notation == "alt-\(target)"
}

/// The shortcut this workspace owns outright (`workspace --name <name>`, or a
/// legacy plain-form custom recording), as opposed to positional template
/// bindings. Read from config, not the custom-bindings summaries: a
/// numeric-named workspace's Go binding is classified as a workspace
/// binding there.
@MainActor
func workspaceOwnedGoShortcutNotation(workspaceName: String, model: ShortcutSettingsModel) -> String? {
    let commands = workspaceGoCommands(workspaceName)
    return config.modes[mainModeId]?.bindings.values.first {
        guard $0.commands.count == 1,
              let canonical = canonicalConfigCommandScript($0.commands.prettyDescription),
              commands.contains(canonical) else { return false }
        return !isPositionalTemplateBinding(notation: $0.descriptionWithKeyNotation, canonicalCommand: canonical)
    }?.descriptionWithKeyNotation
}

/// The shortcut that currently reaches this workspace: its owned custom
/// shortcut if any, otherwise the positional `alt-N` template for its slot.
@MainActor
func workspaceEffectiveGoShortcutNotation(workspaceName: String, model: ShortcutSettingsModel) -> String? {
    if let owned = workspaceOwnedGoShortcutNotation(workspaceName: workspaceName, model: model) {
        return owned
    }
    guard let workspace = Workspace.existing(byName: workspaceName),
          let position = automaticWorkspaceDisplayIndex(workspace, focusedWorkspace: focus.workspace) else { return nil }
    let notation = "alt-\(position)"
    return config.modes[mainModeId]?.bindings.values.contains { $0.descriptionWithKeyNotation == notation } == true ? notation : nil
}

/// Records (or clears, when `notation` is nil) the Go shortcut chosen in the
/// sidebar rename editor. Persists through the same custom-bindings rewrite
/// as Settings › Shortcuts › Your shortcuts, dropping any previous owned
/// notation by key. Refuses notations already bound to a different command
/// instead of stealing them.
@MainActor
func setWorkspaceGoShortcut(workspaceName: String, notation: String?, model: ShortcutSettingsModel = .shared) -> Bool {
    model.reload()
    let commands = workspaceGoCommands(workspaceName)
    let command = workspaceGoCommand(workspaceName)
    let ownedNotation = workspaceOwnedGoShortcutNotation(workspaceName: workspaceName, model: model)
    if let notation {
        if ownedNotation == notation { return true }
        if let clash = config.modes[mainModeId]?.bindings.values.first(where: { $0.descriptionWithKeyNotation == notation }),
           !commands.contains(canonicalConfigCommandScript(clash.commands.prettyDescription) ?? "") {
            MessageModel.shared.message = Message(
                description: "Shortcut already in use",
                body: "\(displayBindingNotation(notation)) already runs \(clash.commands.prettyDescription).",
            )
            return false
        }
    } else if ownedNotation == nil {
        return true
    }
    var rows = model.customBindings(kind: .chord).filter {
        !commands.contains(canonicalConfigCommandScript($0.command) ?? "")
    }
    if let notation {
        rows.append(ShortcutSettingsModel.Summary(id: "binding:\(notation)", notation: notation, command: command))
    } else if let workspace = Workspace.existing(byName: workspaceName),
              let position = automaticWorkspaceDisplayIndex(workspace, focusedWorkspace: focus.workspace) {
        // Clearing falls back to the positional shortcut; restore its
        // template binding if an earlier recording removed it.
        let templateNotation = "alt-\(position)"
        let templateExists = config.modes[mainModeId]?.bindings.values.contains {
            $0.descriptionWithKeyNotation == templateNotation
        } == true
        if !templateExists {
            rows.append(ShortcutSettingsModel.Summary(
                id: "binding:\(templateNotation)", notation: templateNotation, command: "workspace \(position)"))
        }
    }
    rows.sort { $0.notation < $1.notation }
    var removingNotations = Set(model.customBindings(kind: .chord).map(\.notation))
    if let ownedNotation { removingNotations.insert(ownedNotation) }
    let assignments = Dictionary(uniqueKeysWithValues: rows.map { ($0.notation, $0.command) })
    model.enqueueSettingsSave(ids: ["mode.main.binding"], title: "custom shortcuts", retry: { [weak model] in
        guard let model else { return }
        setWorkspaceGoShortcut(workspaceName: workspaceName, notation: notation, model: model)
    }) { [model] in
        let targetUrl = try model.configAccess.edit { current in
            updateCustomBindingConfig(in: current, modeName: mainModeId, tableKey: "binding",
                assignments: assignments, removingNotations: removingNotations)
        }
        guard try await model.configAccess.reload(targetUrl) else {
            throw shortcutSettingsError("Saved Go shortcut, but could not reload the config.")
        }
        model.reload()
    }
    return true
}

@MainActor
func resetWorkspaceLabelFromSidebar(_ workspaceName: String) {
    runWorkspaceSidebarSession {
        try resetWorkspaceSidebarName(workspaceName: workspaceName)
        await updateWorkspaceSidebarModel()
    }
}

@MainActor
func renameWorkspaceFromSidebar(_ workspaceName: String, displayName: String) {
    debugLog(.sidebarRename, "renameWorkspaceFromSidebar workspace=\(workspaceName) displayName=\(displayName)")
    runWorkspaceSidebarSession {
        try renameWorkspaceForSidebar(workspaceName: workspaceName, displayName: displayName)
        await updateWorkspaceSidebarModel()
    }
}

@MainActor
func deleteWorkspaceFromSidebar(_ workspace: WorkspaceSidebarWorkspaceViewModel) {
    runWorkspaceSidebarSession {
        try deleteWorkspaceForSidebar(workspaceName: workspace.name)
        await updateWorkspaceSidebarModel()
    }
}

@MainActor
func focusWindowFromSidebar(_ windowId: UInt32) {
    WorkspaceSidebarPanel.suppressEdgeTrapForWorkspaceActivation()
    runWorkspaceSidebarSession {
        guard let window = Window.get(byId: windowId),
              let liveFocus = window.toLiveFocusOrNil()
        else {
            if let fallbackWorkspace = workspaceSidebarFallbackWorkspaceName(for: windowId) {
                _ = Workspace.existing(byName: fallbackWorkspace)?.focusWorkspace()
            }
            return
        }
        _ = setFocus(to: liveFocus)
        window.nativeFocus()
    }
}

@MainActor
func workspaceSidebarFallbackWorkspaceName(for windowId: UInt32) -> String? {
    for workspace in TrayMenuModel.shared.workspaceSidebarWorkspaces {
        for item in workspace.items {
            switch item.kind {
                case .window(let window) where window.windowId == windowId:
                    return window.workspaceName
                case .tabGroup(let group) where group.representativeWindowId == windowId:
                    return group.workspaceName
                case .tabGroup(let group):
                    if group.tabs.contains(where: { $0.windowId == windowId }) {
                        return group.workspaceName
                    }
                case .window:
                    continue
            }
        }
    }
    return nil
}

@MainActor
func updateSidebarWindowDrag(_ windowId: UInt32, subject: WindowDragSubject = .window, pointer: CGPoint? = nil) {
    if let pointer {
        MousePointerTracker.shared.note(point: pointer)
        postWorkspaceSidebarDragPointerNotification(workspaceSidebarDragPointerChangedNotification, pointer: pointer)
    }
    guard let window = Window.get(byId: windowId) else {
        clearWorkspaceSidebarDropPreview()
        clearPendingWindowDragIntent()
        WindowDragCursorProxyPanel.shared.hide()
        clearActiveWorkspaceSidebarDrag()
        return
    }
    beginActiveWorkspaceSidebarDrag(windowId: window.windowId, subject: subject)
    let point = MousePointerTracker.shared.currentSample.point
    updateActiveWorkspaceSidebarDragPreview(sourceWindow: window, subject: subject)
    beginWindowMoveWithMouseSessionIfNeeded(
        windowId: window.windowId,
        subject: subject,
        detachOrigin: .window,
        startedInSidebar: true,
        anchorRect: resolvedDraggedWindowAnchorRect(for: window, subject: subject),
        refreshActualRects: true,
    )
    WindowMouseInteractionDriver.shared.startMove(
        windowId: window.windowId,
        subject: subject,
        detachOrigin: .window,
        startedInSidebar: true,
    )
    _ = updatePendingWindowDragIntent(
        sourceWindow: window,
        mouseLocation: point,
        subject: subject,
        detachOrigin: .window,
    )
}

@MainActor
func finishSidebarWindowDrag(pointer: CGPoint? = nil) {
    if let pointer {
        MousePointerTracker.shared.note(point: pointer)
        postWorkspaceSidebarDragPointerNotification(workspaceSidebarDragPointerEndedNotification, pointer: pointer)
    }
    let didCommitSidebarDrop = commitActiveWorkspaceSidebarDragIfPossible()
    clearActiveWorkspaceSidebarDrag()
    if didCommitSidebarDrop {
        clearPendingWindowDragIntent()
        cancelManipulatedWithMouseState()
        scheduleRefreshSession(.resetManipulatedWithMouse, optimisticallyPreLayoutWorkspaces: true)
        return
    }
    Task { @MainActor in
        await resetManipulatedWithMouseIfPossible()
    }
    clearWorkspaceSidebarDropPreview()
    WindowDragCursorProxyPanel.shared.hide()
}

@MainActor
func finishWorkspaceSidebarDragAfterGlobalMouseUp() {
    let hasSidebarDragState = currentActiveWorkspaceSidebarDrag() != nil || isWorkspaceSidebarItemDragActive()
    let hasCursorProxy = WindowDragCursorProxyPanel.shared.currentContent != nil || WindowDragCursorProxyPanel.shared.isVisible
    TrayMenuModel.shared.workspaceSidebarReorderPreview = nil
    TrayMenuModel.shared.workspaceSidebarReorderDrag = nil
    guard hasSidebarDragState || hasCursorProxy else { return }
    finishSidebarWindowDrag()
    resetWorkspaceSidebarItemDrag()
}

@MainActor
private func postWorkspaceSidebarDragPointerNotification(_ name: Notification.Name, pointer: CGPoint) {
    NotificationCenter.default.post(
        name: name,
        object: nil,
        userInfo: [workspaceSidebarDragPointerUserInfoKey: NSValue(point: pointer)]
    )
}

@MainActor
private func workspaceSidebarDragTarget(for sourceWindow: Window, subject: WindowDragSubject) -> WorkspaceSidebarDropTargetKind? {
    let point = MousePointerTracker.shared.currentSample.point
    guard WorkspaceSidebarPanel.panel(containing: point) != nil else { return nil }
    guard let target = workspaceSidebarDropTarget(at: point)?.kind else { return nil }
    guard isActionableSidebarDropTarget(sourceWindow: sourceWindow, subject: subject, target: target) else { return nil }
    return target
}

@MainActor
func refreshActiveWorkspaceSidebarDragPreviewIfNeeded() {
    guard let activeDrag = currentActiveWorkspaceSidebarDrag(),
          let sourceWindow = Window.get(byId: activeDrag.windowId)
    else { return }
    updateActiveWorkspaceSidebarDragPreview(sourceWindow: sourceWindow, subject: activeDrag.subject)
}

@MainActor
private func updateActiveWorkspaceSidebarDragPreview(sourceWindow: Window, subject: WindowDragSubject) {
    showWorkspaceSidebarDragCursorPreview(
        sourceWindow: sourceWindow,
        subject: subject,
        point: MousePointerTracker.shared.currentSample.point
    )
    guard let target = workspaceSidebarDragTarget(for: sourceWindow, subject: subject) else {
        clearWorkspaceSidebarDropPreview()
        return
    }
    previewWorkspaceSidebarDrop(sourceWindow.windowId, subject: subject, target: target)
}

@MainActor
private func commitActiveWorkspaceSidebarDragIfPossible() -> Bool {
    guard let activeDrag = currentActiveWorkspaceSidebarDrag(),
          let sourceWindow = Window.get(byId: activeDrag.windowId),
          let target = workspaceSidebarDragTarget(for: sourceWindow, subject: activeDrag.subject)
    else {
        clearWorkspaceSidebarDropPreview()
        WindowDragCursorProxyPanel.shared.hide()
        return false
    }
    clearWorkspaceSidebarDropPreview()
    WindowDragCursorProxyPanel.shared.hide()
    switch target {
        case .workspace(let workspaceName):
            if activeDrag.subject == .group {
                moveTabGroupFromSidebar(sourceWindow.windowId, toWorkspace: workspaceName)
            } else {
                moveWindowFromSidebar(sourceWindow.windowId, toWorkspace: workspaceName)
            }
            return true
        case .newWorkspace(let projectId, let monitorScopeId):
            if activeDrag.subject == .group {
                moveTabGroupToNewWorkspaceFromSidebar(sourceWindow.windowId, projectId: projectId, monitorScopeId: monitorScopeId)
            } else {
                moveWindowToNewWorkspaceFromSidebar(sourceWindow.windowId, projectId: projectId, monitorScopeId: monitorScopeId)
            }
            return true
        case .monitor:
            return false
    }
}


@MainActor
func changeWorkspaceNumberFromSidebar(_ name: String) {
    guard let workspace = Workspace.existing(byName: name), !workspace.isConfiguredPersistent,
          let current = automaticWorkspaceDisplayIndex(workspace, focusedWorkspace: focus.workspace)
    else { return }

    let input = NSTextField(string: String(current))
    input.frame.size = NSSize(width: 180, height: 24)
    let prompt = NSAlert()
    prompt.messageText = "Change Workspace Number"
    prompt.informativeText = "This changes which workspace the numbered Go and Send shortcuts target."
    prompt.accessoryView = input
    prompt.window.initialFirstResponder = input
    prompt.addButton(withTitle: "Continue")
    prompt.addButton(withTitle: "Cancel")
    guard prompt.runModal() == .alertFirstButtonReturn else { return }
    guard let number = parsePositiveWorkspaceDisplayIndex(input.stringValue.trimmingCharacters(in: .whitespaces)) else {
        let error = NSAlert()
        error.messageText = "Enter a positive workspace number"
        error.runModal()
        return
    }
    guard number != current else { return }

    adoptPresentedWorkspaceOrder(workspace.projectId)
    let project = projectWorkspaces(projectId: workspace.projectId).filter { !$0.isArchived }
    let indices = automaticWorkspaceDisplayIndices(in: workspace.projectId)
    let other = project.first {
        (indices[$0.id] ?? (!$0.usesAutomaticDisplayName ? parsePositiveWorkspaceDisplayIndex($0.name) : nil)) == number
    }
    if let other {
        let confirmation = NSAlert()
        if other.isConfiguredPersistent || indices[other.id] == nil {
            confirmation.messageText = "Workspace number \(number) is reserved"
            confirmation.informativeText = workspaceDisplayName(other.name)
            confirmation.runModal()
            return
        }
        confirmation.messageText = "Swap workspace numbers?"
        confirmation.informativeText = "\(workspaceDisplayName(name)) will use \(number). \(workspaceDisplayName(other.name)) will use \(current)."
        confirmation.addButton(withTitle: "Swap Numbers")
        confirmation.addButton(withTitle: "Cancel")
        guard confirmation.runModal() == .alertFirstButtonReturn else { return }
        other.stableWorkspaceNumber = current
    }
    workspace.stableWorkspaceNumber = number
    schedulePersistedFrozenWorldSave()
    runWorkspaceSidebarSession { await updateWorkspaceSidebarModel() }
}
