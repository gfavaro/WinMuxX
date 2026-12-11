import SwiftUI

struct SettingsSearchDestination: Equatable {
    let id: String
    let request = UUID()
}

/// One selection for every sidebar row. Control results used to be plain buttons beside the
/// page links, so arrow keys and Tab skipped them and Return in the search field did nothing.
enum SettingsSidebarSelection: Hashable {
    case page(SettingsSidebarItem)
    case control(SettingsControl)
}

/// What Return in the search field opens: the first control result, otherwise the first page.
func settingsSearchSubmitSelection(controls: [SettingsControl], pages: [SettingsSidebarItem]) -> SettingsSidebarSelection? {
    if let control = controls.first { return .control(control) }
    return pages.first.map { .page($0) }
}

/// Emitted by the requested field during SwiftUI's layout preference pass.
struct SettingsSearchReadyKey: PreferenceKey {
    static let defaultValue: SettingsSearchDestination? = nil
    static func reduce(value: inout SettingsSearchDestination?, nextValue: () -> SettingsSearchDestination?) {
        if let next = nextValue() { value = next }
    }
}

extension EnvironmentValues {
    @Entry var settingsSearchTarget: SettingsSearchDestination? = nil
}

/// Shared by the page controls and their direct search results.
enum SettingsControl: String, CaseIterable, Identifiable {
    case startWorkspacesOnMain = "start-workspaces-on-main-monitor"
    case startAtLogin = "start-at-login"
    case noopBeep = "noop-beep"
    case autoReloadConfig = "auto-reload-config"
    case appearance = "appearance"
    case chromeStyle = "workspace-sidebar.chrome-style"
    case menuBarIndicator = "menu-bar.indicator"
    case glideEnabled = "animations.enabled"
    case glideDuration = "animations.duration-ms"
    case bordersEnabled = "borders.enabled"
    case borderOrder = "borders.order"
    case dimInactive = "dimming.inactive-windows"
    case sidebarEnabled = "workspace-sidebar.enabled"
    case sidebarDisplayMode = "workspace-sidebar.display-mode"
    case sidebarPosition = "workspace-sidebar.position"
    case showClock = "workspace-sidebar.show-clock"
    case clockDetail = "workspace-sidebar.clock-detail"
    case automaticallyTileNewWindows = "automatically-tile-new-windows"
    case autoAddNewWindowsToTabGroup = "auto-add-new-windows-to-tab-group"
    case automaticallyUnhideApps = "automatically-unhide-macos-hidden-apps"
    case defaultLayout = "default-root-container-layout"
    case defaultOrientation = "default-root-container-orientation"
    case fullscreenHeight = "fullscreen-height"
    case windowActionsHold = "window-actions-hold"
    case windowActionsDelay = "window-actions-delay-ms"
    case fullscreenWidth = "fullscreen-width"
    case workspaceSwipes = "workspace-swipe.enabled"
    case focusFollowsMouse = "focus-follows-mouse"
    case followAppActivation = "follow-app-activation.enabled"
    case tabEnabled = "window-tabs.enabled"
    case shakeToToggleTiling = "enable-shake-to-toggle-tiling"
    case sidebarMenuBarBackground = "workspace-sidebar.menu-bar-background"
    case sidebarFocusFilter = "workspace-sidebar.enable-focus"
    case sidebarWidth = "workspace-sidebar.width"
    case sidebarCollapsedWidth = "workspace-sidebar.collapsed-width"
    case sidebarHeightMode = "workspace-sidebar.height-mode"
    case followAppActivationExcluded = "follow-app-activation.exclude-apps"
    case tabHeight = "window-tabs.height"
    case doubleSidedWindows = "window-tabs.double-sided-windows"
    case scrollingColumnWidth = "scrolling.column-width"
    case scrollingWidthPresets = "scrolling.width-presets"
    case scrollingEdgePreview = "scrolling.edge-preview"
    case scrollingCenter = "scrolling.center-focused-column"
    case scrollingMinimap = "scrolling.minimap-enabled"
    case masterSize = "master.size"
    case masterSide = "master.side"
    case menuBarIconAppearance = "menu-bar.icon-appearance"
    case inactiveBorderColor = "borders.inactive-color"
    case accentColor = "accent-color"
    case gapInnerHorizontal = "gaps.inner.horizontal"
    case gapInnerVertical = "gaps.inner.vertical"
    case gapOuterLeft = "gaps.outer.left"
    case gapOuterRight = "gaps.outer.right"
    case gapOuterTop = "gaps.outer.top"
    case gapOuterBottom = "gaps.outer.bottom"
    case afterStartupCommand = "after-startup-command"
    case execOnWorkspaceChange = "exec-on-workspace-change"
    case onFocusChanged = "on-focus-changed"
    case onFocusedMonitorChanged = "on-focused-monitor-changed"
    case onDisplayChanged = "on-display-changed"
    case onModeChanged = "on-mode-changed"
    case borderWidth = "borders.width"
    case activeBorderColor = "borders.active-color"
    case borderExclusions = "borders.exclude-apps"
    case flattenContainers = "enable-normalization-flatten-containers"
    case normalizeNestedContainers = "enable-normalization-opposite-orientation-for-nested-containers"
    case persistentWorkspaces = "persistent-workspaces"
    case shortcutsPreset = "shortcuts-preset"
    case modifierAlt = "modifiers.alt"
    case modifierCmd = "modifiers.cmd"
    case modifierCtrl = "modifiers.ctrl"
    case modifierShift = "modifiers.shift"

