import Foundation
import QuartzCore
import SwiftUI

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

    /// Equality ignores `translation`: the landing slot is the identity.
    /// Including the pointer position made every mouse move look like a new
    /// preview, re-firing neighbor animations mid-drag.
    static func == (lhs: WorkspaceSidebarReorderPreview, rhs: WorkspaceSidebarReorderPreview) -> Bool {
        lhs.workspaceName == rhs.workspaceName
            && lhs.targetWorkspaceName == rhs.targetWorkspaceName
            && lhs.placeAfter == rhs.placeAfter
    }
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
/// as weight rather than falling over. `velocityY` is pt/s. Velocities below
/// the deadband produce no tilt, so slow precise positioning stays level.
func workspaceSidebarReorderTiltDegrees(velocityY: CGFloat) -> Double {
    let deadband: CGFloat = 30
    let magnitude = max(0, abs(velocityY) - deadband) * 0.004
    let capped = min(3.0, magnitude)
    return Double(velocityY < 0 ? -capped : capped)
}

/// Per-card animation delay for slide-aside. Kept intentionally tiny: a
/// strong ripple makes distant cards lag behind the landing slot. The
/// neighbor spring itself carries the smoothness; this only separates
/// adjacent cards by a hair. `distance` is in card slots.
func workspaceSidebarReorderNeighborDelay(distance: Int) -> Double {
    Double(max(0, distance)) * 0.004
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
let workspaceSidebarReorderHysteresis: CGFloat = 5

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
    /// Release glide: while dragging, track the latest landing-adjusted
    /// residual; when the drag state clears, seed that residual as the
    /// release offset (without animation) and glide it to zero over the
    /// settle spring, so the card travels the last stretch into its slot
    /// instead of cutting there. The residual already subtracts the slot
    /// delta, keeping the card continuous across the drop commit.
    func handleReorderDragTranslationChange(_ newValue: CGSize?) {
        if let newValue {
            lastReorderDragTranslation = newValue
            lastReorderReleaseResidual = reorderLandingResidual
            reorderReleaseTask?.cancel()
            reorderReleaseOffset = .zero
            return
        }
        guard lastReorderDragTranslation != .zero else { return }
        let remaining = lastReorderReleaseResidual
        lastReorderDragTranslation = .zero
        lastReorderReleaseResidual = .zero
        if reduceMotion {
            reorderReleaseOffset = .zero
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            reorderReleaseOffset = remaining
        }
        reorderReleaseTask?.cancel()
        // Long returns (cancelled drops from far away) take a plain ease-out;
        // short residuals take the critically damped settle. No bounce either way.
        let settle: Animation = abs(remaining.height) > 140 ? Animation.easeOut(duration: 0.18) : MotionToken.reorderSettle
        reorderReleaseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            withAnimation(settle) {
                reorderReleaseOffset = .zero
            }
        }
    }

    /// The workspace currently being carried by a reorder drag, if it is this row.
    var reorderDragTranslation: CGSize? {
        guard reorderDrag?.workspaceName == workspace.name || reorderPreview?.workspaceName == workspace.name else { return nil }
        return reorderDrag?.translation ?? reorderPreview?.translation
    }
    var isReorderDragSource: Bool { reorderDragTranslation != nil }
    /// Any workspace is being carried (this card may be a bystander).
    var isAnyReorderActive: Bool { reorderActive || reorderDrag != nil || reorderPreview != nil }
    var reorderDragVelocityY: CGFloat {
        guard reorderDrag?.workspaceName == workspace.name || reorderPreview?.workspaceName == workspace.name else { return 0 }
        return reorderDrag?.velocity.dy ?? 0
    }
}

/// Whether a pointer with no card under it still targets the slot after
/// the last card: inside the panel and past the last card's center
/// (hysteresis-aware). Pure decision core of the below-last fallback.
func workspaceSidebarReorderBelowLastPlaceAfter(
    pointerY: CGFloat,
    lastCenterY: CGFloat,
    previous: WorkspaceSidebarReorderPreview?,
    lastName: String,
) -> Bool {
    workspaceSidebarReorderPlaceAfter(
        pointerY: pointerY,
        targetCenterY: lastCenterY,
        previous: previous?.targetWorkspaceName == lastName ? previous : nil,
    )
}

