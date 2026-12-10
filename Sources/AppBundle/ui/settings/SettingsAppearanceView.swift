import SwiftUI

struct ShortcutAppearanceSettingsView: View, SettingsPersisting {
    @Environment(\.settingsSearchTarget) private var searchTarget
    @State private var showsBorderExclusions = false
    @State private var showsMenuBar = false
    @State private var showsMotion = false
    @State private var showsBorderOptions = false
    @State private var showsDimming = false
    var model: ShortcutSettingsModel
    var settingsModel: ShortcutSettingsModel { model }
    @SettingsDraft("appearance", load: { config.appearance }) private var appearance: AppAppearance
    @SettingsDraft("menu-bar.indicator", load: { config.menuBar.indicator }) private var menuBarIndicator: MenuBarIndicator
    @SettingsDraft("menu-bar.icon-appearance", load: { config.menuBar.iconAppearance }) private var menuBarIconAppearance: MenuBarIconAppearance
    @SettingsDraft("workspace-sidebar.chrome-style", load: { config.workspaceSidebar.chromeStyle }) private var chromeStyle: ChromeStyle
    @SettingsDraft("workspace-sidebar.solid-chrome-color", load: { config.workspaceSidebar.solidChromeColor }) private var solidChromeColor: ChromeSolidColor
    @SettingsDraft("workspace-sidebar.solid-chrome-custom-color", load: { config.workspaceSidebar.solidChromeCustomColor }) private var solidChromeCustomColor: String
    @SettingsDraft("animations.enabled", load: { config.animations.enabled }) private var glideEnabled: Bool
    @SettingsDraft("dimming.inactive-windows", load: { Int((config.dimming.inactiveWindows * 100).rounded()) }) private var dimInactive: Int
    @SettingsDraft("animations.duration-ms", load: { min(max(config.animations.durationMs, 50), 1000) }) private var glideDurationMs: Int
    @SettingsDraft("borders.enabled", load: { config.windowBorders.enabled }) private var bordersEnabled: Bool
    @SettingsDraft("borders.width", load: { config.windowBorders.width }) private var borderWidth: Double
    @SettingsDraft("borders.active-color", load: { config.windowBorders.activeColor }) private var activeBorderColor: String
    @SettingsDraft("borders.inactive-color", load: { config.windowBorders.inactiveColor }) private var inactiveBorderColor: String
    @SettingsDraft("borders.order", load: { config.windowBorders.order }) private var borderOrder: WindowBorderOrder
    @SettingsDraft("borders.exclude-apps", load: { config.windowBorders.excludeApps.joined(separator: ", ") }) private var excludedBorderApps: String

