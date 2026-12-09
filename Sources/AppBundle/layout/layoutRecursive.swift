import AppKit
import Common

/// Space around the windows of a tab group whose tab strip is off, in points.
let tabGroupPadding: CGFloat = 30

extension Workspace {
    @MainActor
    func layoutWorkspace() async throws {
        var pinIndicatorShown = false
        defer { if !pinIndicatorShown { ScrollingPinIndicator.shared.hide(self) } }
        applyConfiguredLayout()
        normalizeMasterLayout()
        if isEffectivelyEmpty { return }
        let rect = workspaceTilingRect(self)
        let context = LayoutContext(self)
        let fullscreenTarget = fullscreenLayoutTarget
        if let tabGroup = fullscreenTarget as? TilingContainer {
            lastAppliedLayoutPhysicalRect = rect
            lastAppliedLayoutVirtualRect = rect
            rootTilingContainer.lastAppliedLayoutPhysicalRect = rect
            rootTilingContainer.lastAppliedLayoutVirtualRect = rect
            tabGroup.lastAppliedLayoutPhysicalRect = rect
            tabGroup.lastAppliedLayoutVirtualRect = rect
            try await hideAllWindowsExcept(tabGroup)
            try await tabGroup.layoutRecursive(rect.topLeftCorner, width: rect.width, height: rect.height, virtual: rect, context)
            return
        }
        if let fullscreenWindow = fullscreenTarget as? Window {
            lastAppliedLayoutPhysicalRect = rect
            lastAppliedLayoutVirtualRect = rect
            rootTilingContainer.lastAppliedLayoutPhysicalRect = rect
            rootTilingContainer.lastAppliedLayoutVirtualRect = rect
            try await hideAllWindowsExcept(fullscreenWindow)
            fullscreenWindow.lastAppliedLayoutVirtualRect = rect
            fullscreenWindow.lastAppliedLayoutPhysicalRect = nil
            try await skippingUnansweredApp { try await fullscreenWindow.layoutFullscreen(context) }
            return
        }
        if arrangement == .tabbed {
            lastAppliedLayoutPhysicalRect = rect
            lastAppliedLayoutVirtualRect = rect
            rootTilingContainer.lastAppliedLayoutPhysicalRect = rect
            rootTilingContainer.lastAppliedLayoutVirtualRect = rect
            // Each tab group shows its chosen window under its own bar; every other window waits
            // hidden, as background tabs do. The tree beneath stays as it was, so returning to
            // Dwindle or Master restores it.
            syncTabbedGroups()
            let gaps = context.resolvedGaps.inner
            let gap = CGSize(width: gaps.horizontal, height: gaps.vertical)
            tabbedState.presentedLayout = foldedTabbedLayout(in: rect, gap: gap)
            let frames = tabbedState.presentedLayout?.frames(in: rect, gap: gap) ?? []
            // A group not shown now (its windows briefly missing, or folded into another's bar) is no
            // neighbour to move to.
            for group in tabbedGroups { group.lastFrame = nil }
            let shown = Set(frames.compactMap { $0.0.displayedWindow?.windowId })
            for window in rootTilingContainer.allLeafWindowsRecursive where !shown.contains(window.windowId) {
                try await window.parkHiddenLayoutWindow()
            }
            for (group, frame) in frames {
                group.lastFrame = frame
                guard let window = group.displayedWindow else { continue }
                let content = workspaceTabbedContentRect(frame)
                try await window.layoutRecursive(content.topLeftCorner, width: content.width, height: content.height,
                                                 virtual: content, context)
            }
            for window in children.filterIsInstance(of: Window.self) {
                window.lastAppliedLayoutPhysicalRect = nil
                window.lastAppliedLayoutVirtualRect = nil
                try await skippingUnansweredApp { try await window.layoutFloatingWindow(context) }
            }
            return
        }
        if arrangement == .master || arrangement == .scrolling {
            lastAppliedLayoutPhysicalRect = rect
            lastAppliedLayoutVirtualRect = rect
            rootTilingContainer.lastAppliedLayoutPhysicalRect = rect
            rootTilingContainer.lastAppliedLayoutVirtualRect = rect
            try await layoutWorkspaceGroups(in: rect, context)
            if arrangement == .scrolling {
                ScrollingPinIndicator.shared.update(self, rect: rect, gaps: context.resolvedGaps)
                pinIndicatorShown = true
            }
            for window in children.filterIsInstance(of: Window.self) {
                window.lastAppliedLayoutPhysicalRect = nil
                window.lastAppliedLayoutVirtualRect = nil
                try await skippingUnansweredApp { try await window.layoutFloatingWindow(context) }
            }
            return
        }
        // If monitors are aligned vertically and the monitor below has smaller width, then macOS may not allow the
        // window on the upper monitor to take full width. rect.height - 1 resolves this problem
        // But I also faced this problem in monitors horizontal configuration. ¯\_(ツ)_/¯
        try await layoutRecursive(rect.topLeftCorner, width: rect.width, height: rect.height - 1, virtual: rect, context)
    }
}

