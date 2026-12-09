import AppKit
import Common

@MainActor
func unbindAndGetBindingDataForNewWindow(_ windowId: UInt32, _ macApp: any WindowApplication, _ workspace: Workspace, window: Window?,
                                          newlyOpened: Bool = false) async throws -> BindingData {
    let parent = window?.parent
    let windowLevel = getWindowLevel(for: windowId)
    let type: AxUiElementWindowType
    if runtime.events.isRecording, let app = macApp as? MacApp {
        let (classified, fallback) = try await app.classificationWithFallback(windowId, windowLevel)
        type = classified
        let details = (try? await app.classificationDiagnostics(windowId)) ?? "unavailable"
        runtime.events.record(.windowClassification, source: .model, generation: 0, windowID: windowId,
                              workspaceID: workspace.id, reason: "\(type.rawValue):fallback=\(fallback),pid=\(macApp.pid),normalLevel=\(windowLevel == .normalWindow),\(details)")
    } else {
        type = try await macApp.getAxUiElementWindowType(windowId, windowLevel)
    }
    try checkCancellation()
    if let window {
        guard window.parent === parent, Window.get(byId: windowId) === window else { throw CancellationError() }
    }
    return bindingDataForNewWindow(type: type, workspace: workspace, window: window,
        newlyOpenedBundleId: newlyOpened ? .some(macApp.rawAppBundleId) : nil)
}

