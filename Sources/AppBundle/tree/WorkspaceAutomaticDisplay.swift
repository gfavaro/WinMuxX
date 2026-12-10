import Foundation
@MainActor
func automaticWorkspaceDisplayIndex(_ workspace: Workspace, focusedWorkspace: Workspace?) -> Int? {
    if workspace.explicitWorkspaceLetter != nil { return nil }
    if workspace.isConfiguredPersistent { return parsePositiveWorkspaceDisplayIndex(workspace.name) }
    let persistent = projectHasPersistentWorkspaces(workspace.projectId)
    let indices = automaticWorkspaceDisplayIndices(in: workspace.projectId, focusedWorkspace: focusedWorkspace)
    // A newly created transient slot may not enter retention until a window is
    // moved into it. Its provisional name still uses the next unreserved number.
    return indices[workspace.id] ?? (persistent ? lowestUnusedPositiveIndex(Set(indices.values)) : nil)
}

@MainActor
func projectHasPersistentWorkspaces(_ projectId: WorkspaceProjectId) -> Bool {
    projectWorkspaces(projectId: projectId).contains { !$0.isArchived && $0.isConfiguredPersistent }
}

/// Allocation memo: this runs inside per-row label computation during every
/// sidebar re-render (including every drag event), so recomputing it per
/// call made drags lag. Keyed by project+focused; validated by a cheap
/// signature over the allocation's inputs (registry order, stable/restored
/// numbers, naming flags, persistent config) plus a short TTL covering the
/// one input the signature cannot see cheaply (visibility/window counts).
@MainActor
private var automaticDisplayIndicesCache: [String: (signature: Int, computedAt: Date, indices: [WorkspaceId: Int])] = [:]

/// Test-fixture reset hook: caches are process-global, fixtures are not.
@MainActor
func invalidateAutomaticDisplayIndicesCache() {
    automaticDisplayIndicesCache.removeAll()
    clearWorkspaceNavigationShortcutCache()
}

@MainActor
func automaticWorkspaceDisplayIndicesSignature(in projectId: WorkspaceProjectId, focusedWorkspace: Workspace?) -> Int {
    var hasher = Hasher()
    hasher.combine(projectId.rawValue)
    hasher.combine(focusedWorkspace?.id.rawValue ?? "")
    hasher.combine(config.persistentWorkspaces)
    let workspaces = runtime.workspaces.projectsById[projectId].map {
        $0.workspaceOrder.compactMap { runtime.workspaces.workspaceById[$0] }.filter { $0.projectId == projectId }
    } ?? []
    for workspace in (workspaces.isEmpty ? projectWorkspaces(projectId: projectId) : workspaces) {
        hasher.combine(workspace.id.rawValue)
        hasher.combine(workspace.name)
        hasher.combine(workspace.stableWorkspaceNumber)
        hasher.combine(workspace.restoredDisplayIndex)
        hasher.combine(workspace.isArchived)
        hasher.combine(workspace.usesAutomaticDisplayName)
        hasher.combine(workspace.explicitWorkspaceLetter)
        // Cheap visibility proxies: allocation's visible-set step depends on
        // them, and they change exactly when windows attach/detach at root.
        hasher.combine(workspace.rootTilingContainer.children.count)
        hasher.combine(workspace.floatingWindows.count)
        hasher.combine(workspace.isVisible)
    }
    return hasher.finalize()
}

/// Allocate live numbers once per project, using registry order rather than the
/// resulting display order. Presentation and labels must use the same allocation.
@MainActor
func automaticWorkspaceDisplayIndices(in projectId: WorkspaceProjectId, focusedWorkspace: Workspace? = nil) -> [WorkspaceId: Int] {
    let cacheKey = "\(projectId.rawValue)|\(focusedWorkspace?.id.rawValue ?? "")"
    let signature = automaticWorkspaceDisplayIndicesSignature(in: projectId, focusedWorkspace: focusedWorkspace)
    if let cached = automaticDisplayIndicesCache[cacheKey],
       cached.signature == signature,
       Date().timeIntervalSince(cached.computedAt) < 0.5
    {
        return cached.indices
    }
    let indices = computeAutomaticWorkspaceDisplayIndices(in: projectId, focusedWorkspace: focusedWorkspace)
    automaticDisplayIndicesCache[cacheKey] = (signature: signature, computedAt: Date(), indices: indices)
    return indices
}

