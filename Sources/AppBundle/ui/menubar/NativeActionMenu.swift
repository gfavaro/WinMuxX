import AppKit
import Observation
import Common
import SparkleSupport

/// AppKit can notify effectiveAppearance again while a status button is rendered.
/// Accept only actual scheme changes so rendering cannot feed its own observer.
struct MenuBarAppearanceGate {
    private var previous: NSAppearance.Name?
    mutating func accept(_ name: NSAppearance.Name) -> Bool {
        guard previous != name else { return false }
        previous = name
        return true
    }
}

/// Reparented sections can leave empty separator runs. Keep existing action items intact.
@MainActor
func normalizeActionMenuSeparators(_ menu: NSMenu) {
    var previousWasSeparator = true
    for item in menu.items {
        if let submenu = item.submenu { normalizeActionMenuSeparators(submenu) }
        if item.isSeparatorItem && previousWasSeparator {
            menu.removeItem(item)
        } else {
            previousWasSeparator = item.isSeparatorItem
        }
    }
    if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
}

@MainActor
public func installNativeMenuBar() {
    NativeActionMenu.shared.install()
}

@MainActor
final class NativeActionMenu: NSObject, NSMenuDelegate {
    static let shared = NativeActionMenu()
    private var statusItem: NSStatusItem?
    private var accessibilityObservation: NSObjectProtocol?
    private var appearanceObservation: NSKeyValueObservation?
    private var bindings = ActionMenuBindings(mode: nil)
    private var appearanceGate = MenuBarAppearanceGate()
    private var lastModePresentation: ModePresentation?
    private var lastIconState: (enabled: Bool, appearance: MenuBarIconAppearance, indicator: MenuBarIndicator, text: String, displays: [MenuBarDisplayIndicator], name: String, arrangement: WorkspaceLayoutName)?
    private var capturedRuleTarget: QuickFloatingRuleTarget?
    private var trayScrollMonitor: Any?
    private var lastTrayScrollSwitchAt = Date.distantPast