@MainActor
/// `newlyOpenedBundleId` is set only for a window that just opened (its app's bundle ID, which
/// may itself be nil). Explicit moves and tiling commands leave it nil and are never redirected.
func bindingDataForNewWindow(type: AxUiElementWindowType, workspace: Workspace, window: Window?,
                             newlyOpenedBundleId: String?? = nil) -> BindingData {
    window?.axClassification = type
    return switch type {
        case .popup: BindingData(parent: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        case .dialog, .modalDialog: BindingData(parent: workspace, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        case .window: bindingDataForNewRegularWindow(workspace, window: window, newlyOpenedBundleId: newlyOpenedBundleId)
    }
}

@MainActor
func bindingDataForNewRegularWindow(_ workspace: Workspace, window: Window?, newlyOpenedBundleId: String?? = nil) -> BindingData {
    guard config.automaticallyTileNewWindows else {
        window?.unbindFromParent()
        return BindingData(parent: workspace, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }
    return bindingDataForNewTilingWindow(workspace, window: window, newlyOpenedBundleId: newlyOpenedBundleId)
}

@MainActor
func bindingDataForNewTilingWindow(_ workspace: Workspace, window: Window?, newlyOpenedBundleId: String?? = nil) -> BindingData {
    window?.unbindFromParent()
    if let tabGroupBinding = autoAddNewWindowToFocusedTabGroupBinding(workspace) {
        return tabGroupBinding
    }
    // A Scrolling strip is never full: a new window is a new column right of the focused one.
    if workspace.arrangement == .scrolling {
        if let focused = focus.windowOrNil, focused.nodeWorkspace === workspace,
           let column = workspace.scrollingColumn(of: focused), let parent = column.parent as? TilingContainer,
           parent.layout != .tabGroup, let index = parent.children.firstIndex(where: { $0 === column }) {
            return BindingData(parent: parent, adaptiveWeight: WEIGHT_AUTO, index: index + 1)
        }
        let root = ensureRootSupportsColumns(workspace)
        return BindingData(parent: root, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }
    if workspace.arrangement == .master {
        if let newBundleId = newlyOpenedBundleId,
           let joined = masterTabGroupBindingInsteadOfCrowdingStack(workspace: workspace, newBundleId: newBundleId) {
            return joined
        }
        let root = workspace.arrangementGroupParent !== workspace.rootTilingContainer
            ? workspace.arrangementGroupParent : ensureRootSupportsColumns(workspace)
        let focused = focus.windowOrNil?.topLevelWorkspaceGroup
        let index = focused.flatMap { root.children.firstIndex(of: $0) }.map { $0 + 1 } ?? root.children.count
        return BindingData(parent: root, adaptiveWeight: WEIGHT_AUTO, index: index)
    }
    guard let mruWindow = workspace.mostRecentWindowRecursive,
          let tilingParent = mruWindow.parent as? TilingContainer
    else {
        return BindingData(parent: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }
    if workspace.rootTilingContainer.layout == .dwindle {
        workspace.materializeDwindleTree()
        if workspace.arrangement == .dwindle, let newBundleId = newlyOpenedBundleId,
           let joined = tabGroupBindingInsteadOfSqueezing(workspace: workspace, anchorWindow: mruWindow, newBundleId: newBundleId) {
            return joined
        }
        return bindingDataBySplittingDwindleAnchor(workspace: workspace, focusedWindow: mruWindow)
    }
    if tilingParent.layout == .tabGroup {
        return bindingDataAfterTabGroup(workspace: workspace, tabGroup: tilingParent)
    }
    if workspace.arrangement == .dwindle, tilingParent.layout == .tiles, let newBundleId = newlyOpenedBundleId,
       let rect = tilingParent.lastAppliedLayoutPhysicalRect,
       let joined = tabGroupBindingInsteadOfCrowdingRow(tilingParent.children, rect: rect, along: tilingParent.orientation,
           workspace: workspace, anchorWindow: mruWindow, newBundleId: newBundleId) {
        return joined
    }
    return BindingData(parent: tilingParent, adaptiveWeight: WEIGHT_AUTO, index: mruWindow.ownIndex.orDie() + 1)
}

@MainActor
private func bindingDataBySplittingDwindleAnchor(workspace: Workspace, focusedWindow: Window) -> BindingData {
    var anchor: TreeNode = focusedWindow
    while let parent = anchor.parent as? TilingContainer, parent.layout == .tabGroup {
        anchor = parent
    }
    // Windows found together, as at startup, arrive before any is laid out: the anchor's area then
    // comes from the tree, not from the whole display, so they spiral instead of forming a row.
    let splitRect = anchor.lastAppliedLayoutPhysicalRect ?? anchor.lastAppliedLayoutVirtualRect
        ?? dwindleGeometry(in: workspace)[ObjectIdentifier(anchor)] ?? workspace.workspaceMonitor.visibleRectPaddedByOuterGaps
    let orientation: Orientation = splitRect.width >= splitRect.height ? .h : .v
    let parent = anchor.parent as? TilingContainer
    if let parent, parent.layout == .dwindle,
       parent.navigationOrientation == orientation || parent.children.count == 1 {
        if parent.children.count == 1 { parent.dwindleOrientation = orientation }
        return BindingData(parent: parent, adaptiveWeight: WEIGHT_AUTO, index: anchor.ownIndex.orDie() + 1)
    }
    if let parent, parent.layout == .tiles, parent.orientation == orientation {
        return BindingData(parent: parent, adaptiveWeight: WEIGHT_AUTO, index: anchor.ownIndex.orDie() + 1)
    }
    let siblingRatios = parent?.dwindleChildRatios
    let previousBinding = anchor.unbindFromParent()
    let split = TilingContainer(
        parent: previousBinding.parent,
        adaptiveWeight: previousBinding.adaptiveWeight,
        orientation,
        .dwindle,
        index: previousBinding.index,
    )
    if let siblingRatios { parent?.dwindleChildRatios = siblingRatios }
    split.dwindleOrientation = orientation
    split.dwindleChildRatios = []
    anchor.bind(to: split, adaptiveWeight: 1, index: 0)
    return BindingData(parent: split, adaptiveWeight: 1, index: 1)
}

@MainActor
private func autoAddNewWindowToFocusedTabGroupBinding(_ workspace: Workspace) -> BindingData? {
    guard config.autoAddNewWindowsToTabGroup,
          let focusedWindow = focus.windowOrNil,
          focusedWindow.nodeWorkspace == workspace,
          let tabGroup = focusedWindow.parent as? TilingContainer,
          tabGroup.layout == .tabGroup
    else { return nil }
    return BindingData(parent: tabGroup, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
}

@MainActor
private func bindingDataAfterTabGroup(workspace: Workspace, tabGroup: TilingContainer) -> BindingData {
    var insertionAnchor: TreeNode = tabGroup
    var insertionParent: NonLeafTreeNodeObject = tabGroup.parent.orDie()
    while let parent = insertionParent as? TilingContainer, parent.layout == .tabGroup {
        insertionAnchor = parent
        insertionParent = parent.parent.orDie()
    }
    switch insertionParent.cases {
        case .tilingContainer(let parent):
            return BindingData(parent: parent, adaptiveWeight: WEIGHT_AUTO, index: insertionAnchor.ownIndex.orDie() + 1)
        case .workspace:
            if workspace.rootTilingContainer === insertionAnchor {
                workspace.wrapRootTilingContainer(orientation: tabGroup.orientation.opposite)
            }
            return BindingData(parent: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
             .macosHiddenAppsWindowsContainer, .macosPopupWindowsContainer:
            die("Impossible insertion parent for tiling window")
    }
}

/// Whether halving a tile of `size` along its longer side, as Dwindle does for a new window,
/// leaves a half smaller than one of these minimum extents along that side.
func newWindowSplitWouldSqueeze(tile size: CGSize, gap: CGSize, minimumExtents: [CGFloat]) -> Bool {
    let horizontal = size.width >= size.height
    return newWindowRowWouldSqueeze(extent: horizontal ? size.width : size.height,
        gap: horizontal ? gap.width : gap.height, tiles: 1, minimumExtents: minimumExtents)
}

/// Whether sharing `extent` equally among `tiles` tiles and one more, as a Master stack or a row
/// of tiles does for a new window, leaves a tile smaller than one of these minimum extents.
func newWindowRowWouldSqueeze(extent: CGFloat, gap: CGFloat, tiles: Int, minimumExtents: [CGFloat]) -> Bool {
    let share = (extent - gap * CGFloat(tiles)) / CGFloat(tiles + 1)
    return minimumExtents.contains { $0 > share }
}

/// A new window joins the tab group of the window in use instead of adding a stack row smaller
/// than an app's learned minimum size. A lone main window has no stack to crowd yet.
@MainActor
private func masterTabGroupBindingInsteadOfCrowdingStack(workspace: Workspace, newBundleId: String?) -> BindingData? {
    guard let anchorWindow = workspace.mostRecentWindowRecursive, anchorWindow.parent is TilingContainer else { return nil }
    let gaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitor)
    // The first frame is the main window; the rest are the stack.
    let stack = workspace.arrangementGroupFrames(in: workspaceTilingRect(workspace), gaps: gaps).dropFirst()
    guard let first = stack.first?.physical, let last = stack.last?.physical else { return nil }
    let rect = Rect(topLeftX: first.minX, topLeftY: first.minY, width: last.maxX - first.minX, height: last.maxY - first.minY)
    return tabGroupBindingInsteadOfCrowdingRow(stack.map(\.node), rect: rect, along: config.master.side.orientation.opposite,
        workspace: workspace, anchorWindow: anchorWindow, newBundleId: newBundleId)
}

/// Rows weight their tiles unevenly after resizing; an equal share is close enough to tell a
/// row with room from a full one.
@MainActor
private func tabGroupBindingInsteadOfCrowdingRow(_ tiles: [TreeNode], rect: Rect, along axis: Orientation,
                                                 workspace: Workspace, anchorWindow: Window, newBundleId: String?) -> BindingData? {
    let gaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitor)
    let newMinimum = PersistedAppMinimums.shared.size(for: newBundleId).map { axis == .h ? $0.width : $0.height } ?? 0
    let minimums = tiles.map { $0.minimumLayoutExtent(along: axis, gaps: gaps, rect: rect) } + [newMinimum]
    guard newWindowRowWouldSqueeze(extent: rect.getDimension(axis), gap: CGFloat(gaps.inner.get(axis)),
        tiles: tiles.count, minimumExtents: minimums) else { return nil }
    return bindingDataJoiningTabGroup(of: anchorWindow)
}

/// A new window joins the tile's tab group, starting one when needed, instead of splitting a
/// tile into halves smaller than either app's learned minimum size.
@MainActor
private func tabGroupBindingInsteadOfSqueezing(workspace: Workspace, anchorWindow: Window, newBundleId: String?) -> BindingData? {
    var anchor: TreeNode = anchorWindow
    while let parent = anchor.parent as? TilingContainer, parent.layout == .tabGroup { anchor = parent }
    guard let splitRect = anchor.lastAppliedLayoutPhysicalRect ?? anchor.lastAppliedLayoutVirtualRect else { return nil }
    let gaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitor)
    let gap = CGSize(width: CGFloat(gaps.inner.horizontal.toDouble()), height: CGFloat(gaps.inner.vertical.toDouble()))
    let horizontal = splitRect.width >= splitRect.height
    // The tile's whole minimum: every tab of a group, not only the one in front, plus its chrome.
    let tileMinimum = anchor.minimumLayoutExtent(along: horizontal ? .h : .v, gaps: gaps, rect: splitRect)
    let newMinimum = PersistedAppMinimums.shared.size(for: newBundleId).map { horizontal ? $0.width : $0.height } ?? 0
    guard newWindowSplitWouldSqueeze(tile: CGSize(width: splitRect.width, height: splitRect.height), gap: gap,
        minimumExtents: [tileMinimum, newMinimum]) else { return nil }
    return bindingDataJoiningTabGroup(of: anchorWindow)
}

/// Joins the window's tab group, starting one around it when needed, and keeps the surrounding
/// split exactly as it was, as splitting an anchor does.
@MainActor
private func bindingDataJoiningTabGroup(of anchorWindow: Window) -> BindingData {
    if let group = anchorWindow.parent as? TilingContainer, group.layout == .tabGroup {
        return BindingData(parent: group, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }
    let parent = anchorWindow.parent as? TilingContainer
    let siblingRatios = parent?.dwindleChildRatios
    let binding = anchorWindow.unbindFromParent()
    let group = TilingContainer(parent: binding.parent, adaptiveWeight: binding.adaptiveWeight,
        (binding.parent as? TilingContainer)?.orientation.opposite ?? .h, .tabGroup, index: binding.index)
    if let siblingRatios { parent?.dwindleChildRatios = siblingRatios }
    anchorWindow.bind(to: group, adaptiveWeight: WEIGHT_AUTO, index: 0)
    return BindingData(parent: group, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
}
