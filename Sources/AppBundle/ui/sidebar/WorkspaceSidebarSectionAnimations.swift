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
    let expansionProgress: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .animation(reduceMotion ? nil : MotionToken.reorder, value: dragPreview)
            .animation(reduceMotion ? nil : neighborAnimation, value: reorderPreview)
            .animation(reduceMotion ? nil : neighborAnimation, value: reorderNeighborOffset)
            .animation(reduceMotion ? nil : MotionToken.reorderSettle, value: isReorderDragSource)
            // No animation on the carried offset itself: it tracks the
            // pointer 1:1 (direct manipulation). The release glide animates
            // explicitly in handleReorderDragTranslationChange.
            .animation(reduceMotion ? nil : MotionToken.layout, value: expansionProgress)
    }

    private var neighborAnimation: Animation {
        MotionToken.reorderNeighbor.delay(reorderNeighborOffset != 0 ? reorderNeighborDelay : 0)
    }
}
