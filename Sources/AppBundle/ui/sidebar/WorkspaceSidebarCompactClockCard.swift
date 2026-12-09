import Foundation
import SwiftUI

struct WorkspaceSidebarCompactClockCard: View {
    @SidebarColors var sidebarColors: WorkspaceSidebarPalette
    let date: Date
    let sectionWidth: CGFloat
    let showsSeconds: Bool

    private var components: WorkspaceSidebarClockComponents {
        WorkspaceSidebarClockComponents(date: date)
    }

    var body: some View {
        GeometryReader { _ in
            let shape = RoundedRectangle(cornerRadius: workspaceSidebarStatusCornerRadius, style: .continuous)
            ZStack(alignment: .bottomLeading) {
                shape
                    .fill(sidebarColors.foreground.opacity(0.06))

                Text(showsSeconds ? "\(components.hour):\(components.minute):\(components.second)"
                                   : "\(components.hour):\(components.minute)")
                    .foregroundStyle(sidebarColors.text(opacity: 0.90))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .monospacedDigit()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

                shape
                    .strokeBorder(sidebarColors.foreground.opacity(0.05), lineWidth: 0.5)
            }
            .clipShape(shape)
        }
        .frame(width: sectionWidth, alignment: .leading)
        .frame(height: showsSeconds ? 92 : 68)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(workspaceSidebarCompactClockAccessibilitySummary(
            date: date,
            showsSeconds: showsSeconds,
        )))
    }
}

func workspaceSidebarCompactClockAccessibilitySummary(date: Date, showsSeconds: Bool) -> String {
    showsSeconds
        ? date.formatted(date: .omitted, time: .standard)
        : date.formatted(date: .omitted, time: .shortened)
}