@MainActor
private func computeAutomaticWorkspaceDisplayIndices(in projectId: WorkspaceProjectId, focusedWorkspace: Workspace? = nil) -> [WorkspaceId: Int] {
    // Positional numbering (upstream model): a workspace's number is its
    // place in the registry/presentation order, recomputed live. Persistent
    // workspaces keep their named number and reserve it; explicit-letter
    // workspaces are unnumbered; everything else fills the lowest free
    // slots in order. Badge, tray indicator, and `workspace N` targets all
    // read this one allocation, so `alt-2` always reaches the second space.
    // Persisted stable/restored numbers are still read for launch ordering
    // fallbacks but no longer feed this allocation.
    let workspaces = projectWorkspaces(projectId: projectId).filter { !$0.isArchived }
    let visibleIds = Set(userFacingWorkspaces(workspaces, focusedWorkspace: focusedWorkspace).map(\.id))
    let hasPersistent = workspaces.contains(where: \.isConfiguredPersistent)
    var reserved = Set(workspaces.filter { $0.isConfiguredPersistent || (!$0.usesAutomaticDisplayName && !hasPersistent) }
        .compactMap { parsePositiveWorkspaceDisplayIndex($0.name) })
    var indices: [WorkspaceId: Int] = [:]
    for workspace in workspaces where workspace.isConfiguredPersistent {
        indices[workspace.id] = parsePositiveWorkspaceDisplayIndex(workspace.name)
    }
    for workspace in workspaces where indices[workspace.id] == nil
        && workspace.explicitWorkspaceLetter == nil
        && (workspace.usesAutomaticDisplayName || hasPersistent)
        && visibleIds.contains(workspace.id) {
        let number = lowestUnusedPositiveIndex(reserved)
        indices[workspace.id] = number
        reserved.insert(number)
    }
    return indices
}

@MainActor
func scopedAutomaticDisplayWorkspaces(current: Workspace) -> [Workspace] {
    orderedWorkspacesForPresentation()
        .filter { $0.projectId == current.projectId }
        .filter { userFacingWorkspaces([$0], focusedWorkspace: current).contains($0) }
        .filter { $0.usesAutomaticDisplayName || $0.isConfiguredPersistent || projectHasPersistentWorkspaces(current.projectId) }
}

@MainActor
func createAdjacentTransientBlankWorkspaceIfAllowed(named workspaceName: String, from current: Workspace) -> Workspace? {
    guard let targetIndex = parsePositiveWorkspaceDisplayIndex(workspaceName) else {
        return nil
    }
    let automaticDisplayWorkspaces = scopedAutomaticDisplayWorkspaces(current: current)
    guard targetIndex == nextAdjacentWorkspaceDisplayIndex(current: current) else { return nil }
    if let lastWorkspace = automaticDisplayWorkspaces.last,
       orderedUserFacingWorkspaces(in: current.projectId, focusedWorkspace: current).count > 1,
       lastWorkspace.isOrdinaryEmptySlot {
        return nil
    }

    let workspace = Workspace.get(byName: nextAutomaticWorkspaceName(for: current.workspaceMonitor))
    workspace.markAsTransientBlank()
    workspace.assignProject(current.projectId)
    workspace.stableWorkspaceNumber = targetIndex
    workspace.seedMonitorIfNeeded(current.workspaceMonitor)
    return workspace
}

@MainActor
func nextAdjacentWorkspaceDisplayIndex(current: Workspace) -> Int {
    let indices = orderedUserFacingWorkspaces(in: current.projectId, focusedWorkspace: current).compactMap {
        $0.usesAutomaticDisplayName || projectHasPersistentWorkspaces(current.projectId)
            ? automaticWorkspaceDisplayIndex($0, focusedWorkspace: current)
            : parsePositiveWorkspaceDisplayIndex($0.name)
    }
    let reserved = Set(automaticWorkspaceDisplayIndices(in: current.projectId).values).union(indices)
    return lowestUnusedPositiveIndex(reserved)
}

/// `next` past the last workspace, without wrapping or a list from stdin, may open a new blank
/// workspace after it, for `workspace` and `move-node-to-workspace` alike.
@MainActor
func createNextTransientBlankWorkspaceIfAllowed(
    from current: Workspace,
    isNext: Bool,
    wrapAround: Bool,
    usesStdin: Bool,
) -> Workspace? {
    guard isNext, !wrapAround, !usesStdin else { return nil }
    let nextWorkspaceIndex = nextAdjacentWorkspaceDisplayIndex(current: current)
    return createAdjacentTransientBlankWorkspaceIfAllowed(named: String(nextWorkspaceIndex), from: current)
}