    var body: some View {
        SettingsScrollView {
            SettingsSection("Shared style") {
                SettingsPicker(.appearance, selection: $appearance,
                               help: "Apply System, Light or Dark to WinMuxX windows, the sidebar, palette and tab groups.") {
                    Text("System").tag(AppAppearance.system)
                    Text("Light").tag(AppAppearance.light)
                    Text("Dark").tag(AppAppearance.dark)
                } onChange: { persist(nil, "appearance", "'\(appearance.rawValue)'") }

                SettingsPicker(.chromeStyle, selection: $chromeStyle,
                               help: "Choose the shared appearance for the sidebar, tab groups and switcher.") {
                    Text("Liquid Glass").tag(ChromeStyle.liquidGlass)
                    Text("Solid color").tag(ChromeStyle.solid)
                } onChange: { persist("workspace-sidebar", "chrome-style", "'\(chromeStyle.rawValue)'") }
                if chromeStyle == .solid {
                    SettingsSolidColorPalette(
                        selection: $solidChromeColor,
                        customColor: $solidChromeCustomColor,
                        isEnabled: true,
                        onSelectionChange: { persist("workspace-sidebar", "solid-chrome-color", "'\(solidChromeColor.rawValue)'") },
                        onCustomColorChange: { persist("workspace-sidebar", "solid-chrome-custom-color", "'\(solidChromeCustomColor)'") },
                    )
                }

            }
            SettingsSection("Accent") {
                SettingsAccentColorRow(model: model)
            }
            DisclosureGroup("Menu bar", isExpanded: $showsMenuBar) {
                SettingsPicker(.menuBarIndicator, selection: $menuBarIndicator,
                               help: "Workspace follows the focused display: label initial when named, workspace number otherwise. All displays lists every display's workspace, the main display first, with the focused one in bold.") {
                    Text("Icon").tag(MenuBarIndicator.icon)
                    Text("Workspace").tag(MenuBarIndicator.workspace)
                    Text("All displays").tag(MenuBarIndicator.allDisplays)
                } onChange: {
                    persist("menu-bar", "indicator", "'\(menuBarIndicator.rawValue)'")
                }
                if menuBarIndicator == .icon {
                    SettingsPicker("Icon appearance", id: "menu-bar.icon-appearance", selection: $menuBarIconAppearance,
                                   help: "The icon shows the focused workspace layout. Color uses the system accent; monochrome follows the menu bar. Keyboard modes tint either icon.") {
                        ForEach(MenuBarIconAppearance.allCases) { appearance in
                            Text(appearance.title).tag(appearance)
                        }
                    } onChange: {
                        persist("menu-bar", "icon-appearance", "'\(menuBarIconAppearance.rawValue)'")
                    }
                }
            }



            DisclosureGroup("Window motion", isExpanded: $showsMotion) {
                SettingsToggle(.glideEnabled, isOn: $glideEnabled,
                               help: "Animate windows as they move into their layout tiles. Reduce Motion disables the glide.") {
                    persist("animations", "enabled", glideEnabled ? "true" : "false")
                }
                SettingsStepper(.glideDuration, value: $glideDurationMs, range: 50...1000,
                                help: "Duration of the window glide. Lower values are faster.", unit: "ms") {
                    persist("animations", "duration-ms", "\(glideDurationMs)")
                }
                .disabled(!glideEnabled)
            }
            SettingsSection("Window borders") {
                SettingsBorderPreview(enabled: bordersEnabled, width: borderWidth, activeColor: activeBorderColor,
                    inactiveColor: inactiveBorderColor, order: borderOrder, dimPercent: dimInactive)
                SettingsToggle(.bordersEnabled, isOn: $bordersEnabled, help: "Draw a border around each visible managed window.") {
                    persist("borders", "enabled", bordersEnabled ? "true" : "false")
                }
                DisclosureGroup("Border options", isExpanded: $showsBorderOptions) {
                SettingsDoubleStepper(title: "Border width", value: $borderWidth, range: 0...20, step: 0.5, help: "Width in points; zero hides the border.") {
                    persist("borders", "width", String(borderWidth))
                }
                .disabled(!bordersEnabled)
                SettingsBorderColor("Focused window color", id: "borders.active-color", text: $activeBorderColor, offersAccent: true) {
                    persist("borders", "active-color", "'\(activeBorderColor)'")
                }
                .disabled(!bordersEnabled)
                SettingsBorderColor("Other window color", id: "borders.inactive-color", text: $inactiveBorderColor) {
                    persist("borders", "inactive-color", "'\(inactiveBorderColor)'")
                }
                .disabled(!bordersEnabled)
                SettingsPicker(.borderOrder, selection: $borderOrder, help: "Draw the border behind or over the window.") {
                    Text("Behind").tag(WindowBorderOrder.below)
                    Text("In front").tag(WindowBorderOrder.above)
                } onChange: {
                    persist("borders", "order", "'\(borderOrder.rawValue)'")
                }
                .disabled(!bordersEnabled)
                DisclosureGroup("App exclusions", isExpanded: $showsBorderExclusions) {
                    SettingsTextField("Excluded app bundle IDs", id: "borders.exclude-apps", text: $excludedBorderApps, help: "Comma-separated bundle IDs, for example com.apple.finder.") {
                        persist("borders", "exclude-apps", tomlCommaSeparatedStringArray(excludedBorderApps))
                    }
                }
                }
            }
            DisclosureGroup("Dimming", isExpanded: $showsDimming) {
                SettingsStepper(.dimInactive, value: $dimInactive, range: 0...80,
                    help: "Darken every window except the focused one by this much. 0 turns it off. No Peek, in the menu, darkens and blurs them fully.", unit: "%") {
                    persist("dimming", "inactive-windows", String(Double(dimInactive) / 100))
                }
            }
        }
        .navigationTitle("Appearance")
        .onChange(of: searchTarget, initial: true) {
            guard let id = searchTarget?.id else { return }
            if id == SettingsControl.borderExclusions.id {
                showsBorderOptions = true
                showsBorderExclusions = true
            }
            if id.hasPrefix("menu-bar.") { showsMenuBar = true }
            if id.hasPrefix("animations.") { showsMotion = true }
            if ["borders.width", "borders.active-color", "borders.inactive-color", "borders.order"].contains(id) { showsBorderOptions = true }
            if id.hasPrefix("dimming.") { showsDimming = true }
        }
    }


}
