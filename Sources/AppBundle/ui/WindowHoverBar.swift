import AppKit
import Common

enum WindowActionsHold: String, Sendable {
    case off
    case optionShift = "option-shift"
    case controlShift = "control-shift"
    case commandShift = "command-shift"

    func matches(_ flags: NSEvent.ModifierFlags) -> Bool {
        let modifiers = flags.intersection([.command, .option, .control, .shift, .function])
        return switch self {
            case .off: false
            case .optionShift: modifiers == [.option, .shift]
            case .controlShift: modifiers == [.control, .shift]
            case .commandShift: modifiers == [.command, .shift]
        }
    }
}

/// Rest the pointer on a tiled window's top edge and a bar offers Main (in Master), Focus
/// and Float for that window where the pointer is, so they need no shortcut.
/// After the pointer rests, one WindowServer snapshot identifies the front window
/// and its actual frame. Each button runs the ordinary command for that window.
@MainActor
final class WindowHoverBar {
    static let shared = WindowHoverBar()
    /// Keep the trigger to a few points along the top border, inside the window so native hit testing can confirm it.
    static let zoneHeight: CGFloat = 8
    static var dwell: Duration { .milliseconds(max(0, config.windowActionsDelayMs)) }
    private var pending: Task<Void, Never>?
    private var holdStarted: ContinuousClock.Instant?
    private var hideAfterMenu = false
    private var chordWasDown = false
    private var shown: UInt32?
    private var escapeMonitor: Any?
    private lazy var panel: HoverBarPanel = {
        let panel = HoverBarPanel()
        panel.menuDidClose = { [weak self] in
            guard let self, self.hideAfterMenu else { return }
            self.hideAfterMenu = false
            self.hide()
        }
        return panel
    }()

    /// The narrow band along a window's top border that summons the bar, excluding the corners
    /// that hold window buttons and resize handles (80 pt each, a quarter on narrow windows).
    static func triggerZone(for frame: Rect) -> Rect {
        let corner = min(80, frame.width / 4)
        return Rect(topLeftX: frame.minX + corner, topLeftY: frame.minY, width: frame.width - 2 * corner, height: min(zoneHeight, frame.height))
    }

    /// The bar's place: centred on the pointer along the window's top edge, just inside the
    /// window, and kept within it.
    static func barFrame(for frame: Rect, size: CGSize, pointerX: CGFloat) -> Rect {
        let inset: CGFloat = 4
        let lowest = frame.minX + inset, highest = max(lowest, frame.maxX - inset - size.width)
        let x = min(max(pointerX - size.width / 2, lowest), highest)
        return Rect(topLeftX: x, topLeftY: frame.minY + inset, width: size.width, height: size.height)
    }

    /// The actions offered for a window. `shortcut` is the plain command a binding would run,
    /// so the bar can print its configured keys.
    static func actions(for window: Window) -> [HoverBarAction] {
        let id = window.windowId
        if window.isFullscreen {
            return [HoverBarAction(title: "Unfocus", symbol: "arrow.down.right.and.arrow.up.left", command: "fullscreen off --window-id \(id)", shortcut: "fullscreen")]
        }
        if runtime.scratchpad.presentedWorkspace(for: window) != nil {
            return [HoverBarAction(title: "Tile Here", symbol: "rectangle.split.2x1",
                                   command: "scratchpad stash --window-id \(id)", shortcut: "scratchpad tile-here")]
        }
        if window.parent is Workspace {
            var actions = [HoverBarAction(title: "Tile", symbol: "rectangle.split.2x1", command: "layout tiling --window-id \(id)", shortcut: "layout floating tiling")]
            if let stash = stashAction(for: window) { actions.append(stash) }
            actions.append(sendToAction(for: window))
            return actions
        }
        var actions: [HoverBarAction] = []
        if window.nodeWorkspace?.arrangement == .master {
            actions.append(HoverBarAction(title: "Main", symbol: "rectangle.lefthalf.inset.filled", command: "swap-with-master --window-id \(id)", shortcut: "swap-with-master"))
        }
        actions.append(HoverBarAction(title: "Focus", symbol: "arrow.up.left.and.arrow.down.right", command: "fullscreen --window-id \(id)", shortcut: "fullscreen"))
        actions.append(HoverBarAction(title: "Float", symbol: "macwindow.on.rectangle", command: "layout floating tiling --window-id \(id)", shortcut: "layout floating tiling"))
        actions.append(swapAction(for: window))
        if let stash = stashAction(for: window) { actions.append(stash) }
        actions.append(sendToAction(for: window))
        return actions
    }