    var id: String { rawValue }

    var title: String {
        switch self {
            case .startWorkspacesOnMain: "Start workspaces on main display"
            case .startAtLogin: "Start at login"
            case .noopBeep: "Beep for no-op shortcuts"
            case .autoReloadConfig: "Reload config when it changes"
            case .appearance: "Theme"
            case .chromeStyle: "Shared appearance"
            case .menuBarIndicator: "Menu bar indicator"
            case .glideEnabled: "Glide windows"
            case .glideDuration: "Glide duration"
            case .bordersEnabled: "Show window borders"
            case .borderOrder: "Border placement"
            case .dimInactive: "Dim inactive windows"
            case .sidebarEnabled: "Show sidebar"
            case .sidebarDisplayMode: "Sidebar display"
            case .sidebarPosition: "Sidebar position"
            case .showClock: "Show clock"
            case .clockDetail: "Clock detail"
            case .automaticallyTileNewWindows: "Tile new windows automatically"
            case .autoAddNewWindowsToTabGroup: "Add new windows to the current tab group"
            case .automaticallyUnhideApps: "Unhide macOS-hidden apps"
            case .defaultLayout: "Root layout"
            case .defaultOrientation: "Root orientation"
            case .fullscreenHeight: "Fullscreen height"
            case .fullscreenWidth: "Fullscreen width"
            case .workspaceSwipes: "Workspace gesture"
            case .focusFollowsMouse: "Focus windows under the pointer"
            case .windowActionsHold: "Hold to show window actions"
            case .windowActionsDelay: "Window actions hover delay"
            case .followAppActivation: "Follow app activation"
            case .tabEnabled: "Show tab strips"
            case .shakeToToggleTiling: "Shake to toggle tiling"
            case .sidebarMenuBarBackground: "Show background"
            case .sidebarFocusFilter: "Show focused-display filter"
            case .sidebarWidth: "Expanded sidebar size"
            case .sidebarCollapsedWidth: "Collapsed sidebar size"
            case .sidebarHeightMode: "Sidebar height"
            case .followAppActivationExcluded: "Apps not followed"
            case .tabHeight: "Tab strip height"
            case .doubleSidedWindows: "Double-sided windows"
            case .scrollingColumnWidth: "New column width"
            case .scrollingWidthPresets: "Width presets"
            case .scrollingEdgePreview: "Edge preview"
            case .scrollingCenter: "Scroll to focus"
            case .scrollingMinimap: "Show the strip map"
            case .masterSize: "Main window size"
            case .masterSide: "Main window side"
            case .menuBarIconAppearance: "Icon appearance"
            case .inactiveBorderColor: "Other window color"
            case .accentColor: "Accent color"
            case .gapInnerHorizontal: "Inner horizontal gap"
            case .gapInnerVertical: "Inner vertical gap"
            case .gapOuterLeft: "Outer left gap"
            case .gapOuterRight: "Outer right gap"
            case .gapOuterTop: "Outer top gap"
            case .gapOuterBottom: "Outer bottom gap"
            case .afterStartupCommand: "After startup"
            case .execOnWorkspaceChange: "On workspace change"
            case .onFocusChanged: "On focus change"
            case .onFocusedMonitorChanged: "On focused monitor change"
            case .onDisplayChanged: "On display change"
            case .onModeChanged: "On mode change"
            case .borderWidth: "Border width"
            case .activeBorderColor: "Active border color"
            case .borderExclusions: "Border-excluded apps"
            case .flattenContainers: "Flatten matching containers"
            case .normalizeNestedContainers: "Normalize nested orientations"
            case .persistentWorkspaces: "Persistent workspaces"
            case .shortcutsPreset: "Shortcuts preset"
            case .modifierAlt: "Alt modifier side"
            case .modifierCmd: "Command modifier side"
            case .modifierCtrl: "Control modifier side"
            case .modifierShift: "Shift modifier side"
        }
    }

