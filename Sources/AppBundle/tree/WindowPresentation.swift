/// Resolves where a window is presented without changing its tree membership.
@MainActor
struct WindowPresentation {
    let window: Window

    init(_ window: Window) { self.window = window }

    var workspace: Workspace? {
        if runtime.scratchpad.contains(window) {
            return runtime.scratchpad.presentedWorkspace(for: window)
        }
        return window.nodeWorkspace
    }

    var focusWorkspace: Workspace? {
        runtime.scratchpad.contains(window) ? workspace : window.visualWorkspace
    }

    var followsWorkspaceLayout: Bool { !runtime.scratchpad.contains(window) }

    var parksWithWorkspace: Bool {
        // Modal dialogs block their app: parking one hides the very dialog the
        // app is waiting on, so modals never park with a hidden workspace.
        followsWorkspaceLayout && workspace?.isVisible == false && !window.isModalDialog
    }

    func revealsWithWorkspace(fullscreenTarget: TreeNode?) -> Bool {
        guard followsWorkspaceLayout, workspace?.isVisible == true else { return false }
        // Dialogs/modals stay visible even behind a fullscreen sibling or as an
        // inactive tab: their apps are blocked on them.
        if window.isDialogOrModal { return true }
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
