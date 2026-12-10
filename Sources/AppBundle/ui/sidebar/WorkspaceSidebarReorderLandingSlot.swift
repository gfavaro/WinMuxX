import SwiftUI

/// The dashed landing slot shown on the target card while a workspace is
/// being carried over it: an open gap is drawn where the card will land.
struct WorkspaceSidebarReorderLandingSlot: View {
    let preview: WorkspaceSidebarReorderPreview?
    let workspaceName: String

    var body: some View {
        if preview?.targetWorkspaceName == workspaceName {
            RoundedRectangle(cornerRadius: workspaceSidebarRowCornerRadius, style: .continuous)
                .strokeBorder(
                    Color.accentColor,
                    style: StrokeStyle(lineWidth: 2, dash: [6, 4]),
                )
                .background {
                    RoundedRectangle(cornerRadius: workspaceSidebarRowCornerRadius, style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                }
                .frame(height: 30)
                .padding(.horizontal, 4)
                .offset(y: preview?.placeAfter == true ? 17 : -17)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