    private static func swapAction(for window: Window) -> HoverBarAction {
        let choices = ["left", "down", "up", "right"].map { direction in
            HoverBarChoice(title: direction.capitalized,
                           commands: ["swap --window-id \(window.windowId) \(direction)"])
        }
        return HoverBarAction(title: "Swap", symbol: "arrow.left.arrow.right", command: "",
                              shortcut: "swap", choices: choices)
    }

    private static func stashAction(for window: Window) -> HoverBarAction? {
        guard runtime.scratchpad.canStash(window) else { return nil }
        return HoverBarAction(title: "Stash", symbol: "archivebox",
                              command: "scratchpad stash --window-id \(window.windowId)", shortcut: "scratchpad stash")
    }

    /// A menu of the workspaces, and the other displays, to send the window to. A floating
    /// window is tiled where it lands, so it joins the layout there.
    static func sendToAction(for window: Window) -> HoverBarAction {
        let id = window.windowId
        let tile = window.parent is Workspace ? ["layout tiling --window-id \(id)"] : []
        var choices = menuWorkspaceTargets().map { workspace, target in
            HoverBarChoice(title: menuWorkspaceTitle(workspace),
                           commands: ["move-node-to-workspace --window-id \(id) \(settingsQuotedString(target))"] + tile,
                           isCurrent: workspace == window.nodeWorkspace)
        }
        let here = window.nodeWorkspace?.workspaceMonitor
        let others = sortedMonitors.enumerated().filter { $0.element.rect.topLeftCorner != here?.rect.topLeftCorner }
        if !others.isEmpty {
            choices.append(.separator)
            choices += others.map { index, monitor in
                HoverBarChoice(title: monitor.name, commands: ["move-node-to-monitor --window-id \(id) \(index + 1)"] + tile)
            }
        }
        return HoverBarAction(title: "Send to", symbol: "arrow.right.square", command: "", shortcut: "move-node-to-workspace", choices: choices)
    }

    /// The configured keys for an action in the current mode, as macOS menus print them.
    static func shortcutHint(for action: HoverBarAction) -> String? {
        guard case .cmd(let command) = parseCommand(action.shortcut) else { return nil }
        var bindings = ActionMenuBindings(mode: activeMode.flatMap { config.modes[$0] })
        return bindings.bindings(for: command).first.map(shortcutHintText)
    }

    static func target(_ window: Window, at point: CGPoint, nativeFrame: CGRect) -> Rect? {
        guard isEligible(window) else { return nil }
        let frame = Rect(topLeftX: nativeFrame.minX, topLeftY: nativeFrame.minY,
                         width: nativeFrame.width, height: nativeFrame.height)
        return triggerZone(for: frame).contains(point) ? frame : nil
    }

    private static func isEligible(_ window: Window) -> Bool {
        (window.parent is TilingContainer || window.parent is Workspace) &&
            WindowPresentation(window).workspace?.isVisible == true &&
            !window.isHiddenInCorner && !window.isInactiveWindowTab &&
            !window.isConcealedByScrolling
    }

