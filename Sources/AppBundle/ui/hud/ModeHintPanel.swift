import AppKit
import Common
import HotKey

/// Which-key HUD: while a non-main mode with `show-indicator` is active,
/// lists that mode's bindings near the bottom of the screen so its keys
/// are discoverable in the moment. Click-through; hides on any mode exit
/// (timeout, Escape binding, unbound key, or explicit `mode main`).
@MainActor
final class ModeHintPanel {
    static let shared = ModeHintPanel()
    private let panel = NSPanelHud()
    private var isShown = false

    private init() {
        panel.level = .floating
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.contentView = NSView()
    }

    /// One display row: notation glyphs and the command they run.
    static func hintRows(for mode: Mode) -> [(notation: String, command: String)] {
        var rows: [(String, String)] = []
        rows += mode.bindings.values
            .map { (displayBindingNotation($0.descriptionWithKeyNotation), $0.commands.prettyDescription) }
        rows += mode.tapBindings.values
            .map { (displayBindingNotation($0.descriptionWithKeyNotation) + " tap", $0.commands.prettyDescription) }
        rows += mode.sequenceBindings.values
            .map { ($0.descriptionWithKeyNotation, $0.commands.prettyDescription) }
        return rows.sorted { lhs, rhs in
            lhs.0 == rhs.0 ? lhs.1 < rhs.1 : workspaceTitlePrecedes(lhs.0, rhs.0)
        }
    }

    /// Rows for one sequence prefix (`esc-h` style bindings), as the HUD
    /// narrows to them after the prefix key is pressed (LeaderKey-style).
    static func sequenceHintRows(for mode: Mode, prefix: Key) -> [(notation: String, command: String)] {
        mode.sequenceBindings.values.filter { $0.prefix == prefix }
            .map { (displayBindingNotation($0.key.toString()), $0.commands.prettyDescription) }
            .sorted { lhs, rhs in lhs.0 == rhs.0 ? lhs.1 < rhs.1 : workspaceTitlePrecedes(lhs.0, rhs.0) }
    }

    func showSequenceContinuation(prefix: Key) {
        guard isShown, let name = activeMode, name != mainModeId,
              let mode = config.modes[name] else { return }
        let rows = Self.sequenceHintRows(for: mode, prefix: prefix)
        guard !rows.isEmpty else { return }
        show(name: "\(name) · after \(displayBindingNotation(prefix.toString()))", mode: mode, rows: rows)
    }

    func update() {
        guard !isUnitTest,
              let name = activeMode, name != mainModeId,
              let mode = config.modes[name], mode.showIndicator else {
            hide()
            return
        }
        let rows = Self.hintRows(for: mode)
        guard !rows.isEmpty else {
            hide()
            return
        }
        show(name: name, mode: mode, rows: rows)
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        panel.orderOut(nil)
    }

    private func show(name: String, mode: Mode, rows: [(notation: String, command: String)]) {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true

        let header = NSTextField(labelWithString: "Mode \(name)")
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.textColor = mode.indicatorColor.flatMap(workspaceSidebarNSColor(hex:)) ?? .labelColor

        func column(_ slice: ArraySlice<(notation: String, command: String)>) -> NSStackView {
            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 3
            for row in slice {
                let notation = NSTextField(labelWithString: row.notation)
                notation.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
                notation.textColor = .labelColor
                notation.setContentHuggingPriority(.required, for: .horizontal)
                let command = NSTextField(labelWithString: row.command)
                command.font = .systemFont(ofSize: 12)
                command.textColor = .secondaryLabelColor
                command.lineBreakMode = .byTruncatingTail
                command.maximumNumberOfLines = 1
                let line = NSStackView(views: [notation, command])
                line.orientation = .horizontal
                line.spacing = 8
                stack.addArrangedSubview(line)
            }
            return stack
        }

        let columns: NSStackView
        if rows.count > 12 {
            let half = (rows.count + 1) / 2
            columns = NSStackView(views: [column(rows[..<half]), column(rows[half...])])
            columns.orientation = .horizontal
            columns.spacing = 24
        } else {
            columns = column(rows[...])
        }
        columns.alignment = .top

        let stack = NSStackView(views: [header, columns])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        effect.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
        ])
        panel.contentView = effect
        effect.layoutSubtreeIfNeeded()

        let fitting = stack.fittingSize
        let width = min(max(fitting.width, 220), 640)
        let height = fitting.height
        panel.setContentSize(NSSize(width: width, height: height))
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
        panel.setFrameOrigin(CGPoint(x: screen.midX - width / 2, y: screen.minY + 16))
        panel.orderFrontRegardless()
        isShown = true
    }
}
