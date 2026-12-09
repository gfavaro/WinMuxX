import AppKit
import Common

/// Tabs are one spatial target; tab-index/tab-next/tab-prev select their hidden content.
@MainActor
func dwindleGeometry(in workspace: Workspace, weightMap: WindowResizePreviewWeightMap = .init(), physical: Bool = false) -> [ObjectIdentifier: Rect] {
    var result: [ObjectIdentifier: Rect] = [:]
    let snapshotCache = MinimumSnapshotCache()
    let gaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitor)
    @MainActor
    func visit(_ node: TreeNode, _ rect: Rect) {
        result[ObjectIdentifier(node)] = rect
        if node is Window { return }
        guard let container = node as? TilingContainer else { return }
        switch container.layout {
            case .tabGroup:
                if let active = container.mostRecentChild {
                    let showsWindowTabs = container.showsWindowTabs
                    let content = physical && showsWindowTabs
                        ? Rect(topLeftX: rect.topLeftX + windowTabGroupShellHorizontalInset(),
                            topLeftY: rect.topLeftY + resolvedWindowTabReservedHeight() + windowTabGroupShellTopInset(),
                            width: max(rect.width - 2 * windowTabGroupShellHorizontalInset(), 0),
                            height: max(rect.height - resolvedWindowTabReservedHeight() - windowTabGroupShellTopInset() - windowTabGroupShellBottomInset(), 0)) : rect
                    visit(active, content)
                }
            case .dwindle, .tiles, .master:
                var ratios: [CGFloat] = []
                for index in container.children.indices {
                    ratios.append(weightMap.dwindleRatio(for: container, at: index))
                }
                var weights: [ObjectIdentifier: CGFloat] = [:]
                for child in container.children {
                    weights[ObjectIdentifier(child)] = weightMap.weight(for: child, orientation: container.orientation)
                }
                let frames = container.splitChildFrames(in: rect, gaps: gaps, physical: physical,
                    weightAt: {
                        guard let weight = weights[ObjectIdentifier($0)] else {
                            preconditionFailure("Tile frame requested for a child outside the container")
                        }
                        return weight
                    },
                    dwindleRatioAt: { ratios[$0] }, enforceMinimums: physical, snapshotCache: snapshotCache)
                for frame in frames { visit(frame.node, frame.frame) }
        }
    }
    let rect = workspaceTilingRect(workspace)
    if workspace.arrangement == .dwindle {
        visit(workspace.rootTilingContainer, physical ? rect.copy(\.height, max(rect.height - 1, 0)) : rect)
    } else {
        result[ObjectIdentifier(workspace.rootTilingContainer)] = rect
        for frame in workspace.arrangementGroupFrames(in: rect, gaps: gaps) {
            visit(frame.node, physical ? frame.physical : frame.virtual)
        }
    }
    return result
}
