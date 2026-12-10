import SwiftUI

/// Animation wiring for one workspace section: drag preview, slide-aside,
/// release settle, and expansion. Extracted to keep the section view focused
/// on content and interaction state.
///
/// This modifier sits OUTERMOST on the section, so the opacity/shadow/
/// offset/scale/tilt it applies wrap the entire card including its
/// backgrounds: a carried card travels as one piece. (Applying them before
/// the `.background` layers left the card's background shell behind at the
/// origin while its content floated over other cards.)
struct WorkspaceSidebarSectionAnimations: ViewModifier {
    let dragPreview: WorkspaceSidebarDropPreviewViewModel?
    let reorderPreview: WorkspaceSidebarReorderPreview?
    let reorderNeighborOffset: CGFloat
    let reorderNeighborDelay: Double
    let isReorderDragSource: Bool
    let isReorderActive: Bool
    let expansionProgress: CGFloat
    /// Total visual displacement: carried translation + release glide +
    /// slide-aside, already summed by the section.
    let carriedOffset: CGSize
    let opacityFactor: Double
    let liftScale: CGFloat
    let tiltDegrees: Double
    let shadowColor: Color
    let shadowRadius: CGFloat
    let shadowY: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(opacityFactor)
            .shadow(color: shadowColor, radius: shadowRadius, y: shadowY)
            .offset(x: carriedOffset.width, y: carriedOffset.height)
            .scaleEffect(liftScale)
            .rotationEffect(.degrees(tiltDegrees), anchor: .center)
            .animation(reduceMotion ? nil : MotionToken.reorder, value: dragPreview)
            .animation(reduceMotion ? nil : neighborAnimation, value: reorderPreview)
            .animation(reduceMotion ? nil : neighborAnimation, value: reorderNeighborOffset)
            // Lift is a quick ease-out, no spring: scale/opacity/shadow settle
            // without overshoot bounce. The release glide's own explicit
            // animation governs the landing travel.
            .animation(reduceMotion ? nil : Animation.easeOut(duration: 0.14), value: isReorderDragSource)
            .animation(reduceMotion ? nil : MotionToken.reorder, value: isReorderActive)
            // No animation on the carried offset itself: it tracks the
            // pointer 1:1 (direct manipulation). The release glide animates
            // explicitly in handleReorderDragTranslationChange.
            .animation(reduceMotion ? nil : MotionToken.layout, value: expansionProgress)
    }

    private var neighborAnimation: Animation {
        // Near-direct: neighbors track slot changes almost 1:1 (short ease-out,
        // same delay opening and closing). Spring lag here read as drag
        // sluggishness even though the carried card itself tracked exactly.
        Animation.easeOut(duration: 0.14).delay(reorderNeighborDelay)
    }
}
