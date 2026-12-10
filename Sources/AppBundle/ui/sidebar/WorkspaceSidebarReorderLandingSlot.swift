import SwiftUI

/// Distance from the target card's edge to the center of the landing gap:
/// half the opening (`slotHeight` passed in, which already includes list
/// spacing) plus half the resting inter-card spacing. Pure so the landing
/// geometry is testable.
func workspaceSidebarReorderLandingIndicatorOffset(gapHeight: CGFloat) -> CGFloat {
    guard gapHeight > 0 else { return 0 }
    return gapHeight / 2 + 3
}

/// Insertion indicator for the landing gap while a workspace is carried
/// over its target: a slim bar centered in the opening the slide-aside
/// created, marking where the card will settle. (Replaces the earlier
/// dashed outline box fixed at the card edge, which floated detached from
/// the actual gap and read as clutter.)
struct WorkspaceSidebarReorderLandingSlot: View {
    let preview: WorkspaceSidebarReorderPreview?
    let workspaceName: String
    /// Measured dragged-card height plus list spacing; 0 until frames publish.
    var gapHeight: CGFloat = 0

    var body: some View {
        if preview?.targetWorkspaceName == workspaceName, gapHeight > 0 {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.accentColor.opacity(0.9))
                .frame(height: 3)
                .padding(.horizontal, 16)
                .offset(y: preview?.placeAfter == true ? indicatorOffset : -indicatorOffset)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var indicatorOffset: CGFloat {
        workspaceSidebarReorderLandingIndicatorOffset(gapHeight: gapHeight)
    }
}
