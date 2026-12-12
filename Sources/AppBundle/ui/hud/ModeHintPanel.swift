import AppKit
import Common
import HotKey
import QuartzCore

/// Which-key HUD: while a non-main mode with `show-indicator` is active,
/// lists that mode's bindings near the bottom of the screen so its keys
/// are discoverable in the moment. Click-through; hides on any mode exit
/// (timeout, Escape binding, unbound key, or explicit `mode main`).
/// Sequences group by their prefix key; pressing a prefix narrows the
/// panel to that group (LeaderKey-style).
@MainActor
final class ModeHintPanel {
    static let shared = ModeHintPanel()
    private let panel = NSPanelHud()
    /// One persistent vibrancy view for the panel's lifetime: recreating it
    /// (and the whole hierarchy) on every keypress flashed the material.
    private let effectView = NSVisualEffectView()
    private var contentStack: NSStackView?
    private var isShown = false
    private var timeoutBar: CALayer?
    /// Mode+timeout the drain bar was started for; narrowing must not restart it.
    private var timeoutBarKey: String?

    private init() {
        panel.level = .floating
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        panel.contentView = effectView
    }

    struct HintGroup {
        let title: String?
        let rows: [(notation: String, command: String)]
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

    /// Rows grouped for display: direct bindings first (no title), then one
    /// group per sequence prefix with a friendly cluster name.
    static func hintGroups(for mode: Mode) -> [HintGroup] {
        var groups: [HintGroup] = []
        let direct = (mode.bindings.values.map { (displayBindingNotation($0.descriptionWithKeyNotation), $0.commands.prettyDescription) }
            + mode.tapBindings.values.map { (displayBindingNotation($0.descriptionWithKeyNotation) + " tap", $0.commands.prettyDescription) })
            .sorted { lhs, rhs in lhs.0 == rhs.0 ? lhs.1 < rhs.1 : workspaceTitlePrecedes(lhs.0, rhs.0) }
        if !direct.isEmpty {
            groups.append(HintGroup(title: nil, rows: direct))
        }
        let byPrefix = Dictionary(grouping: mode.sequenceBindings.values, by: \.prefix)
        for (prefix, _) in byPrefix.sorted(by: { workspaceTitlePrecedes($0.key.toString(), $1.key.toString()) }) {
            // Layered root: one row per *next* key; rows with children get ›.
            // The header carries the prefix key itself (`W — Window ›`):
            // showing only the friendly title left no visible key to press.
            let rows = nextLayerRows(for: mode, path: [prefix])
            let keyName = displayBindingNotation(prefix.toString())
            let title = knownClusterTitle(for: prefix)
                .map { "\(keyName) — \($0) ›" } ?? "\(keyName) ›"
            groups.append(HintGroup(title: title, rows: rows))
        }
        return groups
    }

    private static func knownClusterTitle(for key: Key) -> String? {
        switch key.toString().lowercased() {
            case "w": "Window"
            case "g": "Go to workspace"
            case "m": "Move window"
            case "a": "Actions"
            default: nil
        }
    }

    /// Rows for the single layer after `path`: one row per next key, with
    /// `›` when that key opens a deeper layer instead of (or besides)
    /// running a command. Branch rows are labeled by their cluster title
    /// when known, else by how many bindings live below them.
    static func nextLayerRows(for mode: Mode, path: [Key]) -> [(notation: String, command: String)] {
        let candidates = mode.sequenceBindings.values
            .filter { $0.path.count > path.count && Array($0.path.prefix(path.count)) == path }
        let byNextKey = Dictionary(grouping: candidates, by: { $0.path[path.count] })
        return byNextKey.map { (nextKey, group) in
            let deeper = group.contains { $0.path.count > path.count + 1 }
            let exact = group.first { $0.path.count == path.count + 1 }
            let notation = displayBindingNotation(nextKey.toString()) + (deeper ? " ›" : "")
            let command = exact?.commands.prettyDescription
                ?? knownClusterTitle(for: nextKey)
                ?? "\(group.count) more"
            return (notation, command)
        }
        .sorted { lhs, rhs in lhs.0 == rhs.0 ? lhs.1 < rhs.1 : workspaceTitlePrecedes(lhs.0, rhs.0) }
    }

    /// Continuation rows for a matched sequence path (`esc-h`, `g-w-1`):
    /// notations are the remaining suffix keys.
    static func sequenceHintRows(for mode: Mode, path: [Key]) -> [(notation: String, command: String)] {
        mode.sequenceBindings.values
            .filter { $0.path.count > path.count && Array($0.path.prefix(path.count)) == path }
            .map { seq in
                (seq.path[path.count...].map { displayBindingNotation($0.toString()) }.joined(separator: " "),
                 seq.commands.prettyDescription)
            }
            .sorted { lhs, rhs in lhs.0 == rhs.0 ? lhs.1 < rhs.1 : workspaceTitlePrecedes(lhs.0, rhs.0) }
    }