/// The area under a Tabbed workspace's tab bar.
@MainActor
func workspaceTabbedContentRect(_ rect: Rect) -> Rect {
    windowTabGroupContentRect(inGroupFrame: rect, headerHeight: min(resolvedWindowTabBarHeight(), rect.height))
}

@MainActor
private func layoutWorkspaceGroups(in rect: Rect, _ context: LayoutContext) async throws {
    let workspace = context.workspace
    let scrolling = workspace.arrangement == .scrolling
    if scrolling { workspace.scrollToFocusedColumnIfNeeded() }
    let frames = workspace.arrangementGroupFrames(in: rect, gaps: context.resolvedGaps, snapshotCache: context.minimumSnapshotCache)
    let viewport = scrolling ? workspace.scrollingMetrics.geometry.area : nil
    let pinned = scrolling ? workspace.pinnedScrollingColumn : nil
    for frame in frames {
        // A Scrolling column off the viewport is pushed against the display edge by macOS,
        // so what it then reports is not the app's real size. A pinned column is always shown.
        let concealed = frame.node !== pinned &&
            (viewport.map { !CGRect(origin: frame.virtual.topLeftCorner, size: frame.virtual.size).intersects($0) } ?? false)
        for window in frame.node.allLeafWindowsRecursive { window.isConcealedByScrolling = concealed }
        try await frame.node.layoutRecursive(frame.physical.topLeftCorner, width: frame.physical.width,
                                             height: frame.physical.height, virtual: frame.virtual, context)
    }
    if scrolling { workspace.captureScrollingViewportAnchor() }
}

extension TreeNode {
    @MainActor
    fileprivate func layoutRecursive(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let physicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        switch nodeCases {
            case .workspace(let workspace):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                try await workspace.rootTilingContainer.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
                for window in workspace.children.filterIsInstance(of: Window.self) {
                    window.lastAppliedLayoutPhysicalRect = nil
                    window.lastAppliedLayoutVirtualRect = nil
                    try await skippingUnansweredApp { try await window.layoutFloatingWindow(context) }
                }
            case .window(let window):
                guard WindowPresentation(window).followsWorkspaceLayout else { return }
                window.preserveRestoredWorkspacePreview = false
                if window.windowId != currentlyManipulatedWithMouseWindowId || isPinnedDraggedWindow(window.windowId) {
                    let previousPhysicalRect = lastAppliedLayoutPhysicalRect
                    lastAppliedLayoutVirtualRect = virtual
                    let isFullscreenTab = window.nearestWindowTabGroup?.hasFullscreenTab == true
                    if window.isFullscreen && !isFullscreenTab && window == context.workspace.rootTilingContainer.mostRecentWindowRecursive {
                        lastAppliedLayoutPhysicalRect = nil
                        try await skippingUnansweredApp { try await window.layoutFullscreen(context) }
                    } else {
                        lastAppliedLayoutPhysicalRect = physicalRect
                        if !isFullscreenTab {
                            window.isFullscreen = false
                        }
                        let leftAlone = !window.isHiddenInCorner && frameRecoveryLeavesAlone(window, tile: physicalRect)
                        if !leftAlone, window.isHiddenInCorner || !canReuseLastAppliedWindowFrame(previousPhysicalRect: previousPhysicalRect, nextPhysicalRect: physicalRect) {
                            let target = CGRect(origin: point, size: CGSize(width: width, height: height))
                            if try await !skippingUnansweredApp({ try await runtime.windowMotion.apply(window, target: target) }) {
                                // Not written: the next layout must not take this tile as applied.
                                lastAppliedLayoutPhysicalRect = nil
                            }
                        }
                    }
                }
            case .tilingContainer(let container):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                if container.usesWindowTabBehavior {
                    debugLog(.focus, "layoutRecursive tabContainer=\(ObjectIdentifier(container)) physicalRect=\(physicalRect) virtualRect=\(virtual)")
                }
                switch container.layout {
                    case .tiles, .master:
                        try await container.layoutTiles(point, width: width, height: height, virtual: virtual, context)
                    case .dwindle:
                        try await container.layoutDwindle(point, width: width, height: height, virtual: virtual, context)
                    case .tabGroup:
                        try await container.layoutTabGroup(point, width: width, height: height, virtual: virtual, context)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return // Nothing to do for weirdos
        }
    }
}

private func canReuseLastAppliedWindowFrame(previousPhysicalRect: Rect?, nextPhysicalRect: Rect) -> Bool {
    guard refreshSessionEvent?.canReuseLastAppliedWindowFrames == true else { return false }
    guard let previousPhysicalRect else { return false }
    // Repeated weight normalization can change fractions without changing the
    // whole-point frame sent to AX. Compare the actual native targets.
    let previous = CGRect(origin: previousPhysicalRect.topLeftCorner, size: previousPhysicalRect.size)
    let next = CGRect(origin: nextPhysicalRect.topLeftCorner, size: nextPhysicalRect.size)
    return windowMotionNativeTarget(previous) == windowMotionNativeTarget(next)
}

private struct LayoutContext {
    let workspace: Workspace
    let resolvedGaps: ResolvedGaps
    let minimumSnapshotCache = MinimumSnapshotCache()

