import Common
import Foundation
import HotKey

func isSidebarDraftWorkspaceName(_ name: String) -> Bool {
    name.hasPrefix(sidebarDraftWorkspacePrefix)
}

func sidebarDraftWorkspaceIndex(_ name: String) -> Int? {
    guard isSidebarDraftWorkspaceName(name) else { return nil }
    let suffix = name.replacingOccurrences(of: sidebarDraftWorkspacePrefix, with: "")
    return Int(suffix)
}

@MainActor
func clearWorkspaceSidebarLabelIfNeeded(_ workspaceName: String) {
    guard config.workspaceSidebar.workspaceLabels.removeValue(forKey: workspaceName) != nil else { return }
    if !isUnitTest {
        try? persistWorkspaceSidebarLabel(workspaceName: workspaceName, label: nil)
    }
}

/// Only internal sidebar draft names are recycled, so only their stale labels go. A label
/// the user wrote for a workspace that does not exist yet (one a rule or a window will
/// create) stays in the config (WinMux issue #27).
@MainActor
func clearOrphanedWorkspaceSidebarLabels() {
    for workspaceName in config.workspaceSidebar.workspaceLabels.keys
    where isSidebarDraftWorkspaceName(workspaceName) && runtime.workspaces.workspace(named: workspaceName) == nil
    {
        clearWorkspaceSidebarLabelIfNeeded(workspaceName)
    }
}

@MainActor
func workspacePresentationDisplayIndex(_ workspace: Workspace, focusedWorkspace: Workspace? = nil) -> Int? {
    if workspace.explicitWorkspaceLetter != nil { return nil }
    if workspace.usesAutomaticDisplayName || workspace.isConfiguredPersistent || projectHasPersistentWorkspaces(workspace.projectId) {
        return automaticWorkspaceDisplayIndex(workspace, focusedWorkspace: focusedWorkspace ?? focus.workspace)
    }
    if let number = parsePositiveWorkspaceDisplayIndex(workspace.name) { return number }
    return orderedUserFacingWorkspaces(in: workspace.projectId, focusedWorkspace: focusedWorkspace ?? focus.workspace)
        .firstIndex(of: workspace).map { $0 + 1 }
}

@MainActor
func workspaceDefaultDisplayName(_ workspaceName: String) -> String {
    if let workspace = Workspace.existing(byName: workspaceName) {
        if let letter = workspace.explicitWorkspaceLetter { return letter }
        if let shortcut = workspaceNavigationShortcut(workspace) { return shortcut.key }
        if workspace.isConfiguredPersistent {
            return parsePositiveWorkspaceDisplayIndex(workspaceName).map { "Workspace \($0)" } ?? workspaceName
        }
        if let index = workspacePresentationDisplayIndex(workspace)
        {
            return "Workspace \(index)"
        }
        // A slot not yet presented (for example, a newly created empty slot)
        // can still use its provisional index until it enters the visible list.
        let provisional = orderedWorkspaces(in: workspace.projectId).filter {
            $0 === workspace || isUserFacingWorkspace($0, focusedWorkspace: focus.workspace)
        }
        if let index = provisional.firstIndex(of: workspace) {
            return "Workspace \(index + 1)"
        }
        return workspaceName
    }
    if let index = sidebarDraftWorkspaceIndex(workspaceName) {
        return "Workspace \(index)"
    }
    return workspaceName
}

/// The label to honor for a workspace, if any. A label that is only a number
/// on an automatically named workspace is always corruption — an
/// unchanged-number rename commit or stray keystrokes captured by the rename
/// editor — because slot numbers are computed, never labeled. Ignoring such
/// labels here self-heals existing configs (e.g. `workspace-labels.5 = "7"`,
/// which made that workspace display as "Workspace 7").
@MainActor
func workspaceSidebarEffectiveLabel(_ workspaceName: String, labels: [String: String]) -> String? {
    // Labels are raw: what the user configured is what every surface shows.
    // (Upstream has no numeric-label guard either; numbering is positional,
    // so a numeric label simply overrides the position like any other text.)
    guard let label = labels[workspaceName]?.trimmingCharacters(in: .whitespacesAndNewlines),
          !label.isEmpty
    else { return nil }
    return label
}