    var page: SettingsSidebarItem {
        switch self {
            case .startWorkspacesOnMain, .startAtLogin, .autoReloadConfig, .noopBeep: .general
            case .appearance, .chromeStyle, .menuBarIndicator, .glideEnabled, .glideDuration, .bordersEnabled, .borderOrder, .dimInactive: .appearance
            case .sidebarEnabled, .sidebarDisplayMode, .sidebarPosition, .showClock, .clockDetail: .sidebar
            case .automaticallyTileNewWindows, .autoAddNewWindowsToTabGroup, .automaticallyUnhideApps, .defaultLayout, .defaultOrientation, .fullscreenWidth, .fullscreenHeight, .windowActionsHold, .windowActionsDelay, .focusFollowsMouse, .followAppActivation, .tabEnabled, .shakeToToggleTiling: .windows
            case .sidebarWidth, .sidebarCollapsedWidth, .sidebarHeightMode: .sidebar
            case .tabHeight, .doubleSidedWindows, .scrollingColumnWidth, .scrollingEdgePreview, .scrollingCenter, .scrollingMinimap, .masterSize, .masterSide: .windows
            case .menuBarIconAppearance, .inactiveBorderColor, .accentColor: .appearance
            case .workspaceSwipes: .workspaces
            case .gapInnerHorizontal, .gapInnerVertical, .gapOuterLeft, .gapOuterRight, .gapOuterTop, .gapOuterBottom: .windows
            case .afterStartupCommand, .execOnWorkspaceChange, .onFocusChanged, .onFocusedMonitorChanged, .onDisplayChanged, .onModeChanged: .automation
            case .borderWidth, .activeBorderColor: .appearance
            case .flattenContainers, .normalizeNestedContainers: .windows
            case .persistentWorkspaces: .workspaces
            case .shortcutsPreset, .modifierAlt, .modifierCmd, .modifierCtrl, .modifierShift: .shortcuts
            case .followAppActivationExcluded, .scrollingWidthPresets, .borderExclusions,
                 .sidebarMenuBarBackground, .sidebarFocusFilter: .configuration
        }
    }

    /// For TOML-only controls (Tier C in docs/SETTINGS_TIERING.md): the
    /// Config & Reference section that documents the key. Search for these
    /// controls lands there instead of on a GUI control.
    var referenceSectionID: String? {
        switch self {
            case .followAppActivationExcluded, .scrollingWidthPresets: "windows"
            case .borderExclusions: "appearance"
            case .sidebarMenuBarBackground, .sidebarFocusFilter: "sidebar"
            default: nil
        }
    }
}

func settingsControlSearchResults(_ query: String) -> [SettingsControl] {
    let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !terms.isEmpty else { return [] }
    return SettingsControl.allCases.filter { result in
        let text = "\(result.title) \(result.id) \(result.page.label)"
        return terms.allSatisfy { text.localizedStandardContains($0) }
    }
}

/// A match against the user's own bindings (Settings › Shortcuts › Your
/// shortcuts), which are dynamic and so have no SettingsControl case.
struct SettingsCustomShortcutHit: Identifiable, Hashable {
    let notation: String
    let command: String
    let isTap: Bool
    let modeName: String?

    var id: String { "\(modeName ?? "main"):\(isTap ? "tap" : "binding"):\(notation)" }
}

@MainActor
func settingsCustomShortcutSearchResults(_ query: String, model: ShortcutSettingsModel) -> [SettingsCustomShortcutHit] {
    let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !terms.isEmpty else { return [] }
    let hits = (model.customBindings(kind: .chord).map { SettingsCustomShortcutHit(notation: $0.notation, command: $0.command, isTap: false, modeName: nil) }
        + model.customBindings(kind: .tap).map { SettingsCustomShortcutHit(notation: $0.notation, command: $0.command, isTap: true, modeName: nil) }
        + model.modeInfos().flatMap { info in
            info.chords.map { SettingsCustomShortcutHit(notation: $0.notation, command: $0.command, isTap: false, modeName: info.name) }
                + info.taps.map { SettingsCustomShortcutHit(notation: $0.notation, command: $0.command, isTap: true, modeName: info.name) }
        })
    return hits.filter { hit in
        let text = "\(displayBindingNotation(hit.notation)) \(hit.notation) \(hit.command)"
        return terms.allSatisfy { text.localizedStandardContains($0) }
    }
    .prefix(8)
    .map { $0 }
}


/// Build the reference inventory once for all destinations in this query.
@MainActor
func settingsPageSearchResults(_ query: String, pages: [SettingsSidebarItem]) -> [SettingsSidebarItem] {
    let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !terms.isEmpty else { return pages }
    let references = Dictionary(grouping: configurationReferenceSections) { $0.pane ?? .configuration }
    return pages.filter { page in
        let referenceText = (references[page] ?? []).map {
            "\($0.title) \($0.description) \($0.defaults ?? "") \($0.example ?? "")"
        }
        let text = ([page.label] + referenceText + page.searchAliases).joined(separator: " ")
        return terms.allSatisfy { text.localizedStandardContains($0) }
    }
}
