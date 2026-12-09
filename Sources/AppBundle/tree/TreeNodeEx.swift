import AppKit
import Common

extension TreeNode {
    /// Preorder traversal of this node and its descendants. Traversals that
    /// prune (skip a subtree) or key off `nodeCases` keep their own recursion.
    func visitNodesRecursive(_ body: (TreeNode) -> Void) {
        body(self)
        for child in children {
            child.visitNodesRecursive(body)
        }
    }
    var allLeafWindowsRecursive: [Window] {
        var result: [Window] = []
        visitNodesRecursive { if let window = $0 as? Window { result.append(window) } }
        return result
    }

    func containsLeafWindow(withId windowId: UInt32) -> Bool {
        if let window = self as? Window {
            return window.windowId == windowId
        }
        return children.contains { $0.containsLeafWindow(withId: windowId) }
    }

    var ownIndex: Int? {
        guard let parent else { return nil }
        return parent.children.firstIndex(of: self).orDie()
    }

    var parents: [NonLeafTreeNodeObject] { parent.flatMap { [$0] + $0.parents } ?? [] }
    var parentsWithSelf: [TreeNode] { parent.flatMap { [self] + $0.parentsWithSelf } ?? [self] }

    /// Also see visualWorkspace
    var nodeWorkspace: Workspace? {
        self as? Workspace ?? parent?.nodeWorkspace
    }

    /// Also see: workspace
    @MainActor
    var visualWorkspace: Workspace? { nodeWorkspace ?? nodeMonitor?.activeWorkspace }

    @MainActor
    var nodeMonitor: Monitor? {
        switch self.nodeCases {
            case .workspace(let ws): ws.workspaceMonitor
            case .window, .tilingContainer, .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
                parent?.nodeMonitor
            case .macosMinimizedWindowsContainer, .macosPopupWindowsContainer: nil
        }
    }

    var mostRecentWindowRecursive: Window? {
        self as? Window ?? mostRecentChild?.mostRecentWindowRecursive
    }

    var mostRecentWorkspaceFocusableWindowRecursive: Window? {
        mostRecentWorkspaceFocusableWindowRecursive(excluding: nil)
    }

    func mostRecentWorkspaceFocusableWindowRecursive(excluding excludedWindow: Window?, including: (Window) -> Bool = { _ in true }) -> Window? {
        switch nodeCases {
            case .window(let window):
                return window != excludedWindow && including(window) && window.participatesInWorkspaceFocus ? window : nil
            case .tilingContainer, .workspace:
                for child in childrenByMostRecentUse {
                    if let window = child.mostRecentWorkspaceFocusableWindowRecursive(excluding: excludedWindow, including: including) {
                        return window
                    }
                }
                return nil
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosHiddenAppsWindowsContainer, .macosPopupWindowsContainer:
                return nil
        }
    }

    var anyLeafWindowRecursive: Window? {
        if let window = self as? Window {
            return window
        }
        for child in children {
            if let window = child.anyLeafWindowRecursive {
                return window
            }
        }
        return nil
    }

    // Doesn't contain at least one window
    var isEffectivelyEmpty: Bool {
        anyLeafWindowRecursive == nil
    }

    @MainActor
    var hWeight: CGFloat {
        get { getWeight(.h) }
        set { setWeight(.h, newValue) }
    }

    @MainActor
    var vWeight: CGFloat {
        get { getWeight(.v) }
        set { setWeight(.v, newValue) }
    }

    /// Returns closest parent that has children in the specified direction relative to `self`
    func closestParent(
        hasChildrenInDirection direction: CardinalDirection,
        withLayout layout: Layout?,
    ) -> (parent: TilingContainer, ownIndex: Int)? {
        let innermostChild = parentsWithSelf.first(where: { (node: TreeNode) -> Bool in
            return switch node.parent?.cases {
                // stop searching. We didn't find it, or something went wrong
                case .workspace, nil, .macosMinimizedWindowsContainer,
                     .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer, .macosPopupWindowsContainer:
                    true
                case .tilingContainer(let parent):
                    (layout == nil || parent.layout == layout) &&
                        parent.orientation == direction.orientation &&
                        (node.ownIndex.map { parent.children.indices.contains($0 + direction.focusOffset) } ?? true)
            }
        })
        guard let innermostChild else { return nil }
        switch innermostChild.parent?.cases {
            case .tilingContainer(let parent):
                check(parent.orientation == direction.orientation)
                return innermostChild.ownIndex.map { (parent, $0) }
            case .workspace, nil, .macosMinimizedWindowsContainer,
                 .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer, .macosPopupWindowsContainer:
                return nil
        }
    }

    func directChild(in ancestor: TilingContainer) -> TreeNode? {
        parentsWithSelf.first(where: { $0.parent === ancestor })
    }
}

extension Window {
    var participatesInWorkspaceFocus: Bool {
        guard let parent else { return false }
        return switch getChildParentRelation(child: self, parent: parent) {
            case .floatingWindow, .tiling:
                true
            case .macosNativeFullscreenWindow, .macosNativeHiddenAppWindow,
                 .macosNativeMinimizedWindow, .macosPopupWindow,
                .rootTilingContainer, .shimContainerRelation:
                false
        }
    }

    @MainActor
    var nearestWindowTabGroup: TilingContainer? {
        parentsWithSelf
            .lazy
            .compactMap { $0 as? TilingContainer }
            .first(where: \.isWindowTabGroup)
    }
}

extension TilingContainer {
    var isWindowTabGroup: Bool {
        layout == .tabGroup && children.count > 1
    }
}

extension Window {
    /// A tab other than its group's active one.
    @MainActor var isInactiveWindowTab: Bool {
        guard let group = nearestWindowTabGroup, group.usesWindowTabBehavior else { return false }
        return group.tabActiveWindow !== self
    }
}
