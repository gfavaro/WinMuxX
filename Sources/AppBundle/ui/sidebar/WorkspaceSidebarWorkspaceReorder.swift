import Foundation
import QuartzCore

@MainActor
private var workspaceSidebarReorderVelocitySamples: [String: (translation: CGSize, time: CFTimeInterval)] = [:]

/// Where a dragged workspace header would land: just above or below `targetWorkspaceName`.
struct WorkspaceSidebarReorderPreview: Equatable {
    let workspaceName: String
    let targetWorkspaceName: String
    let placeAfter: Bool
    /// Pointer translation since the drag began, so the source card can be
    /// carried under the pointer instead of merely highlighting a destination.
    var translation: CGSize = .zero
}

/// The active workspace reorder drag, including drags that have not crossed
/// into a valid landing slot yet.
struct WorkspaceSidebarReorderDragState: Equatable {
    let workspaceName: String
    var translation: CGSize = .zero
    /// Smoothed pointer velocity (pt/s) for tilt; 0 at rest.
    var velocity: CGVector = .zero
}

/// Tilt for the carried card: leans into vertical travel, capped so it reads
/// as weight rather than falling over. `velocityY` is pt/s.
func workspaceSidebarReorderTiltDegrees(velocityY: CGFloat) -> Double {
    let degrees = velocityY * 0.006
    return Double(min(7, max(-7, degrees)))
}

/// Per-card animation delay for slide-aside: cards nearest the landing slot
/// move first, the wave ripples outward. `distance` is in card slots.
func workspaceSidebarReorderNeighborDelay(distance: Int) -> Double {
    Double(max(0, distance)) * 0.018
}


/// Vertical displacement for the card at `index` while a reorder preview is
/// active, Spaceman-style: cards between the source and the landing slot
/// slide one source-card height toward the vacated spot, opening a gap
/// exactly at the landing point. `slotHeight` is the dragged card's measured
/// height plus the list spacing. Returns 0 outside the moving range.
func workspaceSidebarReorderNeighborOffset(
    cardIndex: Int,
    sourceIndex: Int,
    landingIndex: Int,
    slotHeight: CGFloat,
) -> CGFloat {
    guard slotHeight > 0, sourceIndex != landingIndex else { return 0 }
    if landingIndex > sourceIndex {
        // Dragging down: cards after the source up to the landing slot move up.
        return cardIndex > sourceIndex && cardIndex < landingIndex ? -slotHeight : 0
    }
    // Dragging up: cards from the landing slot to just before the source move down.
    return cardIndex >= landingIndex && cardIndex < sourceIndex ? slotHeight : 0
}

/// How far past a card's center the pointer must travel before the landing
/// slot switches sides. Without this deadband, hovering near a boundary
/// flips the preview back and forth and the neighboring cards bounce.
let workspaceSidebarReorderHysteresis: CGFloat = 6

func workspaceSidebarReorderPlaceAfter(
    pointerY: CGFloat,
    targetCenterY: CGFloat,
    previous: WorkspaceSidebarReorderPreview?
) -> Bool {
    if let previous, abs(pointerY - targetCenterY) < workspaceSidebarReorderHysteresis {
        return previous.placeAfter
    }
    return pointerY >= targetCenterY
}

extension WorkspaceSidebarWorkspaceSection {
    /// The workspace currently being carried by a reorder drag, if it is this row.
    var reorderDragTranslation: CGSize? {
        guard reorderDrag?.workspaceName == workspace.name || reorderPreview?.workspaceName == workspace.name else { return nil }
        return reorderDrag?.translation ?? reorderPreview?.translation
    }
    var isReorderDragSource: Bool { reorderDragTranslation != nil }
    var reorderDragVelocityY: CGFloat {
        guard reorderDrag?.workspaceName == workspace.name || reorderPreview?.workspaceName == workspace.name else { return 0 }
        return reorderDrag?.velocity.dy ?? 0
    }
}

