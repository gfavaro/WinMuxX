import AppKit
import Common

/// The hover bar's panel: a dark HUD, as macOS draws its own overlays, with the window's
/// actions, each with its configured shortcut beneath.
@MainActor
final class HoverBarPanel: NSPanelHud {
    private let stack = NSStackView()
    private let effectView = NSVisualEffectView()
    /// Deepens the material so the bar stays dark over light windows.
    private let tint = NSView()
    private var run: (([String]) -> Void)?
    /// Choices of the buttons that open a menu, by button; a menu open keeps the bar on screen.
    private var choicesByButton: [ObjectIdentifier: [HoverBarChoice]] = [:]
    var menuDidClose: (() -> Void)?
    private(set) var isMenuOpen = false
    static let cornerRadius: CGFloat = 12

    override init() {
        super.init()
        level = .floating
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        // Dark in either appearance, so the bar reads the same over any window.
        effectView.appearance = NSAppearance(named: .vibrantDark)
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        // A mask image, unlike a layer corner radius, shapes the window itself, so its corners
        // and shadow are rounded too rather than leaving square blanks behind the curve.
        effectView.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        tint.wantsLayer = true
        tint.layer?.cornerRadius = Self.cornerRadius
        tint.layer?.cornerCurve = .continuous
        tint.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(tint)
        effectView.addSubview(stack)
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: effectView.leadingAnchor), tint.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            tint.topAnchor.constraint(equalTo: effectView.topAnchor), tint.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor), stack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effectView.topAnchor), stack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
        ])
        contentView = effectView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Lays out one button per action, each with its configured shortcut beneath, and returns
    /// the bar's size.
    func configure(_ actions: [HoverBarAction], hints: [String?] = [],
                   run: @escaping ([String]) -> Void) -> CGSize {
        self.run = run
        choicesByButton = [:]
        let increasedContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        // Dark, with a touch of the accent in the wash and the border.
        let accent = Self.accentColor
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(increasedContrast ? 0.6 : 0.45)
            .blended(withFraction: 0.18, of: accent)?.cgColor
        tint.layer?.borderWidth = 1
        tint.layer?.borderColor = accent.withAlphaComponent(increasedContrast ? 1 : 0.6).cgColor
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let actionRow = Self.row()
        for (index, action) in actions.enumerated() {
            let symbol = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
            let button = HoverBarButton.make(title: action.title, image: symbol, command: action.command, target: self, action: #selector(pressed(_:)))
            button.toolTip = switch action.title {
                case "Main": "Make this the main tile"
                case "Focus": "Expand this window to fill the workspace"
                case "Unfocus": "Restore the split layout"
                case "Float": "Take this window out of the tiled layout"
                case "Tile", "Tile Here": "Place this window in the tiled layout"
                case "Swap": "Swap this window with a neighboring tile"
                case "Stash": "Hide this window in the scratchpad"
                case "Send to": "Choose a workspace or display for this window"
                default: action.title
            }
            button.font = .systemFont(ofSize: 13, weight: .medium)
            if !action.choices.isEmpty { choicesByButton[ObjectIdentifier(button)] = action.choices }
            let column = NSStackView(views: [button])
            column.orientation = .vertical
            column.alignment = .centerX
            column.spacing = 0
            if let hint = hints.indices.contains(index) ? hints[index] : nil {
                let label = NSTextField(labelWithString: hint)
                label.font = .systemFont(ofSize: 10, weight: .medium)
                label.textColor = increasedContrast ? .secondaryLabelColor : .tertiaryLabelColor
                column.addArrangedSubview(label)
                button.setAccessibilityHelp("Shortcut \(hint)")
            }
            actionRow.addArrangedSubview(column)
        }
        actionRow.layoutSubtreeIfNeeded()

        stack.addArrangedSubview(actionRow)
        stack.layoutSubtreeIfNeeded()
        return stack.fittingSize
    }

    /// The window's shadow is computed from its shape; recompute it once the bar has its size.
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        invalidateShadow()
    }

    static var accentColor: NSColor { winMuxAccentColor }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    private static func row() -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 2
        return row
    }

    @objc private func pressed(_ sender: NSButton) {
        if let choices = choicesByButton[ObjectIdentifier(sender)] { return showMenu(choices, from: sender) }
        guard let command = sender.identifier?.rawValue else { return }
        run?([command])
    }

    /// A native menu under the button. Choosing runs the choice's commands for the window;
    /// closing it without a choice leaves the bar as it was.
    private func showMenu(_ choices: [HoverBarChoice], from button: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for choice in choices {
            guard !choice.isSeparator else { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: choice.title, action: #selector(chose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.commands
            item.state = choice.isCurrent ? .on : .off
            item.isEnabled = !choice.isCurrent
            menu.addItem(item)
        }
        isMenuOpen = true
        defer {
            isMenuOpen = false
            menuDidClose?()
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func chose(_ sender: NSMenuItem) {
        guard let commands = sender.representedObject as? [String] else { return }
        run?(commands)
    }
}

struct HoverBarAction: Equatable {
    let title: String
    let symbol: String
    let command: String
    /// The command a key binding would run for this action, without a window id.
    let shortcut: String
    /// When not empty the button opens a menu of these instead of running `command`.
    var choices: [HoverBarChoice] = []
}

struct HoverBarChoice: Equatable {
    let title: String
    let commands: [String]
    var isCurrent = false
    var isSeparator = false
    static let separator = HoverBarChoice(title: "", commands: [], isSeparator: true)
}

/// A borderless item with a rounded highlight under the pointer; the current tab keeps it.
private final class HoverBarButton: NSButton {
    static let height: CGFloat = 26

    var isCurrent = false { didSet { updateHighlight() } }
    private var isHovered = false { didSet { updateHighlight() } }

    static func make(title: String, image: NSImage?, command: String, target: AnyObject, action: Selector) -> HoverBarButton {
        let button = HoverBarButton(title: title, target: target, action: action)
        button.image = image
        button.imagePosition = image == nil ? .noImage : .imageLeading
        button.imageHugsTitle = true
        button.isBordered = false
        button.contentTintColor = .labelColor
        button.lineBreakMode = .byTruncatingTail
        button.wantsLayer = true
        button.layer?.cornerRadius = 7
        button.layer?.cornerCurve = .continuous
        button.identifier = NSUserInterfaceItemIdentifier(command)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    /// Room around the title so the highlight reads as a pill rather than a tight box.
    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width + 18, height: Self.height)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    /// The current tab is marked in the accent colour; others light up under the pointer.
    private func updateHighlight() {
        layer?.backgroundColor = isCurrent
            ? HoverBarPanel.accentColor.withAlphaComponent(isHovered ? 0.6 : 0.45).cgColor
            : NSColor.white.withAlphaComponent(isHovered ? 0.12 : 0).cgColor
    }
}
