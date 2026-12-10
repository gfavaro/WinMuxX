import AppKit
import Common

@MainActor
func switchWorkspaceProject(_ projectId: WorkspaceProjectId, on monitor: Monitor) -> Workspace? {
    materializePersistedWorkspaceProjects()
    guard runtime.workspaces.projectsById[projectId] != nil else {
        debugLog(.sidebarProject, "switchProjectAbort unknownProject=\(projectId.rawValue)")
        return nil
    }
    let viewportId = MonitorViewportId(monitor)
    let rememberedWorkspace = runtime.workspaces.monitorViewportsById[viewportId]?
        .lastActiveWorkspaceByProject[projectId]
        .flatMap { runtime.workspaces.workspaceById[$0] }
        .flatMap { workspaceIsAvailableForMonitor($0, monitor: monitor) ? $0 : nil }
    let workspace = rememberedWorkspace
        ?? availablePreferredWorkspace(projectId: projectId, monitor: monitor)
        ?? createBlankWorkspace(projectId: projectId, monitor: monitor)
    let didSetActive = monitor.setActiveWorkspace(workspace)
    debugLog(.sidebarProject, "switchProject project=\(projectId.rawValue) viewport=\(viewportId.description) remembered=\(rememberedWorkspace?.name ?? "nil") chosen=\(workspace.name) chosenProject=\(workspace.projectId.rawValue) didSetActive=\(didSetActive)"
    )
    return didSetActive ? workspace : nil
}

@MainActor
func createBlankWorkspace(projectId: WorkspaceProjectId, monitor: Monitor) -> Workspace {
    let workspace = Workspace.get(byName: nextAutomaticWorkspaceName(for: monitor))
    workspace.markAsTransientBlank()
    workspace.assignProject(projectId)
    workspace.seedMonitorIfNeeded(monitor)
    return workspace
}

@MainActor
func getOrCreateAdjacentBlankWorkspace(projectId: WorkspaceProjectId, monitor: Monitor) -> Workspace {
    let scope = WorkspaceScope(projectId: projectId)
    if let workspaceId = retainedEmptyWorkspaceId(in: scope),
       let workspace = runtime.workspaces.workspaceById[workspaceId],
       workspaceIsAvailableForMonitor(workspace, monitor: monitor)
    {
        return workspace
    }
    return createBlankWorkspace(projectId: projectId, monitor: monitor)
}

@MainActor
func deleteWorkspace(_ workspace: Workspace) throws {
    adoptPresentedWorkspaceOrder(workspace.projectId)
    let fallback = workspaceFallbackForDeletion(
        excluding: workspace,
        projectId: workspace.projectId,
        monitor: workspace.workspaceMonitor,
    )
    moveWorkspaceContents(from: workspace, to: fallback)
    if workspace.isVisible {
        check(
            workspace.workspaceMonitor.setActiveWorkspace(fallback),
            "Can't activate fallback workspace '\(fallback.name)' while deleting workspace '\(workspace.name)'",
        )
    }
    if focus.workspace == workspace {
        _ = setFocus(to: fallback.toLiveFocus())
    }
    removeWorkspaceFromRegistry(workspace, forgetLabel: true)
    checkWorkspaceHierarchyInvariants()
}

@MainActor
func workspaceFallbackForDeletion(
    excluding workspace: Workspace,
    projectId: WorkspaceProjectId,
    monitor: Monitor,
) -> Workspace {
    closestWorkspaceForDeletion(
        excluding: workspace,
        projectId: projectId,
        monitor: monitor,
    )
        ?? createBlankWorkspace(projectId: projectId, monitor: monitor)
}