/// The landing spot for `workspaceName` dragged to `pointer`, or nil when the pointer isn't
/// over another workspace of the same project. A spot that leaves the order unchanged is nil too.
@MainActor
func workspaceSidebarReorderPreview(
    _ workspaceName: String,
    pointer: CGPoint,
    previousPreview: WorkspaceSidebarReorderPreview? = nil
) -> WorkspaceSidebarReorderPreview? {
    guard case .workspace(let targetName)? = workspaceSidebarDropTarget(at: pointer)?.kind,
          targetName != workspaceName,
          let source = Workspace.existing(byName: workspaceName),
          let target = Workspace.existing(byName: targetName),
          target.projectId == source.projectId,
          !source.isConfiguredPersistent, !target.isConfiguredPersistent,
          let rect = workspaceSidebarDropTarget(at: pointer)?.rect
    else { return nil }
    let placeAfter = workspaceSidebarReorderPlaceAfter(
        pointerY: pointer.y,
        targetCenterY: rect.center.y,
        previous: previousPreview?.targetWorkspaceName == targetName ? previousPreview : nil,
    )
    let shown = userFacingWorkspaces(orderedWorkspaces(in: source.projectId), focusedWorkspace: focus.workspace)
    guard let sourceIndex = shown.firstIndex(of: source), let targetIndex = shown.firstIndex(of: target) else { return nil }
    let landingIndex = placeAfter ? targetIndex + 1 : targetIndex
    if landingIndex == sourceIndex || landingIndex == sourceIndex + 1 { return nil }
    return WorkspaceSidebarReorderPreview(workspaceName: workspaceName, targetWorkspaceName: targetName, placeAfter: placeAfter)
}

@MainActor
func updateSidebarWorkspaceReorder(_ workspaceName: String, pointer: CGPoint, translation: CGSize = .zero) {
    let previous = TrayMenuModel.shared.workspaceSidebarReorderDrag
    let velocity: CGVector
    let now = CACurrentMediaTime()
    if let previous, previous.workspaceName == workspaceName, let last = workspaceSidebarReorderVelocitySamples[workspaceName] {
        let dt = max(now - last.time, 1.0 / 240)
        let raw = CGVector(
            dx: (translation.width - last.translation.width) / CGFloat(dt),
            dy: (translation.height - last.translation.height) / CGFloat(dt),
        )
        // Low-pass: keep tilt smooth, ignore single-frame spikes.
        let smoothed = CGVector(
            dx: previous.velocity.dx * 0.7 + raw.dx * 0.3,
            dy: previous.velocity.dy * 0.7 + raw.dy * 0.3,
        )
        velocity = smoothed
    } else {
        velocity = .zero
    }
    workspaceSidebarReorderVelocitySamples[workspaceName] = (translation: translation, time: now)
    TrayMenuModel.shared.workspaceSidebarReorderDrag = WorkspaceSidebarReorderDragState(
        workspaceName: workspaceName,
        translation: translation,
        velocity: velocity,
    )
    var preview = workspaceSidebarReorderPreview(
        workspaceName,
        pointer: pointer,
        previousPreview: TrayMenuModel.shared.workspaceSidebarReorderPreview,
    )
    preview?.translation = translation
    if TrayMenuModel.shared.workspaceSidebarReorderPreview != preview {
        TrayMenuModel.shared.workspaceSidebarReorderPreview = preview
    }
}

@MainActor
func finishSidebarWorkspaceReorder(_ workspaceName: String, pointer: CGPoint) {
    // Prefer the settled preview: at release the pointer may sit in the
    // vacated gap (no card under it) even though a landing slot was shown.
    let preview = workspaceSidebarReorderPreview(
        workspaceName,
        pointer: pointer,
        previousPreview: TrayMenuModel.shared.workspaceSidebarReorderPreview,
    ) ?? TrayMenuModel.shared.workspaceSidebarReorderPreview
    TrayMenuModel.shared.workspaceSidebarReorderDrag = nil
    TrayMenuModel.shared.workspaceSidebarReorderPreview = nil
    workspaceSidebarReorderVelocitySamples[workspaceName] = nil
    guard let preview, let source = Workspace.existing(byName: preview.workspaceName),
          let target = Workspace.existing(byName: preview.targetWorkspaceName)
    else {
        // Say why the drop was refused instead of silently snapping back.
        if case .workspace(let targetName)? = workspaceSidebarDropTarget(at: pointer)?.kind,
           targetName != workspaceName,
           let source = Workspace.existing(byName: workspaceName),
           let target = Workspace.existing(byName: targetName) {
            if source.projectId != target.projectId {
                NoticePanel.shared.show(title: "Different project", body: "Workspaces stay in their project.", seconds: 2.5)
            } else if source.isConfiguredPersistent || target.isConfiguredPersistent {
                NoticePanel.shared.show(title: "Fixed slots", body: "Numbered workspaces keep their slots and cannot be reordered.", seconds: 2.5)
            }
        }
        return
    }
    let shown = userFacingWorkspaces(orderedWorkspaces(in: source.projectId), focusedWorkspace: focus.workspace)
    guard let targetIndex = shown.firstIndex(of: target) else { return }
    let before = preview.placeAfter ? shown.dropFirst(targetIndex + 1).first : target
    if moveWorkspaceInOrder(source, before: before) {
        scheduleRefreshSession(.menuBarButton)
    }
}