/// The landing spot for `workspaceName` dragged to `pointer`, or nil when the pointer isn't
/// over another workspace of the same project. A spot that leaves the order unchanged is nil too.
/// Past the last card (still inside the panel) targets the end slot.
@MainActor
func workspaceSidebarReorderPreview(
    _ workspaceName: String,
    pointer: CGPoint,
    previousPreview: WorkspaceSidebarReorderPreview? = nil
) -> WorkspaceSidebarReorderPreview? {
    guard let source = Workspace.existing(byName: workspaceName) else { return nil }
    let shown = cachedShownWorkspaces(for: source)
    guard let sourceIndex = shown.firstIndex(of: source) else { return nil }
    if let preview = workspaceSidebarReorderCardPreview(
        workspaceName, pointer: pointer, previousPreview: previousPreview, source: source, shown: shown, sourceIndex: sourceIndex,
    ) {
        return preview
    }
    return workspaceSidebarReorderBelowLastPreview(
        pointer: pointer, previousPreview: previousPreview, source: source, shown: shown, sourceIndex: sourceIndex,
    )
}

/// The drag's workspace list, computed once per signature: preview runs per
/// pointer event, and re-deriving visibility (tree walks per workspace) at
/// mouse rate is pure overhead — order and focus cannot change mid-drag.
@MainActor
private var reorderShownCache: (signature: String, shown: [Workspace])?

@MainActor
private func cachedShownWorkspaces(for source: Workspace) -> [Workspace] {
    let ordered = orderedWorkspaces(in: source.projectId)
    let signature = source.projectId.rawValue + "|" + ordered.map(\.name).joined(separator: "|") + "|" + focus.workspace.name
    if let reorderShownCache, reorderShownCache.signature == signature {
        return reorderShownCache.shown
    }
    let shown = userFacingWorkspaces(ordered, focusedWorkspace: focus.workspace)
    reorderShownCache = (signature: signature, shown: shown)
    return shown
}

@MainActor
private func workspaceSidebarReorderCardPreview(
    _ workspaceName: String,
    pointer: CGPoint,
    previousPreview: WorkspaceSidebarReorderPreview?,
    source: Workspace,
    shown: [Workspace],
    sourceIndex: Int,
) -> WorkspaceSidebarReorderPreview? {
    guard case .workspace(let targetName)? = workspaceSidebarDropTarget(at: pointer)?.kind,
          targetName != workspaceName,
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
    guard let targetIndex = shown.firstIndex(of: target) else { return nil }
    let landingIndex = placeAfter ? targetIndex + 1 : targetIndex
    if landingIndex == sourceIndex || landingIndex == sourceIndex + 1 { return nil }
    return WorkspaceSidebarReorderPreview(workspaceName: workspaceName, targetWorkspaceName: targetName, placeAfter: placeAfter)
}

/// End-slot preview when the pointer is inside the panel but below every
/// card: dropping there lands after the last workspace (Finder-style),
/// instead of cancelling. No-op when the source is already last (or
/// second-last, which is also unchanged).
@MainActor
private func workspaceSidebarReorderBelowLastPreview(
    pointer: CGPoint,
    previousPreview: WorkspaceSidebarReorderPreview?,
    source: Workspace,
    shown: [Workspace],
    sourceIndex: Int,
) -> WorkspaceSidebarReorderPreview? {
    guard let last = shown.last, last.name != source.name, !source.isConfiguredPersistent,
          !last.isConfiguredPersistent,
          WorkspaceSidebarPanel.panel(containing: pointer) != nil,
          let rect = workspaceSidebarDropTargets.first(where: {
              if case .workspace(let name) = $0.kind { return name == last.name }
              return false
          })?.rect,
          workspaceSidebarReorderBelowLastPlaceAfter(
              pointerY: pointer.y, lastCenterY: rect.center.y, previous: previousPreview, lastName: last.name,
          )
    else { return nil }
    let landingIndex = shown.count
    if landingIndex == sourceIndex || landingIndex == sourceIndex + 1 { return nil }
    return WorkspaceSidebarReorderPreview(workspaceName: source.name, targetWorkspaceName: last.name, placeAfter: true)
}

/// Time-correct exponential smoothing for drag velocity (≈50ms time
/// constant). A fixed per-event blend made tilt depend on event rate; this
/// converges identically at 60Hz or 120Hz, and a long pause naturally
/// discards the stale velocity. Pure so the curve is testable.
func workspaceSidebarReorderSmoothedVelocity(previous: CGVector, raw: CGVector, deltaTime: Double) -> CGVector {
    guard deltaTime > 0 else { return raw }
    let alpha = 1 - exp(-deltaTime / 0.05)
    return CGVector(
        dx: previous.dx + (raw.dx - previous.dx) * alpha,
        dy: previous.dy + (raw.dy - previous.dy) * alpha,
    )
}

/// Offset still to travel after drop commit: the pointer translation minus
/// the layout shift the card gains by landing in its new slot. Gliding this
/// residual (not the full translation) keeps the card visually continuous
/// across the commit. Pure so the landing math is testable.
func workspaceSidebarReorderReleaseResidual(translation: CGSize, landingDeltaHeight: CGFloat) -> CGSize {
    CGSize(width: translation.width, height: translation.height - landingDeltaHeight)
}

