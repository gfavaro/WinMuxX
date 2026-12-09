/// Resolves where a window is presented without changing its tree membership.
@MainActor
struct WindowPresentation {
    let window: Window

    init(_ window: Window) { self.window = window }

    var workspace: Workspace? {
        if Scratchpad.shared.contains(window) {
            return Scratchpad.shared.presentedWorkspace(for: window)
        }
        return window.nodeWorkspace
    }

    var focusWorkspace: Workspace? {
        Scratchpad.shared.contains(window) ? workspace : window.visualWorkspace
    }

    var followsWorkspaceLayout: Bool { !Scratchpad.shared.contains(window) }

    var parksWithWorkspace: Bool {
        followsWorkspaceLayout && workspace?.isVisible == false
    }

    func revealsWithWorkspace(fullscreenTarget: TreeNode?) -> Bool {
        guard followsWorkspaceLayout, workspace?.isVisible == true else { return false }
        if let target = fullscreenTarget,
           !window.parentsWithSelf.contains(where: { $0 === target }) { return false }
        guard let group = window.nearestWindowTabGroup, group.usesWindowTabBehavior else { return true }
        return group.tabActiveWindow == window
    }
}

extension Workspace {
    /// Layout and the preceding reveal pass must agree on which subtree is visible.
    @MainActor var fullscreenLayoutTarget: TreeNode? {
        if let group = rootTilingContainer.allTabbedContainersRecursive.first(where: \.hasFullscreenTab) {
            return group
        }
        guard let window = rootTilingContainer.mostRecentWindowRecursive, window.isFullscreen else { return nil }
        return window
    }
}