@MainActor
func workspaceDisplayName(_ workspaceName: String) -> String {
    if let configuredName = workspaceSidebarEffectiveLabel(workspaceName, labels: config.workspaceSidebar.workspaceLabels) {
        return configuredName
    }
    return workspaceDefaultDisplayName(workspaceName)
}

/// Full titles use the workspace noun once, including for custom labels.
func workspaceTitle(_ displayName: String) -> String {
    let lowercased = displayName.lowercased()
    if lowercased == "workspace" || lowercased.hasPrefix("workspace ") { return displayName }
    return "Workspace \(displayName)"
}

/// The shortcut determines list position independently of the displayed label.
@MainActor
func workspaceOrderingKey(_ workspace: Workspace) -> String {
    if let letter = workspace.explicitWorkspaceLetter { return letter }
    if let shortcut = workspaceNavigationShortcut(workspace) { return shortcut.key }
    if let number = automaticWorkspaceDisplayIndex(workspace, focusedWorkspace: nil)
        ?? parsePositiveWorkspaceDisplayIndex(workspace.name) { return String(number) }
    return workspaceDisplayName(workspace.name)
}

@MainActor
func workspacesInShortcutOrder(_ workspaces: [Workspace]) -> [Workspace] {
    workspaces.map { ($0, workspaceOrderingKey($0)) }
        .sorted { workspaceTitlePrecedes($0.1, $1.1) }.map { $0.0 }
}

/// Natural order for visible workspace lists. Equal labels keep their existing order.
func workspaceTitlePrecedes(_ lhs: String, _ rhs: String) -> Bool {
    let prefix = "workspace "
    func label(_ title: String) -> String {
        title.lowercased().hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title
    }
    let left = label(lhs)
    let right = label(rhs)
    switch (Int(left), Int(right)) {
        case let (a?, b?): return a < b
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return left.localizedStandardCompare(right) == .orderedAscending
    }
}

/// Only direct Go bindings name a workspace. Send, relative and compound bindings
/// can have different keys and do not identify one destination.
/// Per-workspace shortcut resolution walks every main-mode binding and, for
/// direct targets, the display-index allocation. Sidebar rows re-evaluate
/// it on every render (every drag event), so memoize briefly: keyed by the
/// allocation signature (renumbering invalidates) with a short TTL for
/// binding/config changes.
@MainActor
private var navigationShortcutCache: [WorkspaceId: (signature: Int, computedAt: Date, result: (key: String, notation: String)?)] = [:]

@MainActor
func clearWorkspaceNavigationShortcutCache() {
    navigationShortcutCache.removeAll()
}

@MainActor
func workspaceNavigationShortcut(_ workspace: Workspace) -> (key: String, notation: String)? {
    let signature = automaticWorkspaceDisplayIndicesSignature(in: workspace.projectId, focusedWorkspace: workspace)
    if let cached = navigationShortcutCache[workspace.id],
       cached.signature == signature,
       Date().timeIntervalSince(cached.computedAt) < 0.5
    {
        return cached.result
    }
    let result = computeWorkspaceNavigationShortcut(workspace)
    navigationShortcutCache[workspace.id] = (signature: signature, computedAt: Date(), result: result)
    return result
}

@MainActor
private func computeWorkspaceNavigationShortcut(_ workspace: Workspace) -> (key: String, notation: String)? {
    let bindings = config.modes[mainModeId]?.bindings.values.sorted {
        $0.descriptionWithKeyNotation > $1.descriptionWithKeyNotation
    } ?? []
    for binding in bindings {
        guard binding.commands.count == 1, let command = binding.commands.first as? WorkspaceCommand,
              command.args.monitorDescription == nil else { continue }
        let key = binding.keyCode.toString().uppercased()
        guard key.utf8.count == 1, key.first?.isLetter == true || key.first?.isNumber == true else { continue }
        if let name = command.args.internalName {
            if name.raw == workspace.name { return (key, binding.descriptionWithKeyNotation) }
        } else if case .direct(let name) = command.args.target.val,
                  findDirectWorkspaceTarget(named: name.raw, from: workspace) === workspace {
            return (key, binding.descriptionWithKeyNotation)
        }
    }
    return nil
}