/// Velocity decay while the pointer holds still (no drag events arrive to
/// recompute it): tilt must level out instead of freezing mid-lean.
func workspaceSidebarReorderDecayedVelocity(_ velocity: CGVector, elapsed: Double) -> CGVector {
    guard elapsed > 0 else { return velocity }
    let factor = exp(-elapsed / 0.12)
    return CGVector(dx: velocity.dx * factor, dy: velocity.dy * factor)
}

@MainActor
private var workspaceSidebarReorderTiltDecayTasks: [String: Task<Void, Never>] = [:]

/// Publishes decayed velocity on a 33ms cadence until the lean is gone or
/// the next drag event (which cancels and reschedules) takes over.
@MainActor
private func scheduleWorkspaceSidebarReorderTiltDecay(_ workspaceName: String) {
    workspaceSidebarReorderTiltDecayTasks[workspaceName]?.cancel()
    workspaceSidebarReorderTiltDecayTasks[workspaceName] = Task { @MainActor in
        var last = CACurrentMediaTime()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(33))
            guard !Task.isCancelled,
                  let drag = TrayMenuModel.shared.workspaceSidebarReorderDrag,
                  drag.workspaceName == workspaceName
            else { return }
            let now = CACurrentMediaTime()
            let decayed = workspaceSidebarReorderDecayedVelocity(drag.velocity, elapsed: now - last)
            last = now
            let settled = abs(decayed.dy) < 4 && abs(decayed.dx) < 4
            TrayMenuModel.shared.workspaceSidebarReorderDrag = WorkspaceSidebarReorderDragState(
                workspaceName: workspaceName,
                translation: drag.translation,
                velocity: settled ? .zero : decayed,
            )
            if settled { return }
        }
    }
}

/// Drag-event coalescing: high-rate mice deliver far more moved events than
/// the display can render, and computing preview + publishing state for
/// every one backlogs the main thread (carried card trailing ~90pt at
/// 250Hz synthetic rate). Intermediate events collapse to the latest;
/// the first event of a drag publishes immediately, and drop handling
/// recomputes preview from the release pointer, so nothing is lost.
@MainActor
private var reorderPublishLastAt: CFTimeInterval = 0
@MainActor
private var reorderPublishPending: (name: String, pointer: CGPoint, translation: CGSize)?
@MainActor
private var reorderPublishScheduled = false

@MainActor
func updateSidebarWorkspaceReorder(_ workspaceName: String, pointer: CGPoint, translation: CGSize = .zero) {
    let now = CACurrentMediaTime()
    let isNewDrag = TrayMenuModel.shared.workspaceSidebarReorderDrag?.workspaceName != workspaceName
    if !isNewDrag, now - reorderPublishLastAt < 1.0 / 240 {
        reorderPublishPending = (workspaceName, pointer, translation)
        if !reorderPublishScheduled {
            reorderPublishScheduled = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(5))
                reorderPublishScheduled = false
                guard let pending = reorderPublishPending else { return }
                reorderPublishPending = nil
                publishSidebarWorkspaceReorder(pending.name, pointer: pending.pointer, translation: pending.translation)
            }
        }
        return
    }
    reorderPublishPending = nil
    reorderPublishLastAt = now
    publishSidebarWorkspaceReorder(workspaceName, pointer: pointer, translation: translation)
}

/// Preview memo by 4pt pointer bucket: hit-testing and shown-list derivation
/// (even cached) dwarf the publish itself at high event rates, and a 4pt
/// bucket is well inside the 5pt hysteresis band. Cleared on drop.
@MainActor
private var reorderPreviewMemo: (bucket: String, preview: WorkspaceSidebarReorderPreview?)?

@MainActor
private func previewForPublish(workspaceName: String, pointer: CGPoint) -> WorkspaceSidebarReorderPreview? {
    let bucket = "\(workspaceName)|\(Int(pointer.x / 4))|\(Int(pointer.y / 4))"
    if let memo = reorderPreviewMemo, memo.bucket == bucket {
        return memo.preview
    }
    let preview = workspaceSidebarReorderPreview(
        workspaceName,
        pointer: pointer,
        previousPreview: TrayMenuModel.shared.workspaceSidebarReorderPreview,
    )
    reorderPreviewMemo = (bucket: bucket, preview: preview)
    return preview
}