    @MainActor
    init(_ workspace: Workspace) {
        self.workspace = workspace
        self.resolvedGaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitor)
    }
}

extension Window {
    @MainActor
    fileprivate func layoutFloatingWindow(_ context: LayoutContext) async throws {
        guard WindowPresentation(self).followsWorkspaceLayout else { return }
                // A failed corner restoration must retry from its saved position, rather
        // than treating the still-parked native frame as a cross-display move.
        guard !isHiddenInCorner else { return }
        preserveRestoredWorkspacePreview = false
        // With a single monitor the cross-monitor proportional move below is always a no-op,
        // so skip the AX round-trip it would need. This runs for every floating window on
        // every layout pass.
        if monitors.count == 1 {
            if isFullscreen {
                try await layoutFullscreen(context)
                isFullscreen = false
            }
            return
        }
        let workspace = context.workspace
        let windowRect = try await getAxRect() // Probably not idempotent
        let currentMonitor = windowRect?.center.monitorApproximation
        if let currentMonitor, let windowRect, workspace != currentMonitor.activeWorkspace {
            let windowTopLeftCorner = windowRect.topLeftCorner
            let xProportion = (windowTopLeftCorner.x - currentMonitor.visibleRect.topLeftX) / currentMonitor.visibleRect.width
            let yProportion = (windowTopLeftCorner.y - currentMonitor.visibleRect.topLeftY) / currentMonitor.visibleRect.height

            let workspaceRect = workspace.workspaceMonitor.visibleRect
            var newX = workspaceRect.topLeftX + xProportion * workspaceRect.width
            var newY = workspaceRect.topLeftY + yProportion * workspaceRect.height

            let windowWidth = windowRect.width
            let windowHeight = windowRect.height
            newX = newX.coerce(in: workspaceRect.minX ... max(workspaceRect.minX, workspaceRect.maxX - windowWidth))
            newY = newY.coerce(in: workspaceRect.minY ... max(workspaceRect.minY, workspaceRect.maxY - windowHeight))

            setAxFrame(CGPoint(x: newX, y: newY), nil)
        }
        if isFullscreen {
            try await layoutFullscreen(context)
            isFullscreen = false
        }
    }

    @MainActor
    fileprivate func layoutFullscreen(_ context: LayoutContext) async throws {
        let monitorRect = fullscreenWindowRect(self, in: context.workspace)
        let target = CGRect(origin: monitorRect.topLeftCorner, size: CGSize(width: monitorRect.width, height: monitorRect.height))
        if let window = self as? MacWindow, window.isHiddenInCorner {
            _ = try await window.restoreFromCorner(to: target)
        } else {
            setAxFrame(target.origin, target.size)
        }
    }
}

