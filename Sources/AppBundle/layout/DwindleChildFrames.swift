import AppKit
import Common

extension TilingContainer {
    @MainActor
    func dwindleMinimumExtent(along axis: Orientation, rect: Rect, gaps: ResolvedGaps) -> CGFloat {
        let snapshots = children.map(makeLayoutMinimumSnapshot)
        let settings = DwindleMinimumSettings(orientationHorizontal: dwindleOrientation.map { $0 == .h }, shares: dwindleChildShares)
        let node = LayoutMinimumSnapshot.container(layout: .dwindle, horizontal: orientation == .h,
            children: snapshots, dwindle: settings, tabChrome: .zero)
        let extent = node.extent(horizontal: axis == .h,
            in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height),
            gap: CGSize(width: CGFloat(gaps.inner.horizontal.toDouble()), height: CGFloat(gaps.inner.vertical.toDouble())))
        return extent
    }

    @MainActor
    func dwindleChildFrames(in rect: Rect, gaps: ResolvedGaps, ratioAt: ((Int) -> CGFloat)? = nil, enforceMinimums: Bool = true) -> [Rect] {
        let children = children
        var shares = dwindleChildShares
        if let ratioAt, shares.count > 1 {
            var explicit = shares
            for index in 0..<(explicit.count - 1) {
                let ratio = ratioAt(index)
                if ratio != dwindleSplitRatio(at: index) {
                    let total = explicit[index] + explicit[index + 1]
                    explicit[index] = total * ratio
                    explicit[index + 1] = total - explicit[index]
                }
            }
            shares = explicit
        }
        let input = DwindleLayoutInput(origin: rect.topLeftCorner, size: rect.size,
            horizontalGap: CGFloat(gaps.inner.horizontal.toDouble()), verticalGap: CGFloat(gaps.inner.vertical.toDouble()),
            children: children.map(makeLayoutMinimumSnapshot),
            orientationHorizontal: dwindleOrientation.map { $0 == .h }, shares: shares,
            enforceMinimums: enforceMinimums)
        return DwindleLayoutGeometry.calculate(input).map { Rect(topLeftX: $0.minX, topLeftY: $0.minY, width: $0.width, height: $0.height) }
    }
}

@MainActor
func makeLayoutMinimumSnapshot(_ node: TreeNode) -> LayoutMinimumSnapshot {
    switch node.nodeCases {
    case .window(let window): return .window(window.minimumLayoutSize)
    case .tilingContainer(let container):
        let children = container.children
        let chrome = container.layout == .tabGroup && container.showsWindowTabs
            ? windowTabGroupChromeSize(headerHeight: resolvedWindowTabReservedHeight()) : .zero
        let dwindle = container.layout == .dwindle
            ? DwindleMinimumSettings(orientationHorizontal: container.dwindleOrientation.map { $0 == .h },
                shares: container.dwindleChildShares)
            : nil
        return .container(layout: container.layout, horizontal: container.orientation == .h,
            children: children.map(makeLayoutMinimumSnapshot), dwindle: dwindle,
            tabChrome: chrome)
    default: return .window(.zero)
    }
}

extension TilingContainer {
    @MainActor var dwindleChildShares: [CGFloat] {
        dwindleShares(count: children.count)
    }

    /// The one layout-to-child-frames dispatch for split layouts: Dwindle splits come from
    /// `dwindleChildFrames`, Tiles/Master from `tileChildFrames` (physical or virtual rects).
    /// Tab groups have no split frames — every child gets the full rect — and Master can ask
    /// for the same treatment (`fullRectForMasterAndTabGroup`) for conversions that walk into
    /// containers by their whole area. `virtualFrame` carries the tile virtual rect (the
    /// frame itself for Dwindle/tab groups) so the AX layout walk consumes the same dispatch
    /// while still recomputing each container's frames between awaits.
    @MainActor
    func splitChildFrames(in rect: Rect, gaps: ResolvedGaps, physical: Bool = true,
                          asLayout: Layout? = nil,
                          fullRectForMasterAndTabGroup: Bool = false,
                          weightAt: ((TreeNode) -> CGFloat)? = nil,
                          dwindleRatioAt: ((Int) -> CGFloat)? = nil,
                          enforceMinimums: Bool = true) -> [(node: TreeNode, frame: Rect, virtualFrame: Rect, weight: CGFloat?)] {
        func tileFrames() -> [(node: TreeNode, frame: Rect, virtualFrame: Rect, weight: CGFloat?)] {
            zip(children, tileChildFrames(in: rect, gaps: gaps, weightAt: weightAt)).map { child, frame in
                (node: child, frame: physical ? frame.physical : frame.virtual, virtualFrame: frame.virtual, weight: frame.weight)
            }
        }
        func rectEach() -> [(node: TreeNode, frame: Rect, virtualFrame: Rect, weight: CGFloat?)] {
            children.map { (node: $0, frame: rect, virtualFrame: rect, weight: nil) }
        }
        switch asLayout ?? layout {
        case .dwindle:
            return zip(children, dwindleChildFrames(in: rect, gaps: gaps, ratioAt: dwindleRatioAt,
                                                    enforceMinimums: enforceMinimums)).map {
                (node: $0.0, frame: $0.1, virtualFrame: $0.1, weight: nil)
            }
        case .tiles:
            return tileFrames()
        case .master:
            return fullRectForMasterAndTabGroup ? rectEach() : tileFrames()
        case .tabGroup:
            return rectEach()
        }
    }
}