@MainActor
private func publishSidebarWorkspaceReorder(_ workspaceName: String, pointer: CGPoint, translation: CGSize = .zero) {
    reorderPublishLastAt = CACurrentMediaTime()
    let previous = TrayMenuModel.shared.workspaceSidebarReorderDrag
    let velocity: CGVector
    let now = CACurrentMediaTime()
    if let previous, previous.workspaceName == workspaceName, let last = workspaceSidebarReorderVelocitySamples[workspaceName] {
        let dt = max(now - last.time, 1.0 / 240)
        let raw = CGVector(
            dx: (translation.width - last.translation.width) / CGFloat(dt),
            dy: (translation.height - last.translation.height) / CGFloat(dt),
        )
        velocity = workspaceSidebarReorderSmoothedVelocity(
            previous: previous.velocity,
            raw: raw,
            deltaTime: dt,
        )
    } else {
        velocity = .zero
    }
    workspaceSidebarReorderVelocitySamples[workspaceName] = (translation: translation, time: now)
    // Direct manipulation: the carried card tracks the pointer 1:1 with no
    // lag layer. Smoothing here (plus a SwiftUI spring on top) made the card
    // trail and feel detached from the cursor.
    let displayedTranslation = translation
    TrayMenuModel.shared.workspaceSidebarReorderDrag = WorkspaceSidebarReorderDragState(
        workspaceName: workspaceName,
        translation: displayedTranslation,
        velocity: velocity,
    )
    if abs(velocity.dy) > 30 {
        scheduleWorkspaceSidebarReorderTiltDecay(workspaceName)
    } else {
        workspaceSidebarReorderTiltDecayTasks[workspaceName]?.cancel()
        workspaceSidebarReorderTiltDecayTasks[workspaceName] = nil
    }
    var preview = previewForPublish(workspaceName: workspaceName, pointer: pointer)
    preview?.translation = translation
    if let preview {
        if TrayMenuModel.shared.workspaceSidebarReorderPreview != preview {
            TrayMenuModel.shared.workspaceSidebarReorderPreview = preview
        }
    } else if !workspaceSidebarReorderPointerNearList(pointer),
              TrayMenuModel.shared.workspaceSidebarReorderPreview != nil
    {
        // Pointer left the list: clear. In the inter-card gap (still near
        // the list) keep the last valid preview instead — clearing it made
        // gap releases after wiggling cancel despite a shown landing slot.
        TrayMenuModel.shared.workspaceSidebarReorderPreview = nil
    }
}

/// Whether a release point is near enough to the resting card list for the
/// settled-preview fallback to apply. The fallback exists for releases in
/// the vacated gap (inside the list); far outside it, the last previewed
/// slot is stale transit history and must not commit.
func workspaceSidebarReorderReleaseNearList(
    _ point: CGPoint,
    minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat,
    margin: CGFloat = 12,
) -> Bool {
    point.x >= minX - margin && point.x <= maxX + margin
        && point.y >= minY - margin && point.y <= maxY + margin
}

/// Whether the pointer is within margin of the resting workspace cards'
/// union — the zone where a shown landing slot remains believable.
@MainActor
func workspaceSidebarReorderPointerNearList(_ pointer: CGPoint) -> Bool {
    let workspaceRects = workspaceSidebarDropTargets.compactMap { target -> Rect? in
        if case .workspace = target.kind { return target.rect }
        return nil
    }
    guard !workspaceRects.isEmpty else { return false }
    return workspaceSidebarReorderReleaseNearList(
        pointer,
        minX: workspaceRects.map(\.minX).min()!,
        minY: workspaceRects.map(\.minY).min()!,
        maxX: workspaceRects.map(\.maxX).max()!,
        maxY: workspaceRects.map(\.maxY).max()!,
    )
}

@MainActor
func finishSidebarWorkspaceReorder(_ workspaceName: String, pointer: CGPoint) {
    reorderPublishPending = nil
    reorderPreviewMemo = nil
    // Prefer the settled preview: at release the pointer may sit in the
    // vacated gap (no card under it) even though a landing slot was shown —
    // but only near the list; far outside, cancel instead of committing a
    // stale slot from mid-transit.
    let settledPreview = TrayMenuModel.shared.workspaceSidebarReorderPreview
    let nearList = workspaceSidebarReorderPointerNearList(pointer)
    let preview = workspaceSidebarReorderPreview(
        workspaceName,
        pointer: pointer,
        previousPreview: settledPreview,
    ) ?? (nearList ? settledPreview : nil)
    TrayMenuModel.shared.workspaceSidebarReorderDrag = nil
    TrayMenuModel.shared.workspaceSidebarReorderPreview = nil
    workspaceSidebarReorderVelocitySamples[workspaceName] = nil
    workspaceSidebarReorderTiltDecayTasks[workspaceName]?.cancel()
    workspaceSidebarReorderTiltDecayTasks[workspaceName] = nil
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