@MainActor
func closestWorkspaceForDeletion(
    excluding workspace: Workspace,
    projectId: WorkspaceProjectId,
    monitor: Monitor,
) -> Workspace? {
    let scopedCandidates = userFacingWorkspaces(
        orderedWorkspaces(in: projectId),
        focusedWorkspace: focus.workspace,
    )
        // A workspace showing on another display cannot take this one's place: activating
        // it here is refused, which crashed deletion (WinMux issue #45). So is one assigned elsewhere.
        .filter { $0 === workspace || !runtime.workspaces.isWorkspaceActive($0.id, outside: MonitorViewportId(monitor)) &&
            !isAssignedElsewhere($0.name, than: monitor) }
    let automaticCandidates = scopedCandidates.filter(\.usesAutomaticDisplayName)
    let candidates = workspace.usesAutomaticDisplayName && automaticCandidates.contains(workspace)
        ? automaticCandidates
        : scopedCandidates

    guard let deletedIndex = candidates.firstIndex(where: { $0 === workspace }) else {
        return candidates.first { $0 !== workspace }
    }
    if let next = candidates.getOrNil(atIndex: deletedIndex + 1) {
        return next
    }
    if deletedIndex > 0 {
        return candidates[deletedIndex - 1]
    }
    return nil
}