extension TilingContainer {
    @MainActor
    fileprivate func layoutTiles(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let rect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        let frames = splitChildFrames(in: rect, gaps: context.resolvedGaps, snapshotCache: context.minimumSnapshotCache)
        if layout == .master, frames.count == 2, width > 0, height > 0, let weight = frames[0].weight {
            masterRatio = weight / rect.getDimension(orientation)
        }
        for frame in frames {
            let child = frame.node
            // Laying out a sibling awaits, and the tree can change meanwhile (a window closes).
            // A child that left this container has nothing to lay out; the next refresh redoes it.
            guard child.parent === self else { continue }
            if let weight = frame.weight { child.setWeight(orientation, weight) }
            let childVirtual = Rect(
                topLeftX: frame.virtualFrame.topLeftX + virtual.topLeftX - point.x,
                topLeftY: frame.virtualFrame.topLeftY + virtual.topLeftY - point.y,
                width: frame.virtualFrame.width, height: frame.virtualFrame.height)
            try await child.layoutRecursive(frame.frame.topLeftCorner,
                width: frame.frame.width, height: frame.frame.height, virtual: childVirtual, context)
        }
    }

    @MainActor
    fileprivate func layoutDwindle(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let rect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        let frames = splitChildFrames(in: rect, gaps: context.resolvedGaps, asLayout: .dwindle, snapshotCache: context.minimumSnapshotCache)
        for frame in frames {
            let child = frame.node
            guard child.parent === self else { continue } // left while a sibling was laid out
            let childVirtual = Rect(
                topLeftX: virtual.topLeftX + frame.frame.topLeftX - point.x,
                topLeftY: virtual.topLeftY + frame.frame.topLeftY - point.y,
                width: frame.frame.width, height: frame.frame.height,
            )
            try await child.layoutRecursive(frame.frame.topLeftCorner, width: frame.frame.width, height: frame.frame.height, virtual: childVirtual, context)
        }
    }

    @MainActor
    fileprivate func layoutTabGroup(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        if usesWindowTabBehavior {
            let tabBarHeight = windowTabReservedHeight
            let shellHorizontalInset = showsWindowTabs ? windowTabGroupShellHorizontalInset() : 0
            let shellTopInset = showsWindowTabs ? windowTabGroupShellTopInset() : 0
            let shellBottomInset = showsWindowTabs ? windowTabGroupShellBottomInset() : 0
            let contentPoint = point + CGPoint(x: shellHorizontalInset, y: tabBarHeight + shellTopInset)
            let contentWidth = max(width - shellHorizontalInset * 2, 0)
            let contentHeight = max(height - tabBarHeight - shellTopInset - shellBottomInset, 0)
            let contentVirtual = Rect(
                topLeftX: virtual.topLeftX + shellHorizontalInset,
                topLeftY: virtual.topLeftY + tabBarHeight + shellTopInset,
                width: max(virtual.width - shellHorizontalInset * 2, 0),
                height: max(virtual.height - tabBarHeight - shellTopInset - shellBottomInset, 0),
            )
            guard let activeChild = mostRecentChild else { return }
            // Switch tabs by placing the newly active child first, then parking the old visible tabs.
            try await activeChild.layoutRecursive(
                contentPoint,
                width: contentWidth,
                height: contentHeight,
                virtual: contentVirtual,
                context,
            )
            for child in children where child != activeChild && child.parent === self {
                try await child.hideTabbedWindows(context.workspace)
            }
            return
        }

        guard let mruIndex: Int = mostRecentChild?.ownIndex else { return }
        for (index, child) in children.enumerated() {
            guard child.parent === self else { continue } // left while a sibling was laid out
            let extent = orientation == .h ? width : height
            let padding = min(tabGroupPadding, max(extent - 1, 0) / 2)
            let (lPadding, rPadding): (CGFloat, CGFloat) = switch index {
                case 0 where children.count == 1: (0, 0)
                case 0:                           (0, padding)
                case children.indices.last:       (padding, 0)
                case mruIndex - 1:                (0, 2 * padding)
                case mruIndex + 1:                (2 * padding, 0)
                default:                          (padding, padding)
            }
            switch orientation {
                case .h:
                    try await child.layoutRecursive(
                        point + CGPoint(x: lPadding, y: 0),
                        width: width - rPadding - lPadding,
                        height: height,
                        virtual: virtual,
                        context,
                    )
                case .v:
                    try await child.layoutRecursive(
                        point + CGPoint(x: 0, y: lPadding),
                        width: width,
                        height: height - lPadding - rPadding,
                        virtual: virtual,
                        context,
                    )
            }
        }
    }
}