    func showSequenceContinuation(path: [Key]) {
        guard isShown, let name = activeMode, name != mainModeId,
              let mode = config.modes[name] else { return }
        let rows = Self.nextLayerRows(for: mode, path: path)
        guard !rows.isEmpty else { return }
        var crumb = ([name] + path.map { displayBindingNotation($0.toString()) }).joined(separator: " › ")
        if let last = path.last, let title = Self.knownClusterTitle(for: last) {
            crumb += " — \(title)"
        }
        show(name: crumb, mode: mode,
             groups: [HintGroup(title: nil, rows: rows)])
    }

    func update() {
        guard !isUnitTest,
              let name = activeMode, name != mainModeId,
              let mode = config.modes[name], mode.showIndicator else {
            hide()
            return
        }
        let groups = Self.hintGroups(for: mode)
        guard !groups.isEmpty else {
            hide()
            return
        }
        show(name: name, mode: mode, groups: groups)
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        timeoutBar?.removeFromSuperlayer()
        timeoutBar = nil
        timeoutBarKey = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.panel.orderOut(nil)
            self?.panel.alphaValue = 1
        })
    }

    private func keyCap(_ text: String) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let cap = NSView()
        cap.wantsLayer = true
        cap.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        cap.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        cap.layer?.borderWidth = 0.5
        cap.layer?.cornerRadius = 4
        cap.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: cap.topAnchor, constant: 1),
            label.bottomAnchor.constraint(equalTo: cap.bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -6),
        ])
        return cap
    }

    private func groupStack(_ group: HintGroup) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        if let title = group.title {
            let header = NSTextField(labelWithString: title.uppercased())
            header.font = .systemFont(ofSize: 10, weight: .bold)
            header.textColor = .tertiaryLabelColor
            stack.addArrangedSubview(header)
        }
        for row in group.rows {
            let command = NSTextField(labelWithString: row.command)
            command.font = .systemFont(ofSize: 12)
            command.textColor = .secondaryLabelColor
            command.lineBreakMode = .byTruncatingTail
            command.maximumNumberOfLines = 1
            let line = NSStackView(views: [keyCap(row.notation), command])
            line.orientation = .horizontal
            line.spacing = 8
            stack.addArrangedSubview(line)
        }
        return stack
    }

    private func show(name: String, mode: Mode, groups: [HintGroup]) {
        let effect = effectView
        let header = NSTextField(labelWithString: name)
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.textColor = mode.indicatorColor.flatMap(workspaceSidebarNSColor(hex:)) ?? .labelColor

        // Balance groups across two columns once the list gets tall.
        let totalRows = groups.reduce(0) { $0 + $1.rows.count }
        let columns: NSStackView
        if totalRows > 12, groups.count > 1 {
            var left: [HintGroup] = [], right: [HintGroup] = []
            var leftCount = 0, rightCount = 0
            for group in groups {
                if leftCount <= rightCount {
                    left.append(group); leftCount += group.rows.count + (group.title == nil ? 0 : 1)
                } else {
                    right.append(group); rightCount += group.rows.count + (group.title == nil ? 0 : 1)
                }
            }
            func column(_ groups: [HintGroup]) -> NSStackView {
                let stack = NSStackView(views: groups.map(groupStack))
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 10
                return stack
            }
            columns = NSStackView(views: [column(left), column(right)])
            columns.orientation = .horizontal
            columns.spacing = 28
        } else {
            columns = NSStackView(views: groups.map(groupStack))
            columns.orientation = .vertical
            columns.spacing = 10
        }
        columns.alignment = .top

        let stack = NSStackView(views: [header, columns])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        contentStack?.removeFromSuperview()
        contentStack = stack
        effect.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
        ])
        effect.layoutSubtreeIfNeeded()

        let fitting = stack.fittingSize
        let width = min(max(fitting.width, 220), 680)
        let height = fitting.height

        // Timeout hairline: drains linearly over the mode's timeout. Started
        // once per appearance; narrowing/resizing keeps the running drain.
        let barKey = "\(mode.timeoutMs)"
        if mode.timeoutMs > 0, timeoutBarKey != barKey || timeoutBar == nil {
            timeoutBar?.removeFromSuperlayer()
            let bar = CALayer()
            bar.backgroundColor = (mode.indicatorColor.flatMap(workspaceSidebarNSColor(hex:)) ?? .labelColor)
                .withAlphaComponent(0.55).cgColor
            bar.frame = CGRect(x: 12, y: 0, width: width - 24, height: 2)
            effect.layer?.addSublayer(bar)
            let drain = CABasicAnimation(keyPath: "bounds.size.width")
            drain.fromValue = width - 24
            drain.toValue = 0
            drain.duration = Double(mode.timeoutMs) / 1000
            drain.timingFunction = CAMediaTimingFunction(name: .linear)
            bar.add(drain, forKey: "drain")
            timeoutBar = bar
            timeoutBarKey = barKey
        } else if let bar = timeoutBar {
            bar.frame = CGRect(x: 12, y: 0, width: width - 24, height: 2)
        }

        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
        // Bottom edge stays pinned 16pt above the screen bottom, centered
        // horizontally; size changes morph (no instant teleport/resize).
        let targetFrame = NSRect(x: screen.midX - width / 2, y: screen.minY + 16, width: width, height: height)
        let wasShown = isShown
        panel.orderFrontRegardless()
        isShown = true
        if wasShown {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
            panel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }
}
