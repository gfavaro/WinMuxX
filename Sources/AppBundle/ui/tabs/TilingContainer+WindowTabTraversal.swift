extension TilingContainer {
    @MainActor
    var allTabbedContainersRecursive: [TilingContainer] {
        var result: [TilingContainer] = []
        visitNodesRecursive { node in
            if let container = node as? TilingContainer, container.usesWindowTabBehavior {
                result.append(container)
            }
        }
        return result
    }

    @MainActor
    var windowTabBarReferenceRect: Rect? {
        lastAppliedLayoutPhysicalRect
    }
}