    func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        let down = config.windowActionsHold.matches(flags)
        defer { chordWasDown = down }
        guard down else { endHold(); return }
        guard !chordWasDown else { return }
        holdStarted = .now
        pointerMoved(normalizeAppKitScreenPoint(NSEvent.mouseLocation))
    }

    func endHold() {
        guard holdStarted != nil else { return }
        holdStarted = nil
        if panel.isMenuOpen {
            hideAfterMenu = true
        } else { hide() }
    }

    private var canShow: Bool {
        TrayMenuModel.shared.isEnabled && !isLeftMouseButtonDown && !isMouseManipulationActive &&
            !WindowBorderController.shared.isMissionControlActive
    }

    private func updateHeldTarget(_ point: CGPoint, started: ContinuousClock.Instant) {
        cancelPending()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(until: started + .milliseconds(150), clock: .continuous)
            guard let self, !Task.isCancelled, self.canShow, self.holdStarted == started else { return }
            let hit = await PointerFocusNativeHitTester.shared.window(at: point)
            guard !Task.isCancelled, self.canShow, self.holdStarted == started else { return }
            self.pending = nil
            let hovered = hit.flatMap { Window.get(byId: $0.id) }.flatMap { Self.isEligible($0) ? $0 : nil }
            guard let window = hovered ?? focus.windowOrNil, Self.isEligible(window) else { self.hide(); return }
            let frame: Rect
            if hovered != nil, let native = hit?.frame {
                frame = Rect(topLeftX: native.minX, topLeftY: native.minY, width: native.width, height: native.height)
            } else if let actual = runtime.windowServer.frame(window.windowId) {
                frame = Rect(topLeftX: actual.minX, topLeftY: actual.minY, width: actual.width, height: actual.height)
            } else { self.hide(); return }
            guard self.shown != window.windowId else { return }
            self.show(for: window, frame: frame, pointerX: point.x)
        }
    }

    func pointerMoved(_ point: CGPoint) {
        // The pointer is on a menu this bar opened: leave the bar until the menu closes.
        if panel.isMenuOpen { return }
        if let started = holdStarted {
            guard canShow else { endHold(); return }
            if shown != nil, panelRect.contains(point) { return }
            updateHeldTarget(point, started: started)
            return
        }
        // Over the bar, a press is a click on it.
        if shown != nil, panelRect.insetBy(dx: -12, dy: -12).contains(point) { return }
        guard TrayMenuModel.shared.isEnabled, !isLeftMouseButtonDown, !isMouseManipulationActive else { return hide() }
        if shown != nil { hide() }
        cancelPending()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.dwell)
            guard let self, !Task.isCancelled else { return }
            let now = normalizeAppKitScreenPoint(NSEvent.mouseLocation)
            let hit = await PointerFocusNativeHitTester.shared.window(at: now)
            guard !Task.isCancelled else { return }
            self.pending = nil
            guard TrayMenuModel.shared.isEnabled, !isLeftMouseButtonDown, !isMouseManipulationActive,
                  normalizeAppKitScreenPoint(NSEvent.mouseLocation) == now,
                  let hit, let window = Window.get(byId: hit.id),
                  let frame = Self.target(window, at: now, nativeFrame: hit.frame) else { return }
            self.show(for: window, frame: frame, pointerX: now.x)
        }
    }

    private var panelRect: CGRect {
        let frame = panel.frame
        return CGRect(x: frame.minX, y: mainMonitor.height - frame.maxY, width: frame.width, height: frame.height)
    }

    private func show(for window: Window, frame: Rect, pointerX: CGFloat) {
        let id = window.windowId
        let actions = Self.actions(for: window)
        let size = panel.configure(actions, hints: actions.map(Self.shortcutHint)) { [weak self] commands in
            self?.hide()
            // Act as a click on the window would: focus (and raise) it first, so a window
            // floated from the bar is not left behind the tiles it came from.
            guard let token: RunSessionGuard = .isServerEnabled,
                  case .cmd(let raise) = parseCommand(["focus", "--window-id", String(id)]) else { return }
            let parsed = commands.compactMap { command -> (any Command)? in
                if case .cmd(let parsed) = parseCommand(command) { parsed } else { nil }
            }
            guard parsed.count == commands.count else { return }
            let actionSequence = parsed.first is ScratchpadCommand ? parsed : [raise] + parsed
            Task { @MainActor in
                await runUnattendedLightSession(.menuBarButton, token, shouldSchedulePostRefresh: true) {
                    let result = try await actionSequence.runCmdSeq(.defaultEnv, .emptyStdin)
                    showShortcutFailure("Hover bar", result)
                }
            }
        }
        var bar = Self.barFrame(for: frame, size: size, pointerX: pointerX)
        if holdStarted != nil {
            let area = frame.center.monitorApproximation.visibleRect
            bar = Rect(topLeftX: max(area.minX, min(bar.minX, area.maxX - size.width)),
                       topLeftY: max(area.minY, min(bar.minY, area.maxY - size.height)),
                       width: size.width, height: size.height)
        }
        panel.setFrame(CGRect(x: bar.minX, y: mainMonitor.height - bar.maxY, width: bar.width, height: bar.height), display: true)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
        shown = window.windowId
        if escapeMonitor == nil {
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return }
                Task { @MainActor in self?.hide() }
            }
        }
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
    }

    func hide() {
        cancelPending()
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        guard shown != nil else { return }
        shown = nil
        panel.orderOut(nil)
    }
}
