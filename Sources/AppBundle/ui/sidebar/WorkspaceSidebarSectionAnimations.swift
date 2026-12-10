import SwiftUI

/// Animation wiring for one workspace section: drag preview, slide-aside,
/// release settle, and expansion. Extracted to keep the section view focused
/// on content and interaction state.
struct WorkspaceSidebarSectionAnimations: ViewModifier {
    let dragPreview: WorkspaceSidebarDropPreviewViewModel?
    let reorderPreview: WorkspaceSidebarReorderPreview?
    let reorderNeighborOffset: CGFloat
    let reorderNeighborDelay: Double
    let isReorderDragSource: Bool
    let isReorderActive: Bool
    let expansionProgress: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .animation(reduceMotion ? nil : MotionToken.reorder, value: dragPreview)
            .animation(reduceMotion ? nil : neighborAnimation, value: reorderPreview)
            .animation(reduceMotion ? nil : neighborAnimation, value: reorderNeighborOffset)
            // Lift is snappy (reorder spring), not the slow settle: the card
            // is picked up immediately, while the release glide's own
            // explicit animation governs the landing travel.
            .animation(reduceMotion ? nil : MotionToken.reorder, value: isReorderDragSource)
            .animation(reduceMotion ? nil : MotionToken.reorder, value: isReorderActive)
            // No animation on the carried offset itself: it tracks the
            // pointer 1:1 (direct manipulation). The release glide animates
            // explicitly in handleReorderDragTranslationChange.
            .animation(reduceMotion ? nil : MotionToken.layout, value: expansionProgress)
    }

    private var neighborAnimation: Animation {
        // Same delay opening and closing, so the slot collapses with the
        // same ripple it opened with instead of snapping shut at once.
        MotionToken.reorderNeighbor.delay(reorderNeighborDelay)
    }
}