@MainActor
func moveWorkspaceContents(from source: Workspace, to target: Workspace) {
    guard source != target else { return }
    for child in source.children {
        switch child.nodeCases {
            case .window(let window):
                window.bind(to: target, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            case .tilingContainer(let container):
                container.bind(to: target.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            case .macosFullscreenWindowsContainer(let container):
                for window in container.children.filterIsInstance(of: Window.self) {
                    window.bind(to: target.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
                }
            case .macosHiddenAppsWindowsContainer(let container):
                for window in container.children.filterIsInstance(of: Window.self) {
                    window.bind(to: target.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
                }
            case .workspace, .macosMinimizedWindowsContainer, .macosPopupWindowsContainer:
                break
        }
    }
    for window in workspaceOwnedMinimizedWindows(source) {
        switch window.layoutReason {
            case .macos(let prevParentKind, _):
                window.layoutReason = .macos(prevParentKind: prevParentKind, prevWorkspaceName: target.name)
            case .standard:
                break
        }
    }
}

@MainActor
/// `forgetLabel` is for the user deleting the workspace; an automatic prune keeps a
/// configured label for when the workspace comes back.
func removeWorkspaceFromRegistry(_ workspace: Workspace, forgetLabel: Bool) {
    if projectWorkspaces(projectId: workspace.projectId).contains(where: { $0.restoredDisplayIndex != nil }) {
        adoptPresentedWorkspaceOrder(workspace.projectId)
    }
    discardPendingRestartWindows(forWorkspace: workspace.name)
    if forgetLabel || isSidebarDraftWorkspaceName(workspace.name) { clearWorkspaceSidebarLabelIfNeeded(workspace.name) }
    _ = runtime.workspaces.removeWorkspace(workspace)
}

/// Makes the live project order match the order shown, then drops the restored numbers,
/// so no workspace changes number.
@MainActor
func adoptPresentedWorkspaceOrder(_ projectId: WorkspaceProjectId) {
    stabilizeWorkspaceNumbers(in: projectId)
    guard projectWorkspaces(projectId: projectId).contains(where: { $0.restoredDisplayIndex != nil }) else { return }
    runtime.workspaces.reorderProjectWorkspaces(projectId,
        leading: orderedWorkspaces(in: projectId).map(\.id))
    for survivor in projectWorkspaces(projectId: projectId)
    where survivor.restoredDisplayIndex != nil {
        survivor.restoredDisplayIndex = nil
    }
}

/// Moves `workspace` to just before `target` in its project's order, or to the end when
/// `target` is nil. Configured persistent workspaces keep their fixed slots.
@MainActor
@discardableResult
func moveWorkspaceInOrder(_ workspace: Workspace, before target: Workspace?) -> Bool {
    let projectId = workspace.projectId
    guard target !== workspace, !workspace.isConfiguredPersistent,
          target.map({ $0.projectId == projectId && !$0.isArchived }) ?? true
    else { return false }
    let before = orderedWorkspaces(in: projectId).map(\.id)
    var order = before.filter { $0 != workspace.id }
    let index = target.flatMap { order.firstIndex(of: $0.id) } ?? order.endIndex
    order.insert(workspace.id, at: index)
    // A move that changes nothing must not renumber anything.
    guard order != before else { return false }
    adoptPresentedWorkspaceOrder(projectId)
    let numbered = automaticWorkspaceDisplayIndices(in: projectId, focusedWorkspace: focus.workspace)
    runtime.workspaces.reorderProjectWorkspaces(projectId, leading: order)
    renumberReorderedWorkspaces(in: projectId, previouslyNumbered: numbered, order: order)
    schedulePersistedFrozenWorldSave()
    return orderedWorkspaces(in: projectId).map(\.id) != before
}

/// Swaps `workspace` with its neighbour among the movable workspaces the sidebar shows; false at either end.
@MainActor
@discardableResult
func moveWorkspaceInOrder(_ workspace: Workspace, by offset: Int) -> Bool {
    // Configured persistent workspaces keep their slots, so they are not neighbours.
    let shown = userFacingWorkspaces(orderedWorkspaces(in: workspace.projectId), focusedWorkspace: focus.workspace)
        .filter { !$0.isConfiguredPersistent }
    guard let index = shown.firstIndex(of: workspace), shown.indices.contains(index + offset) else { return false }
    let targetIndex = offset < 0 ? index + offset : index + offset + 1
    return moveWorkspaceInOrder(workspace, before: shown.indices.contains(targetIndex) ? shown[targetIndex] : nil)
}

@MainActor
func pruneEmptyWorkspaces() {
    let retainedEmptyWorkspaceIds = retainedEmptyWorkspaceIdsByScope()
    let focusedWorkspaceBeforePrune = focus.workspace
    let workspacesToRemove = Workspace.all.filter {
        !workspaceShouldSurviveReconciliation($0, retainedEmptyWorkspaceIds: retainedEmptyWorkspaceIds)
    }
    let collectedByProject = Dictionary(grouping: workspacesToRemove.filter(\.usesAutomaticDisplayName), by: \.projectId)
    var numbersBeforeCollection: [WorkspaceProjectId: [WorkspaceId: Int]] = [:]
    for (projectId, collected) in collectedByProject where !projectHasPersistentWorkspaces(projectId) {
        let indices = automaticWorkspaceDisplayIndices(in: projectId, focusedWorkspace: focusedWorkspaceBeforePrune)
        if collected.contains(where: { indices[$0.id] != nil }) {
            numbersBeforeCollection[projectId] = indices
        }
    }
    var focusedReplacement: Workspace?

    for workspace in workspacesToRemove {
        let replacement = replacementWorkspaceForPrunedWorkspace(
            workspace,
            retainedEmptyWorkspaceIds: retainedEmptyWorkspaceIds,
        )
        if workspace.isVisible, let replacement {
            check(
                workspace.workspaceMonitor.setActiveWorkspace(replacement),
                "Can't replace pruned empty workspace '\(workspace.name)' with '\(replacement.name)'",
            )
        }
        if workspace == focusedWorkspaceBeforePrune {
            focusedReplacement = focusReplacementForPrunedWorkspace(workspace) ?? replacement
        }
        removeWorkspaceFromRegistry(workspace, forgetLabel: false)
    }

    for (projectId, priorIndices) in numbersBeforeCollection {
        compactAutomaticWorkspaceNumbers(in: projectId, priorIndices: priorIndices)
    }

    if let focusedReplacement, focus.workspace != focusedReplacement {
        _ = setFocus(to: focusedReplacement.toLiveFocus())
    }
}

@MainActor
func focusReplacementForPrunedWorkspace(_ workspace: Workspace) -> Workspace? {
    let visibleWorkspaces = Workspace.all.filter { $0.isVisible && $0 != workspace }
    if let mainVisible = visibleWorkspaces.first(where: { $0 === mainMonitor.activeWorkspace }) {
        return mainVisible
    }
    return visibleWorkspaces.first { $0.projectId == workspace.projectId } ?? visibleWorkspaces.first
}

@MainActor
func workspaceShouldSurviveReconciliation(
    _ workspace: Workspace,
    retainedEmptyWorkspaceIds: [WorkspaceScope: WorkspaceId],
) -> Bool {
    guard !workspace.isArchived else { return false }
    return workspace.isVisible || workspaceHasLifecycleWindows(workspace) || workspace.isConfiguredPersistent ||
        workspaceIsAwaitingRestoredWindows(workspace.name) ||
        macosMinimizedWindowsContainer.children.contains { ($0 as? Window)?.minimizedOriginWorkspace === workspace } ||
        projectWorkspaces(projectId: workspace.projectId).filter { !$0.isArchived }.count == 1 ||
        retainedEmptyWorkspaceIds[WorkspaceScope(projectId: workspace.projectId)] == workspace.id
}

@MainActor
func replacementWorkspaceForPrunedWorkspace(
    _ workspace: Workspace,
    retainedEmptyWorkspaceIds: [WorkspaceScope: WorkspaceId],
) -> Workspace? {
    let scope = WorkspaceScope(projectId: workspace.projectId)
    if let retainedWorkspaceId = retainedEmptyWorkspaceIds[scope],
       retainedWorkspaceId != workspace.id,
       let retainedWorkspace = runtime.workspaces.workspaceById[retainedWorkspaceId],
       workspaceIsAvailableForMonitor(retainedWorkspace, monitor: workspace.workspaceMonitor)
    {
        return retainedWorkspace
    }
    if let candidate = orderedWorkspaces(in: scope).first(where: {
        $0.id != workspace.id &&
            workspaceShouldSurviveReconciliation($0, retainedEmptyWorkspaceIds: retainedEmptyWorkspaceIds) &&
            (workspaceHasSidebarVisibleWindows($0) || $0.isConfiguredPersistent) &&
            workspaceIsAvailableForMonitor($0, monitor: workspace.workspaceMonitor)
    }) {
        return candidate
    }
    if workspace.isVisible {
        return createBlankWorkspace(projectId: workspace.projectId, monitor: workspace.workspaceMonitor)
    }
    return nil
}

@MainActor
func ensureVisibleActiveProjectWorkspaces() {
    for monitor in monitors where runtime.workspaces.visibleWorkspace(for: monitor) == nil {
        let viewportId = MonitorViewportId(monitor)
        let projectId = fallbackProjectIdForMissingActiveWorkspace(on: viewportId)
        let workspace = availablePreferredWorkspace(projectId: projectId, monitor: monitor)
            ?? createBlankWorkspace(projectId: projectId, monitor: monitor)
        check(monitor.setActiveWorkspace(workspace))
    }
}

@MainActor
private func fallbackProjectIdForMissingActiveWorkspace(on viewportId: MonitorViewportId) -> WorkspaceProjectId {
    guard let viewport = runtime.workspaces.monitorViewportsById[viewportId] else {
        return workspaceProjectDefaultId
    }
    if let previousProjectId = viewport.previousWorkspaceId.flatMap({ runtime.workspaces.workspaceById[$0]?.projectId }) {
        return previousProjectId
    }
    if let rememberedProjectId = viewport.lastActiveWorkspaceByProject
        .sorted(by: { $0.key < $1.key })
        .first(where: { entry in runtime.workspaces.workspaceById[entry.value] != nil })?
        .key
    {
        return rememberedProjectId
    }
    return workspaceProjectDefaultId
}

@MainActor
func availablePreferredWorkspace(projectId: WorkspaceProjectId, monitor: Monitor) -> Workspace? {
    orderedWorkspacesForPresentation().first {
        $0.projectId == projectId && !$0.isArchived && workspaceIsAvailableForMonitor($0, monitor: monitor)
    }
}

