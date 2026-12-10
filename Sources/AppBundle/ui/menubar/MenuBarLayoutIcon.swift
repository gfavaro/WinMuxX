import AppKit
import Common

/// Draws the workspace arrangements at menu-bar scale, independent of the
/// workspace's current window count, nested groups, or master orientation.
///
/// Filled panes (rather than hairline strokes) so the glyph reads at 18px:
/// filled shapes survive tiny sizes where thin lines turn to mush, and the
/// gaps between panes carry the layout structure.
enum MenuBarLayoutIcon {
    static let size = NSSize(width: 18, height: 18)

    static func image(
        for arrangement: WorkspaceLayoutName,
        monochrome: Bool,
        tint: NSColor? = nil,
    ) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            let color = tint ?? (monochrome ? NSColor.black : winMuxAccentColor)
            switch arrangement {
                case .dwindle:
                    fillPane(x: 1.6, y: 1.6, w: 7.0, h: 14.8, color: color)
                    fillPane(x: 9.6, y: 9.4, w: 6.8, h: 7.0, color: color)
                    fillPane(x: 9.6, y: 1.6, w: 2.8, h: 6.8, color: color)
                    fillPane(x: 13.4, y: 1.6, w: 3.0, h: 6.8, color: color)
                case .master:
                    fillPane(x: 1.6, y: 1.6, w: 8.6, h: 14.8, color: color)
                    for row in 0..<3 {
                        fillPane(x: 11.2, y: 1.6 + CGFloat(row) * 5.27, w: 5.2, h: 4.27, color: color)
                    }
                case .tabbed:
                    fillPane(x: 1.6, y: 1.6, w: 14.8, h: 14.8, color: color.withAlphaComponent(0.28))
                    fillPane(x: 1.6, y: 12.6, w: 4.5, h: 3.8, color: color)
                    fillPane(x: 7.1, y: 12.6, w: 4.3, h: 3.8, color: color)
                    fillPane(x: 12.4, y: 12.6, w: 4.0, h: 3.8, color: color)
                case .scrolling:
                    drawScrolling(in: rect, color: color)
            }
            return true
        }
        image.isTemplate = monochrome && tint == nil
        return image
    }

    private static func fillPane(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 1.8, yRadius: 1.8).fill()
    }

    /// One column in view, with its neighbours cut off at both edges.
    private static func drawScrolling(in rect: NSRect, color: NSColor) {
        NSGraphicsContext.saveGraphicsState()
        let clip = NSBezierPath(rect: rect.insetBy(dx: 0.2, dy: 0.2))
        clip.addClip()
        fillPane(x: -4.8, y: 3.0, w: 8.0, h: 12.0, color: color.withAlphaComponent(0.35))
        fillPane(x: 14.8, y: 3.0, w: 8.0, h: 12.0, color: color.withAlphaComponent(0.35))
        fillPane(x: 5.4, y: 1.6, w: 7.2, h: 14.8, color: color)
        NSGraphicsContext.restoreGraphicsState()
    }
}

func menuBarIconImage(
    enabled: Bool,
    arrangement: WorkspaceLayoutName,
    appearance: MenuBarIconAppearance,
    keyboardTint: NSColor? = nil,
) -> NSImage? {
    guard enabled else {
        // Same glyph, dimmed: the metaphor stays put when management pauses.
        return MenuBarLayoutIcon.image(
            for: arrangement, monochrome: false,
            tint: NSColor.labelColor.withAlphaComponent(0.45),
        )
    }
    return MenuBarLayoutIcon.image(for: arrangement, monochrome: appearance != .color, tint: keyboardTint)
}