@MainActor
func fitLayoutSizes(_ requested: [CGFloat], minimums: [CGFloat], total: CGFloat) -> [CGFloat] {
    TileLayoutGeometry.fit(requested, minimums: minimums, total: total)
}

@MainActor
extension TreeNode {
    func minimumLayoutExtent(along axis: Orientation, gaps: ResolvedGaps? = nil, rect: Rect? = nil, snapshotCache: MinimumSnapshotCache? = nil) -> CGFloat {
        let gaps = gaps ?? ResolvedGaps(gaps: config.gaps, monitor: nodeMonitor ?? mainMonitor)
        switch nodeCases {
            case .window(let window):
                let minimum = window.minimumLayoutSize
                return axis == .h ? minimum.width : minimum.height
            case .tilingContainer(let container):
                let rect = rect ?? container.lastAppliedLayoutPhysicalRect ?? container.nodeMonitor?.visibleRectPaddedByOuterGaps
                if container.layout == .dwindle {
                    if let rect {
                        return container.dwindleMinimumExtent(along: axis, rect: rect, gaps: gaps, snapshotCache: snapshotCache)
                    }
                    // No area to measure a dwindle split in: fall back to the
                    // generic tile-like reduction over the children's minimums.
                    let minimums = container.children.map { $0.minimumLayoutExtent(along: axis, gaps: gaps, rect: rect, snapshotCache: snapshotCache) }
                    guard !minimums.isEmpty else { return 0 }
                    return container.orientation == axis
                        ? minimums.reduce(0, +) + CGFloat(gaps.inner.get(axis).toDouble()) * CGFloat(minimums.count - 1)
                        : minimums.max() ?? 0
                }
                // One shared snapshot reducing over the subtree, the same
                // core Dwindle placement measures with: nested dwindle
                // children are measured in their share's area, as placed.
                let snapshotRect = rect.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) } ?? .zero
                return makeLayoutMinimumSnapshot(self, cache: snapshotCache).extent(horizontal: axis == .h, in: snapshotRect,
                    gap: CGSize(width: CGFloat(gaps.inner.horizontal.toDouble()), height: CGFloat(gaps.inner.vertical.toDouble())))
            default: return 0
        }
    }
}

extension TreeNode {
    @MainActor
    fileprivate func hideTabbedWindows(_ workspace: Workspace) async throws {
        switch nodeCases {
            case .window(let window):
                try await window.parkHiddenLayoutWindow()
            case .tilingContainer(let container):
                for child in container.children where child.parent === container {
                    try await child.hideTabbedWindows(workspace)
                }
            case .workspace, .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return
        }
    }

    /// `targetNode` may be a window or a container; TreeNode equality is identity.
    @MainActor
    fileprivate func hideAllWindowsExcept(_ targetNode: TreeNode) async throws {
        if self === targetNode { return }
        switch nodeCases {
            case .window(let window):
                try await window.parkHiddenLayoutWindow()
            case .tilingContainer(let container):
                for child in container.children where child.parent === container {
                    try await child.hideAllWindowsExcept(targetNode)
                }
            case .workspace(let workspace):
                for child in workspace.children {
                    try await child.hideAllWindowsExcept(targetNode)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return
        }
    }
}

extension Window {
    @MainActor
    fileprivate func parkHiddenLayoutWindow() async throws {
        guard WindowPresentation(self).followsWorkspaceLayout, !isDialogOrModal else { return }
        lastAppliedLayoutPhysicalRect = nil
        lastAppliedLayoutVirtualRect = nil
        if let macWindow = self as? MacWindow, let monitor = macWindow.nodeMonitor {
            let corner = optimalWorkspaceHideCorner(for: monitor.rect, displays: monitors.map(\.rect))
            try await skippingUnansweredApp { try await macWindow.hideInCorner(corner) }
        }
    }
}