    func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        if let button = item.button {
            appearanceObservation = button.observe(\.effectiveAppearance, options: [.initial, .new]) { button, _ in
                Task { @MainActor in
                    let match = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) ?? .aqua
                    guard self.appearanceGate.accept(match) else { return }
                    WorkspaceSidebarPanel.menuBarColorScheme = match == .aqua ? .light : .dark
                    self.lastIconState = nil
                    self.updateIcon()
                    requestPublicStateUpdate()
                    WorkspaceSidebarPanel.refreshWallpaperContrast()
                }
            }
        }
        accessibilityObservation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.lastIconState = nil
                self?.updateIcon()
                requestPublicStateUpdate()
            }
        }
        observeIcon()
        // Scroll over the tray item cycles workspaces, as in other tray-based
        // window managers: observe-only (global monitors cannot consume the
        // event) and throttled so a trackpad flick switches once per notch run.
        trayScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let deltaY = event.deltaY
            Task { @MainActor in self?.handleTrayScroll(deltaY: deltaY) }
        }
    }

    private func handleTrayScroll(deltaY: CGFloat) {
        guard TrayMenuModel.shared.isEnabled, deltaY != 0,
              let window = statusItem?.button?.window,
              window.frame.contains(NSEvent.mouseLocation),
              Date().timeIntervalSince(lastTrayScrollSwitchAt) > 0.25
        else { return }
        lastTrayScrollSwitchAt = Date()
        let script = deltaY > 0 ? "workspace prev" : "workspace next"
        guard let token: RunSessionGuard = .isServerEnabled,
              case .cmd(let command) = parseCommand(script)
        else { return }
        Task { @MainActor in
            await runUnattendedLightSession(.menuBarButton, token, shouldSchedulePostRefresh: true) {
                _ = try? await [command].runCmdSeq(.defaultEnv, .emptyStdin)
            }
        }
    }

    /// Redraws the icon from what it shows, and again whenever any of that changes.
    private func observeIcon() {
        withObservationTracking { updateIcon() } onChange: { [weak self] in
            Task { @MainActor in self?.observeIcon() }
        }
    }

    private func updateIcon() {
        let model = TrayMenuModel.shared
        let state = (enabled: model.isEnabled, appearance: model.menuBarConfiguration.iconAppearance, indicator: model.menuBarConfiguration.indicator, text: model.menuBarWorkspaceIndicator, displays: model.menuBarDisplayIndicators, name: model.menuBarWorkspaceName, arrangement: model.menuBarWorkspaceArrangement)
        if let previous = lastIconState, previous.enabled == state.enabled, previous.appearance == state.appearance, previous.indicator == state.indicator, previous.text == state.text, previous.displays == state.displays, previous.name == state.name, previous.arrangement == state.arrangement, lastModePresentation == model.modePresentation { return }
        lastIconState = state
        lastModePresentation = model.modePresentation
        let mode = model.isEnabled ? model.modePresentation : nil
        let dark = statusItem?.button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = mode?.color(dark: dark, increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        let modeDescription = mode.map { " · Mode: \($0.name)" + ($0.escapeReturnsToMain ? " · Esc to exit" : "") } ?? ""
        let arrangementName = state.arrangement.rawValue.capitalized
        let arrangementDescription = " · \(arrangementName) layout"
        if model.isEnabled && state.indicator != .icon {
            statusItem?.length = NSStatusItem.variableLength
            if state.indicator == .allDisplays {
                // The layout glyph of the focused workspace stays beside the numbers.
                let glyph = menuBarIconImage(enabled: true, arrangement: state.arrangement,
                                             appearance: model.menuBarConfiguration.iconAppearance, keyboardTint: color)
                glyph?.size = NSSize(width: 18, height: 18)
                statusItem?.button?.image = glyph
                statusItem?.button?.imagePosition = .imageLeading
                statusItem?.button?.imageHugsTitle = true
            } else {
                statusItem?.button?.image = nil
            }
            let title = NSMutableAttributedString()
            if state.indicator == .allDisplays {
                // Breathing room between the glyph and the numbers.
                title.append(NSAttributedString(string: "\u{2009}", attributes: [.font: NSFont.systemFont(ofSize: 13)]))
            }
            if state.indicator == .allDisplays, state.displays.count > 1 {
                // The main display first, then the others as arranged. Compact, to take little of the
                // menu bar: the focused one larger and bold, the rest smaller, a thin dot between.
                for (index, display) in state.displays.enumerated() {
                    if index > 0 {
                        title.append(NSAttributedString(string: "\u{2009}·\u{2009}", attributes: [
                            .foregroundColor: NSColor.secondaryLabelColor,
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                        ]))
                    }
                    title.append(NSAttributedString(string: display.text, attributes: [
                        .foregroundColor: display.isFocused ? NSColor.labelColor : NSColor.secondaryLabelColor,
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: display.isFocused ? .bold : .regular),
                    ]))
                }
            } else {
                title.append(NSAttributedString(string: state.text, attributes: [.foregroundColor: NSColor.labelColor]))
            }
            if let mode, let color { title.append(NSAttributedString(string: " \u{00B7} \(mode.initial)", attributes: [.foregroundColor: color])) }
            statusItem?.button?.attributedTitle = title
            statusItem?.button?.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
            if state.indicator == .allDisplays, state.displays.count > 1 {
                let shown = state.displays.map(\.text).joined(separator: ", ")
                statusItem?.button?.toolTip = "WinMuxX · Workspaces \(shown) · Focused \(workspaceTitle(state.name))" + arrangementDescription + modeDescription
                statusItem?.button?.setAccessibilityLabel("WinMuxX, workspaces \(shown), focused \(workspaceTitle(state.name)), \(arrangementName) layout" + modeDescription)
                return
            }
            statusItem?.button?.toolTip = "WinMuxX · \(workspaceTitle(state.name)) · Focused display" + arrangementDescription + modeDescription
            statusItem?.button?.setAccessibilityLabel("WinMuxX, \(workspaceTitle(state.name)), focused display, \(arrangementName) layout" + modeDescription)
            return
        }
        statusItem?.length = NSStatusItem.squareLength
        statusItem?.button?.imagePosition = .imageOnly
        statusItem?.button?.attributedTitle = NSAttributedString(string: "")
        statusItem?.button?.setAccessibilityLabel(model.isEnabled ? "WinMuxX, \(arrangementName) layout" + modeDescription : "WinMuxX disabled")
        let image = menuBarIconImage(
            enabled: model.isEnabled,
            arrangement: state.arrangement,
            appearance: model.menuBarConfiguration.iconAppearance,
            keyboardTint: color,
        )
        image?.size = NSSize(width: 18, height: 18)
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = "WinMuxX" + arrangementDescription + modeDescription
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        bindings = ActionMenuBindings(mode: activeMode.flatMap { config.modes[$0] })
        capturedRuleTarget = focus.windowOrNil.flatMap { window -> QuickFloatingRuleTarget? in
            guard let app = window as? MacWindow, let bundleId = app.macApp.rawAppBundleId else { return nil }
            return QuickFloatingRuleTarget(window: app, focus: focus, bundleId: bundleId,
                pid: app.macApp.pid, launchDate: app.macApp.launchDate, workspaceId: focus.workspace.id)
        }
        menu.addItem(NSMenuItem(title: "WinMuxX · \(menuWorkspaceTitle(focus.workspace))", action: nil, keyEquivalent: ""))
        if activeMode != mainModeId {
            menu.addItem(NSMenuItem(title: "Mode: \(activeMode ?? "none")", action: nil, keyEquivalent: ""))
        }
        if !AXIsProcessTrusted() {
            menu.addItem(NSMenuItem(title: "⚠ Accessibility permission needed", action: nil, keyEquivalent: ""))
            menu.addItem(callbackItem("Open setup…", #selector(openSetupCheck)))
        }
        if TrayMenuModel.shared.shortcutHealth == .unavailable {
            menu.addItem(NSMenuItem(title: "⚠ Some keyboard shortcuts are unavailable", action: nil, keyEquivalent: ""))
            menu.addItem(callbackItem("View shortcut diagnostics…", #selector(openDiagnostics)))
        }
        let conflicts = runningOtherWindowManagers()
        if !conflicts.isEmpty {
            menu.addItem(NSMenuItem(title: "⚠ Other window managers: \(conflicts.joined(separator: ", "))", action: nil, keyEquivalent: ""))
            menu.addItem(callbackItem("Window management may conflict — view diagnostics…", #selector(openDiagnostics)))
        }
        menu.addItem(.separator())
        let arrangementMenu = NSMenu(title: "Arrange Windows")
        arrangementMenu.addItem(NSMenuItem(title: "Workspace Arrangement", action: nil, keyEquivalent: ""))
        for layout in WorkspaceLayoutName.allCases {
            let item = addCommand(layout.rawValue.capitalized, script: "workspace-layout \(layout.rawValue)", to: arrangementMenu)
            item?.image = MenuBarLayoutIcon.image(for: layout, monochrome: true)
            item?.state = focus.workspace.arrangement == layout ? .on : .off
        }
        arrangementMenu.addItem(.separator())
        addCommand("Balance Sizes", script: "balance-sizes", to: arrangementMenu)
        addCommand("Float / Tile Window", script: "layout floating tiling", to: arrangementMenu)
        addCommand("Fullscreen", script: "fullscreen", to: arrangementMenu)
        addCommand("Retile", script: "retile", to: arrangementMenu, requiresWindow: false)
        let arrangementItem = NSMenuItem(title: "Arrange Windows", action: nil, keyEquivalent: "")
        arrangementItem.submenu = arrangementMenu
        let commandsMenu = NSMenu(title: "Commands")
        let sections = addCommandsMenu(to: commandsMenu)
        if let groupItem = sections[.windowGroup], let groups = groupItem.submenu {
            commandsMenu.removeItem(groupItem)
            arrangementMenu.addItem(.separator())
            arrangementMenu.addItem(NSMenuItem(title: "Window Grouping", action: nil, keyEquivalent: ""))
            for item in groups.items {
                groups.removeItem(item)
                arrangementMenu.addItem(item)
            }
        }
        for section in [CommandMenuSection.joinWith, .resize, .swapWithMaster] {
            if let item = sections[section] {
                commandsMenu.removeItem(item)
                arrangementMenu.addItem(item)
            }
        }
        for section in [CommandMenuSection.workspaces, .sendWindow] {
            if let item = sections[section] {
                commandsMenu.removeItem(item)
                menu.addItem(item)
            }
        }
        menu.addItem(arrangementItem)
        menu.addItem(.separator())
        // Keep occasional switches and maintenance actions together.
        let commandsItem = NSMenuItem(title: "Commands", action: nil, keyEquivalent: "")
        commandsItem.submenu = commandsMenu
        menu.addItem(commandsItem)
        addSubmenu("Scratchpad", to: menu) { submenu in
            submenu.addItem(configToggleItem("Enable Scratchpad", isOn: config.scratchpadEnabled, #selector(toggleScratchpad)))
            submenu.addItem(.separator())
            let stashItem = addCommand("Stash Window", script: "scratchpad stash", to: submenu, requiresWindow: true)
            if !config.scratchpadEnabled { stashItem?.isEnabled = false }
            let toggleItem = addCommand("Toggle Scratchpad", script: "scratchpad toggle", to: submenu, requiresWindow: false)
            if !config.scratchpadEnabled || runtime.scratchpad.isEmpty { toggleItem?.isEnabled = false }
            let returnItem = addCommand("Return to Home Workspace", script: "scratchpad return", to: submenu, requiresWindow: false)
            if !config.scratchpadEnabled || runtime.scratchpad.isEmpty { returnItem?.isEnabled = false }
            let tileItem = addCommand("Tile Here", script: "scratchpad tile-here", to: submenu, requiresWindow: false)
            if !runtime.scratchpad.canTileHere(focus.workspace) { tileItem?.isEnabled = false }
        }
        menu.addItem(.separator())
        let recoverableCount = WindowRecoveryController.shared.recoverableEntries.count
        if recoverableCount > 0 {
            let item = callbackItem("Recover \(recoverableCount) Windows from Previous Session…", #selector(recoverWindows))
            item.isEnabled = !WindowRecoveryController.shared.isRecovering
            menu.addItem(item)
        }
        menu.addItem(callbackItem("About WinMuxX", #selector(showAbout)))
        let settingsItem = callbackItem("Settings…", #selector(openSettings))
        settingsItem.image = nil
        if #available(macOS 27.0, *) { settingsItem.preferredImageVisibility = .hidden }
        menu.addItem(settingsItem)
        menu.addItem(callbackItem("Check for Updates…", #selector(checkForUpdates)))
        menu.addItem(callbackItem("Keyboard Shortcuts…", #selector(openShortcutsSettings)))
        menu.addItem(callbackItem("Open Config…", #selector(openConfigFile)))
        menu.addItem(callbackItem("Diagnostics…", #selector(openDiagnostics)))
        _ = addCommand(TrayMenuModel.shared.isEnabled ? "Pause Window Management" : "Resume Window Management", script: "enable toggle", to: menu, requiresWindow: false, allowDisabled: true)
        menu.addItem(callbackItem("Quit WinMuxX", #selector(quit)))
        normalizeActionMenuSeparators(menu)
    }

    private enum CommandMenuSection {
        case workspaces, sendWindow, joinWith, resize, windowGroup, swapWithMaster
    }

    /// Return stable section references so labels can change independently of placement.
    private func addCommandsMenu(to menu: NSMenu) -> [CommandMenuSection: NSMenuItem] {
        var sections: [CommandMenuSection: NSMenuItem] = [:]
        switch focus.workspace.arrangement {
            case .master:
                sections[.swapWithMaster] = addCommand("Swap with Master", script: "swap-with-master", to: menu)
            case .dwindle, .tabbed, .scrolling:
                break
        }
        menu.addItem(.separator())
        if let target = capturedRuleTarget {
            let appName = target.window.macApp.name ?? "This App"
            menu.addItem(callbackItem("Always Float “\(appName)”…", #selector(alwaysFloatApp)))
            let titleRule = callbackItem("Float Windows by Title…", #selector(floatThisWindow))
            titleRule.isAlternate = true
            titleRule.keyEquivalentModifierMask = .option
            menu.addItem(titleRule)
            // A minimum learned for the app, which layout and Tabbed splits keep to, can be relearned
            // once the app allows smaller windows.
            let learned = target.window.minimumLayoutSize
            let minimum = learned != .zero ? learned : PersistedAppMinimums.shared.size(for: target.bundleId) ?? .zero
            if minimum != .zero {
                let size = [minimum.width, minimum.height].filter { $0 > 0 }.map { "\(Int($0))" }.joined(separator: " × ")
                menu.addItem(callbackItem("Forget Minimum Size of “\(appName)” (\(size) pt)", #selector(forgetAppMinimum)))
            }
        }
        addCommand("No Peek", script: "no-peek", to: menu, requiresWindow: false)?.state = InactiveWindowDimmer.shared.noPeek ? .on : .off
        menu.addItem(configToggleItem("Borders", isOn: config.windowBorders.enabled, #selector(toggleBorders)))
        menu.addItem(configToggleItem("Focus Follows Pointer", isOn: config.focusFollowsMouse, #selector(toggleFocusFollowsPointer)))
        menu.addItem(.separator())
        let searchWindows = callbackItem("Search Windows…", #selector(searchWindowsPalette))
        searchWindows.isEnabled = TrayMenuModel.shared.isEnabled
        menu.addItem(searchWindows)
        sections[.workspaces] = addSubmenu("Go to Workspace", to: menu) { submenu in
            let search = callbackItem("Search Workspaces…", #selector(searchWorkspaceNavigation))
            search.isEnabled = TrayMenuModel.shared.isEnabled
            submenu.addItem(search)
            submenu.addItem(.separator())
            addWorkspaceDestinations(to: submenu, command: ["workspace"], showsCurrent: true)
            submenu.addItem(.separator())
            addCommand("Previous", script: "workspace prev", to: submenu)
            addCommand("Next", script: "workspace next", to: submenu)
            addCommand("Back and Forth", script: "workspace-back-and-forth", to: submenu)
        }
        sections[.sendWindow] = addSubmenu("Send Window To", to: menu) { submenu in
            let search = callbackItem("Search Workspaces…", #selector(searchWindowDestinations))
            search.isEnabled = TrayMenuModel.shared.isEnabled && focus.windowOrNil?.nodeWorkspace != nil
            submenu.addItem(search)
            submenu.addItem(.separator())
            addWorkspaceDestinations(to: submenu, command: ["move-node-to-workspace"], showsCurrent: false)
            submenu.addItem(.separator())
            addCommand("Previous Workspace", script: "move-node-to-workspace prev", to: submenu)
            addCommand("Next Workspace", script: "move-node-to-workspace next", to: submenu)
            addSubmenu("Move and Follow", to: submenu) { follow in
                addWorkspaceDestinations(to: follow, command: ["move-node-to-workspace", "--focus-follows-window"], showsCurrent: false)
                follow.addItem(.separator())
                addCommand("Previous Workspace", script: "move-node-to-workspace --focus-follows-window prev", to: follow)
                addCommand("Next Workspace", script: "move-node-to-workspace --focus-follows-window next", to: follow)
            }
        }
        if sortedMonitors.count > 1 {
            addSubmenu("Display", to: menu) { submenu in
                addCommand("Focus Previous", script: "focus-monitor prev", to: submenu)
                addCommand("Focus Next", script: "focus-monitor next", to: submenu)
                submenu.addItem(.separator())
                for (index, monitor) in sortedMonitors.enumerated() {
                    addCommand("Move Window to \(monitor.name)", args: ["move-node-to-monitor", String(index + 1)], to: submenu)
                }
            }
        }
        menu.addItem(.separator())
        for (title, command) in [("Focus", "focus"), ("Move Window", "move")] {
            addDirectionalCommands(title, command: command, to: menu)
        }
        sections[.joinWith] = addDirectionalCommands("Join With", command: "join-with", to: menu)
        sections[.resize] = addSubmenu("Resize", to: menu) { submenu in
            for (title, script) in [("Wider", "resize width +50"), ("Narrower", "resize width -50"),
                                    ("Taller", "resize height +50"), ("Shorter", "resize height -50")] {
                addCommand(title, script: script, to: submenu)
            }
        }
        sections[.windowGroup] = addSubmenu("Window Group", to: menu) { submenu in
            for (title, script) in [("Tiles", "layout tiles"),
                                    ("Tabs", "layout tab-group")] {
                addCommand(title, script: script, to: submenu)
            }
            submenu.addItem(.separator())
            addCommand("Horizontal", script: "layout horizontal", to: submenu)
            addCommand("Vertical", script: "layout vertical", to: submenu)
            submenu.addItem(.separator())
            addCommand("Undo Layout Change", script: "undo-layout", to: submenu)
        }
        if config.modes.count > 1 {
            addSubmenu("Mode", to: menu) { submenu in
                for mode in config.modes.keys.sorted() {
                    let item = addCommand(mode, args: ["mode", mode], to: submenu)
                    item?.state = mode == activeMode ? .on : .off
                }
            }
        }
        menu.addItem(.separator())
        addCommand("Reload Config", script: "reload-config", to: menu, requiresWindow: false, allowDisabled: true)
        return sections
    }

    private func configToggleItem(_ title: String, isOn: Bool, _ action: Selector) -> NSMenuItem {
        let item = callbackItem(title, action)
        item.state = isOn ? .on : .off
        return item
    }

    @discardableResult
    private func addSubmenu(_ title: String, to menu: NSMenu, build: (NSMenu) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        submenu.autoenablesItems = false
        build(submenu)
        item.submenu = submenu
        menu.addItem(item)
        return item
    }

    @discardableResult
    private func addDirectionalCommands(_ title: String, command: String, to menu: NSMenu) -> NSMenuItem {
        addSubmenu(title, to: menu) { submenu in
            for direction in ["left", "down", "up", "right"] {
                addCommand(direction.capitalized, script: "\(command) \(direction)", to: submenu)
            }
        }
    }

    private func addWorkspaceDestinations(to menu: NSMenu, command: [String], showsCurrent: Bool) {
        let targets = menuWorkspaceTargets()
        for monitor in sortedMonitors {
            let rows = targets.filter { $0.workspace.workspaceMonitor.rect.topLeftCorner == monitor.rect.topLeftCorner }
            guard !rows.isEmpty else { continue }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let heading = NSMenuItem(title: monitor.name, action: nil, keyEquivalent: "")
            heading.isEnabled = false
            menu.addItem(heading)
            for (workspace, target) in rows {
                let item = addCommand(menuWorkspaceTitle(workspace), args: command + [target], to: menu)
                item?.state = showsCurrent && workspace === focus.workspace ? .on : .off
                // No per-item icon: the first window's app icon misidentifies the workspace.
            }
        }
    }

    @discardableResult
    private func addCommand(_ title: String, script: String, to menu: NSMenu, requiresWindow: Bool? = nil, allowDisabled: Bool = false) -> NSMenuItem? {
        guard case .cmd(let command) = parseCommand(script) else { return nil }
        return addCommand(title, command: command, to: menu, requiresWindow: requiresWindow, allowDisabled: allowDisabled)
    }

    @discardableResult
    private func addCommand(_ title: String, args: [String], to menu: NSMenu) -> NSMenuItem? {
        guard case .cmd(let command) = parseCommand(args) else { return nil }
        return addCommand(title, command: command, to: menu)
    }

    private func addCommand(_ title: String, command: any Command, to menu: NSMenu, requiresWindow: Bool? = nil, allowDisabled: Bool = false) -> NSMenuItem {
        let item = commandItem(title, commands: [command])
        let needsWindow = requiresWindow ?? menuCommandRequiresWindow(command)
        item.isEnabled = (allowDisabled || TrayMenuModel.shared.isEnabled) && (!needsWindow || focus.windowOrNil != nil)
        applyBindings(bindings.bindings(for: command), to: item)
        menu.addItem(item)
        return item
    }

    private func commandItem(_ title: String, commands: [any Command]) -> NSMenuItem {
        let displayTitle = title.count > 140 ? String(title.prefix(140)) + "…" : title
        let item = callbackItem(displayTitle, #selector(runCommand(_:)))
        item.representedObject = MenuCommandPayload(commands: commands)
        item.toolTip = title.count > 140 ? title : nil
        item.isEnabled = TrayMenuModel.shared.isEnabled && (!commands.contains(where: menuCommandRequiresWindow) || focus.windowOrNil != nil)
        return item
    }

    private func applyBindings(_ matches: [ActionMenuBinding], to item: NSMenuItem) {
        if matches.count == 1, let binding = matches.first, let key = binding.keyEquivalent {
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = binding.modifiers
        } else if !matches.isEmpty {
            item.title += "  [\(matches.map(\.notation).joined(separator: ", "))]"
        }
    }

    private func callbackItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func runCommand(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? MenuCommandPayload else { return }
        var environment = CmdEnv.defaultEnv
        if payload.commands.count == 1, payload.commands.first is CloseAllWindowsButCurrentCommand {
            environment = environment.withFocus(focus)
            let alert = NSAlert()
            alert.messageText = "Close other windows in this workspace?"
            alert.informativeText = "Applications may ask you to save unsaved changes. The focused window will stay open."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Close Other Windows")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        let commandEnvironment = environment
        Task {
            do {
                guard let token = RunSessionGuard.isServerEnabled(orIsEnableCommand: payload.commands.first) ?? (payload.commands.first is ReloadConfigCommand ? .forceRun : nil) else { return }
                try await runLightSession(.menuBarButton, token, shouldSchedulePostRefresh: !payload.commands.canSkipPostCommandRefresh) {
                    let result = try await payload.commands.runCmdSeq(commandEnvironment, .emptyStdin)
                    if result.exitCode != 0 {
                        MessageModel.shared.message = Message(description: "Menu Command Error", body: (result.stderr + result.stdout).joined(separator: "\n"))
                    }
                }
            } catch {
                MessageModel.shared.message = Message(description: "Menu Command Error", body: String(describing: error))
            }
        }
    }

    @objc private func searchWindowsPalette() {
        Task { await SwitcherPalettePanel.shared.toggle() }
    }

    @objc private func searchWorkspaceNavigation() {
        Task { await SwitcherPalettePanel.shared.showWorkspaceNavigation() }
    }

    @objc private func searchWindowDestinations() {
        guard let window = focus.windowOrNil else { return }
        Task { await SwitcherPalettePanel.shared.showWindowDestinations(for: window) }
    }

    @objc private func openSettings() {
        ShortcutSettingsModel.shared.requestWindowOpen()
    }

    @objc private func checkForUpdates() {
        AutomaticUpdates.checkForUpdates()
    }
    /// The standard panel reads name, icon, version and build from the bundle; an accessory
    /// app must activate first or the panel opens behind the frontmost app.
    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: aboutPanelCredits()])
    }
    @objc private func alwaysFloatApp() { createQuickFloatingRule(match: .application) }
    @objc private func forgetAppMinimum() {
        guard let target = capturedRuleTarget else { return }
        PersistedAppMinimums.shared.forget(target.bundleId)
        // A minimum learned this session but never saved is the window's own.
        target.window.resetLearnedMinimum()
        scheduleRefreshSession(.globalObserver("forgetAppMinimum"), optimisticallyPreLayoutWorkspaces: true)
    }
    @objc private func floatThisWindow() { createQuickFloatingRule(match: nil) }

    private func createQuickFloatingRule(match requestedMatch: QuickFloatingRuleMatch?) {
        guard let target = capturedRuleTarget else { return }
        Task { @MainActor in
            let title = (try? await target.window.title) ?? ""
            let selectedMatch: QuickFloatingRuleMatch
            if let requestedMatch { selectedMatch = requestedMatch }
            else {
                guard !title.isEmpty else {
                    showQuickRuleMessage("This window has no title", details: "A title rule needs a nonempty window title.")
                    return
                }
                let alert = NSAlert()
                alert.messageText = "Create a floating rule for this window?"
                alert.informativeText = "\(target.window.macApp.name ?? target.bundleId) · \(title)"
                let matchPicker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
                matchPicker.addItems(withTitles: ["Exact title", "Title starts with"])
                alert.accessoryView = matchPicker
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Create Rule")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                selectedMatch = matchPicker.indexOfSelectedItem == 1 ? .titlePrefix(title) : .exactTitle(title)
            }

            let configText: String
            do { configText = try ConfigFileStore.read(preferredEditableConfigUrl()) ?? "" }
            catch { showQuickRuleMessage("Could not read window rules", details: error.localizedDescription); return }
            if let conflict = QuickFloatingRuleDocument.conflict(in: configText, bundleId: target.bundleId,
                                                                  appName: target.window.macApp.name, title: title) {
                let details = conflict.actions.isEmpty ? "The earlier matching rule has no readable actions." : conflict.actions.joined(separator: " → ")
                let alert = NSAlert()
                alert.messageText = "An earlier window rule may match"
                alert.informativeText = "Rule \(conflict.ruleIndex + 1) runs first and stops further callbacks. Existing actions: \(details)"
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Open Configuration")
                if alert.runModal() == .alertSecondButtonReturn { openConfig() }
                return
            }

            let matchingWindows = MacWindow.allWindows.filter { $0.macApp.rawAppBundleId == target.bundleId }
            var matchingTitles: [String] = []
            for window in matchingWindows {
                let currentTitle = (try? await window.title) ?? ""
                guard !currentTitle.isEmpty else { continue }
                if QuickFloatingRuleDocument.matchesTitle(currentTitle, with: selectedMatch) { matchingTitles.append(currentTitle) }
            }
            let matchDescription: String
            switch selectedMatch {
                case .application: matchDescription = "all windows from this app"
                case .exactTitle(let value): matchDescription = "the exact title ‘\(value)’"
                case .titlePrefix(let value): matchDescription = "titles starting with ‘\(value)’"
            }
            let review = NSAlert()
            review.messageText = "Save floating rule?"
            review.informativeText = "App: \(target.window.macApp.name ?? target.bundleId) (\(target.bundleId))\nRule: \(matchDescription)\nCurrently matching windows: \(matchingTitles.isEmpty ? "none" : matchingTitles.joined(separator: ", "))"
            review.addButton(withTitle: "Cancel")
            review.addButton(withTitle: "Save Rule")
            guard review.runModal() == .alertSecondButtonReturn else { return }

            let rule = QuickFloatingRuleDocument.rule(bundleId: target.bundleId, match: selectedMatch)
            persistSettingsDocumentEdit(model: ShortcutSettingsModel.shared, settingIDs: ["on-window-detected"], onSaved: {
                guard target.isStillCurrent else {
                    self.showQuickRuleMessage("Rule saved", details: "The captured window changed before it could be floated. The rule will apply to future matching windows.")
                    return
                }
                guard case .cmd(let command) = parseCommand("layout floating") else { return }
                let environment = CmdEnv.defaultEnv.withFocus(target.focus)
                Task {
                    do {
                        let result = try await runLightSession(.menuBarButton, .forceRun, shouldSchedulePostRefresh: true) {
                            try await [command].runCmdSeq(environment, .emptyStdin)
                        }
                        if result.exitCode != 0 {
                            self.showQuickRuleMessage("Rule saved, but the window could not be floated",
                                                      details: result.stderr.joined(separator: "\n"))
                        }
                    } catch { self.showQuickRuleMessage("Rule saved, but the window could not be floated", details: error.localizedDescription) }
                }
            }, onFailure: { error in
                self.showQuickRuleMessage("Could not save floating rule", details: error.localizedDescription)
            }) { current in
                guard QuickFloatingRuleDocument.conflict(in: current, bundleId: target.bundleId,
                                                         appName: target.window.macApp.name, title: title) == nil else {
                    throw SettingsDisplayError("An earlier stopping window rule now matches. Review the rules before saving.")
                }
                return try QuickFloatingRuleDocument.adding(rule, to: current)
            }
        }
    }

    private func showQuickRuleMessage(_ title: String, details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.runModal()
    }
    @objc private func openConfig() {
        NSWorkspace.shared.open(findCustomConfigUrl().urlOrNil ?? ((try? ensureBootstrapConfigExistsIfNeeded()) ?? preferredEditableConfigUrl()))
    }
    @objc private func openDiagnostics() { DiagnosticsWindowController.shared.show() }
    @objc private func openSetupCheck() { openSettingsGeneralPage() }
    @objc private func openShortcutsSettings() { openSettingsPage(.shortcuts) }
    @objc private func openConfigFile() {
        do {
            _ = try ensureBootstrapConfigExistsIfNeeded()
            let url = preferredEditableConfigUrl()
            if !NSWorkspace.shared.open(url) {
                MessageModel.shared.message = Message(description: "Could not open config",
                                                      body: "No app could open \(url.path).")
            }
        } catch {
            MessageModel.shared.message = Message(description: "Could not open config",
                                                  body: error.localizedDescription)
        }
    }
    @objc private func toggleScratchpad() {
        persistMenuToggle(SettingsConfigEdit(section: nil, key: "scratchpad-enabled", renderedValue: config.scratchpadEnabled ? "false" : "true"))
    }

    @objc private func toggleBorders() {
        persistMenuToggle(SettingsConfigEdit(section: "borders", key: "enabled", renderedValue: config.windowBorders.enabled ? "false" : "true"))
    }
    @objc private func toggleFocusFollowsPointer() {
        persistMenuToggle(SettingsConfigEdit(section: nil, key: "focus-follows-mouse", renderedValue: config.focusFollowsMouse ? "false" : "true"))
    }
    /// Writes the configuration as the matching Settings control does, then reloads it.
    private func persistMenuToggle(_ edit: SettingsConfigEdit) {
        let id = [edit.section, edit.key].compactMap { $0 }.joined(separator: ".")
        persistSettingsDocumentEdit(model: ShortcutSettingsModel.shared, settingIDs: [id], onFailure: { error in
            self.showQuickRuleMessage("Could not save the setting", details: error.localizedDescription)
        }) { applyingSettingsConfigEdits([edit], to: $0) }
    }
    @objc private func recoverWindows() {
        let alert = NSAlert()
        alert.messageText = "Recover windows from a previous session?"
        alert.informativeText = "WinMuxX will pause tiling and restore their original positions and sizes. Windows whose app identity changed or whose original display is disconnected will be skipped."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Pause Tiling and Recover")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        Task {
            let report = await WindowRecoveryController.shared.recoverAfterCrash()
            MessageModel.shared.message = Message(description: "Window Recovery", body: report)
        }
    }
    @objc private func quit() { terminateApp() }

}

@MainActor
private struct QuickFloatingRuleTarget {
    let window: MacWindow
    let focus: LiveFocus
    let bundleId: String
    let pid: Int32
    let launchDate: Date?
    let workspaceId: WorkspaceId

    var isStillCurrent: Bool {
        var node: TreeNode? = window
        var currentWorkspace: Workspace?
        while let current = node {
            if let workspace = current as? Workspace { currentWorkspace = workspace; break }
            node = current.parent
        }
        guard MacWindow.allWindowsMap[window.windowId] === window,
              window.macApp.pid == pid, window.macApp.launchDate == launchDate,
              window.macApp.rawAppBundleId == bundleId, currentWorkspace?.id == workspaceId,
              !window.macApp.isTerminated else { return false }
        return true
    }
}

final class MenuCommandPayload {
    let commands: [any Command]
    init(commands: [any Command]) { self.commands = commands }
}

func menuCommandRequiresWindow(_ command: any Command) -> Bool {
    switch command {
        case is FocusCommand, is MoveCommand, is JoinWithCommand, is StackWithCommand,
             is SwapCommand, is ResizeCommand, is LayoutCommand, is WorkspaceLayoutCommand, is FullscreenCommand,
             is MoveNodeToWorkspaceCommand, is MoveNodeToMonitorCommand, is MoveNodeToProjectCommand,
             is SplitCommand, is CloseCommand, is CloseAllWindowsButCurrentCommand,
             is MacosNativeMinimizeCommand, is MacosNativeFullscreenCommand: true
        default: false
    }
}

@MainActor
func menuWorkspaceTargets() -> [(workspace: Workspace, target: String)] {
    workspaceCommandTargets()
}

@MainActor
func menuWorkspaceTitle(_ workspace: Workspace) -> String {
    workspaceTitle(workspaceDisplayName(workspace.name))
}

/// Credits under the version in the About panel: the fork, its upstream and the repository.
func aboutPanelCredits() -> NSAttributedString {
    let repository = "https://github.com/gfavaro/WinMuxX"
    let text = NSMutableAttributedString(
        string: "Personal fork by gfavaro of WinMux by Zimeng Xiong, MIT License.\n",
        attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor],
    )
    text.append(NSAttributedString(string: "github.com/gfavaro/WinMuxX", attributes: [
        .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
        .link: URL(string: repository)!,
    ]))
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
    return text
}
