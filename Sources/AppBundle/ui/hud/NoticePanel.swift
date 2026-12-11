import AppKit
import Common

/// A brief notice near the top-right of the main display, styled like a
/// system notification banner: vibrancy material, app icon, title + body,
/// auto-dismissing.
@MainActor
final class NoticePanel {
    static let shared = NoticePanel()
    private let panel = NSPanelHud()
    private var dismissal: Task<Void, Never>?
    private var generationCounter = GenerationCounter()

    private init() {
        panel.level = .floating
        panel.hasShadow = true
        panel.contentView = NSView()
    }

    func showMinimumSize(appName: String, dimension: String, minimum: CGSize) {
        show(title: "Minimum size reached", body: "\(appName) cannot be resized further in \(dimension). Learned minimum: \(minimum.width > 0 ? String(Int(minimum.width.rounded())) : "unknown") × \(minimum.height > 0 ? String(Int(minimum.height.rounded())) : "unknown").")
    }

    /// The last notice asked for, kept for tests, which never put a panel on screen.
    private(set) var lastNotice: (title: String, body: String)?

    func show(title: String, body: String, seconds: Double = 3) {
        lastNotice = (title, body)
        if isUnitTest { return }
        let current = generationCounter.advance()
        dismissal?.cancel()

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentHuggingPriority(.required, for: .vertical)
        icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 13, weight: .semibold)
        titleField.textColor = .labelColor
        let bodyField = NSTextField(wrappingLabelWithString: body)
        bodyField.font = .systemFont(ofSize: 12)
        bodyField.textColor = .secondaryLabelColor
        bodyField.maximumNumberOfLines = 3
        bodyField.preferredMaxLayoutWidth = 300

        let textStack = NSStackView(views: [titleField, bodyField])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let stack = NSStackView(views: [icon, textStack])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        effect.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
        ])
        panel.contentView = effect

        // Size from the fitting pass (icon + wrapped text + padding),
        // capped so long bodies stay banner-sized.
        effect.layoutSubtreeIfNeeded()
        let fitting = stack.fittingSize
        let width = min(max(fitting.width, 280), 420)
        let height = fitting.height
        panel.setContentSize(NSSize(width: width, height: height))
        // Re-pin the stack after resizing so wrapped text uses the final width.
        bodyField.preferredMaxLayoutWidth = width - 28 - 10 - 24
        effect.layoutSubtreeIfNeeded()
        let finalHeight = stack.fittingSize.height
        panel.setContentSize(NSSize(width: width, height: finalHeight))

        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
        panel.setFrameOrigin(CGPoint(x: screen.maxX - width - 12, y: screen.maxY - finalHeight - 12))
        panel.orderFrontRegardless()
        dismissal = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.generationCounter.current == current else { return }
            self.panel.orderOut(nil)
        }
    }
}
