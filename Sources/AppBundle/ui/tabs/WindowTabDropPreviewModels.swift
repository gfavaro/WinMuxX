import CoreGraphics

struct WindowDropIntentOverlayModel: Equatable {
    let targetFrame: Rect
    let activeZone: WindowDropZone?
    let cornerRadius: CGFloat?
    /// Zones a drop cannot use, marked as such; over one of them, why.
    var unavailableZones: [WindowDropZone] = []
    var unavailableReason: String? = nil
    /// The destination's true landing rect (previewRect), so the ghost is
    /// exact-fit instead of an approximated zone fraction.
    var landingFrame: Rect? = nil
    /// Pointer settled in the active zone: the ghost takes its locked emphasis.
    var isSettled = false

    static func == (lhs: WindowDropIntentOverlayModel, rhs: WindowDropIntentOverlayModel) -> Bool {
        lhs.targetFrame.topLeftX == rhs.targetFrame.topLeftX &&
            lhs.targetFrame.topLeftY == rhs.targetFrame.topLeftY &&
            lhs.targetFrame.width == rhs.targetFrame.width &&
            lhs.targetFrame.height == rhs.targetFrame.height &&
            lhs.activeZone == rhs.activeZone &&
            lhs.unavailableZones == rhs.unavailableZones &&
            lhs.unavailableReason == rhs.unavailableReason &&
            lhs.landingFrame == rhs.landingFrame &&
            lhs.isSettled == rhs.isSettled &&
            lhs.cornerRadius == rhs.cornerRadius
    }
}

enum WindowTabDropPreviewStyle: Equatable {
    case tabInsert
    case detach
    case stackSplit
    case swap
    case workspaceMove
    case sidebarWorkspaceMove
}

enum WindowTabDropPreviewGeometry: Equatable {
    case rounded
    case tabStrip
    case splitLeft
    case splitRight
    case splitAbove
    case splitBelow
}
