import SwiftUI

struct WindowDragCursorProxyView: View {
    let label: String
    let isGroup: Bool
    let preview: WorkspaceSidebarDropPreviewViewModel?
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(preview: WorkspaceSidebarDropPreviewViewModel) {
        self.label = preview.label
        self.isGroup = preview.isTabGroup
        self.preview = preview
    }

    var body: some View {
        HStack(spacing: 4) {
            if let preview, preview.isTabGroup {
                sidebarIconStack(preview)
            } else if let preview, let icon = appIconImage(bundleIdentifier: preview.appBundleIdentifier, bundlePath: preview.appBundlePath) {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: workspaceSidebarAppIconSize, height: workspaceSidebarAppIconSize)
                    .cornerRadius(3)
            } else {
                Image(systemName: isGroup ? "square.stack" : "macwindow")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.5))
            }
            Text(label)
                .font(.system(size: isGroup ? 12.5 : 12, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.82))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if let preview, preview.windowCount > 1 {
                Text("\(preview.windowCount)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.54))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(WindowDragCursorProxyBackground(isGroup: isGroup))
        .glassShadow(.raised)
        // Picked up: the chip lifts just enough to read as held, without
        // detaching from the pointer.
        .scaleEffect(appeared || reduceMotion ? 1 : 0.94)
        .opacity(appeared || reduceMotion ? 1 : 0)
        .onAppear { withAnimation(MotionToken.appear) { appeared = true } }
        .padding(windowDragCursorProxyShadowMargin)
        .modifier(ChromeResolvedAppearance())
        .allowsHitTesting(false)
    }

    private func sidebarIconStack(_ preview: WorkspaceSidebarDropPreviewViewModel) -> some View {
        HStack(spacing: -3) {
            ForEach(Array(preview.tabItems.prefix(4).enumerated()), id: \.offset) { _, tab in
                if let icon = appIconImage(bundleIdentifier: tab.appBundleIdentifier, bundlePath: tab.appBundlePath) {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: workspaceSidebarAppIconSize, height: workspaceSidebarAppIconSize)
                        .cornerRadius(3)
                }
            }
        }
    }
}
