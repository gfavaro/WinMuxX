import AppKit
import SwiftUI
import Common

struct ShortcutBehaviorSettingsView: View, SettingsPersisting {
    @Environment(\.settingsSearchTarget) private var searchTarget
    @State private var showsNormalization = false
    @State private var showsNewWindowMore = false
    @State private var showsWindowActions = false
    @State private var showsOrientation = false
    @State private var showsLoneWindows = false
    @State private var showsMaster = false
    @State private var showsScrolling = false
    @State private var showsFollowActivation = false
    @State private var showsTabOptions = false
    @State private var showsAdvancedLayout = false
    private var minimums = PersistedAppMinimums.shared
    var model: ShortcutSettingsModel
    var settingsModel: ShortcutSettingsModel { model }
    @SettingsDraft("window-tabs.enabled", load: { config.windowTabs.enabled }) private var tabEnabled: Bool
    @SettingsDraft("window-tabs.height", load: { config.windowTabs.height }) private var tabHeight: Int
    @SettingsDraft("master.size", load: { Int((config.master.size * 100).rounded()) }) private var masterSize: Int
    @SettingsDraft("scrolling.column-width", load: { Int((config.scrolling.columnWidth * 100).rounded()) }) private var scrollingColumnWidth: Int
    @SettingsDraft("scrolling.width-presets", load: { config.scrolling.widthPresets.map { String($0) }.joined(separator: ", ") }) private var scrollingWidthPresets: String
    @SettingsDraft("scrolling.edge-preview", load: { config.scrolling.edgePreview }) private var scrollingEdgePreview: Int
    @SettingsDraft("scrolling.center-focused-column", load: { config.scrolling.centerFocusedColumn }) private var scrollingCenter: ScrollingCenterMode
    @SettingsDraft("scrolling.minimap-enabled", load: { config.scrolling.minimapEnabled }) private var scrollingMinimap: Bool
    @SettingsDraft("master.side", load: { config.master.side }) private var masterSide: MasterSide
    @SettingsDraft("follow-app-activation.enabled", load: { config.followAppActivation.enabled }) private var followAppActivation: Bool
    @SettingsDraft("follow-app-activation.exclude-apps", load: { config.followAppActivation.excludeApps.joined(separator: ", ") }) private var followAppActivationExcluded: String
    @SettingsDraft("window-tabs.double-sided-windows", load: { config.windowTabs.doubleSidedWindows }) private var doubleSidedWindows: Bool
    @SettingsDraft("automatically-tile-new-windows", load: { config.automaticallyTileNewWindows }) private var automaticallyTileNewWindows: Bool
    @SettingsDraft("auto-add-new-windows-to-tab-group", load: { config.autoAddNewWindowsToTabGroup }) private var autoAddNewWindowsToTabGroup: Bool
    @SettingsDraft("enable-shake-to-toggle-tiling", load: { config.enableShakeToToggleTiling }) private var enableShakeToToggleTiling: Bool
    @SettingsDraft("automatically-unhide-macos-hidden-apps", load: { config.automaticallyUnhideMacosHiddenApps }) private var automaticallyUnhideMacosHiddenApps: Bool
    @SettingsDraft("default-root-container-layout", load: { config.defaultRootLayoutChoice }) private var defaultLayout: DefaultRootLayoutChoice
    @SettingsDraft("default-root-container-orientation", load: { config.defaultRootContainerOrientation }) private var defaultOrientation: DefaultContainerOrientation
    @SettingsDraft("enable-normalization-flatten-containers", load: { config.enableNormalizationFlattenContainers }) private var flattenContainers: Bool
    @SettingsDraft("enable-normalization-opposite-orientation-for-nested-containers", load: { config.enableNormalizationOppositeOrientationForNestedContainers }) private var normalizeNestedContainers: Bool
    @SettingsDraft("focus-follows-mouse", load: { config.focusFollowsMouse }) private var focusFollowsMouse: Bool
    @State private var confirmsForgetAllMinimums = false
    @State private var confirmsForgetApp: AppMinimumEvidence?
    @State private var fitIssues: [WorkspaceFitIssue] = []

    @SettingsDraft("fullscreen-height", load: { config.fullscreenHeight ?? 1.0 }) private var fullscreenHeight: Double
    @SettingsDraft("fullscreen-width", load: { config.fullscreenWidth ?? 1.0 }) private var fullscreenWidth: Double

    @SettingsDraft("window-actions-hold", load: { config.windowActionsHold }) private var windowActionsHold: WindowActionsHold

    var body: some View {
        SettingsScrollView {
            SettingsSection("New windows") {
                SettingsToggle(.automaticallyTileNewWindows, isOn: $automaticallyTileNewWindows, help: "Place new windows in the current tiled layout.") { persistRootBool("automatically-tile-new-windows", automaticallyTileNewWindows) }
                DisclosureGroup("More new-window options", isExpanded: $showsNewWindowMore) {
                SettingsToggle(.autoAddNewWindowsToTabGroup, isOn: $autoAddNewWindowsToTabGroup, help: "Keep new windows in the selected stack instead of creating a new tile.") { persistRootBool("auto-add-new-windows-to-tab-group", autoAddNewWindowsToTabGroup) }
                SettingsToggle(.automaticallyUnhideApps, isOn: $automaticallyUnhideMacosHiddenApps, help: "Restore apps macOS has hidden when they receive focus.") { persistRootBool("automatically-unhide-macos-hidden-apps", automaticallyUnhideMacosHiddenApps) }
                }
            }
            DisclosureGroup("Window actions", isExpanded: $showsWindowActions) {
                SettingsPicker("Hold to show window actions", id: "window-actions-hold", selection: $windowActionsHold,
                               help: "Show the hover bar on the window under the pointer or on the focused window.") {
                    Text("Off").tag(WindowActionsHold.off)
                    Text("Option + Shift").tag(WindowActionsHold.optionShift)
                    Text("Control + Shift").tag(WindowActionsHold.controlShift)
                    Text("Command + Shift").tag(WindowActionsHold.commandShift)
                } onChange: { persistRootString("window-actions-hold", windowActionsHold.rawValue) }
            }
            SettingsSection("Default layout") {
                SettingsPictogramPicker(title: SettingsControl.defaultLayout.title, id: SettingsControl.defaultLayout.id,
                    selection: $defaultLayout, options: [
                        .init(value: DefaultRootLayoutChoice.container(.dwindle), title: "Dwindle", pictogram: .dwindle),
                        .init(value: DefaultRootLayoutChoice.container(.master), title: "Master", pictogram: .master),
                        .init(value: DefaultRootLayoutChoice.container(.tiles), title: "Tiles", pictogram: .tiles),
                        .init(value: DefaultRootLayoutChoice.container(.tabGroup), title: "Tabbed", pictogram: .tabbed),
                        .init(value: DefaultRootLayoutChoice.scrolling, title: "Scrolling", pictogram: .scrolling),
                    ],
                    help: "Used for new workspaces. Dwindle splits the focused area for each new window; Master keeps one main window with the others beside it; Scrolling lays the windows out as a strip of columns.") {
                    persistRootString("default-root-container-layout", defaultLayout.rawValue)
                }
                SettingsDescription("Note: choosing Dwindle also updates existing tiled workspaces, not just new ones.")
                DisclosureGroup("Orientation", isExpanded: $showsOrientation) {
                SettingsPicker(.defaultOrientation, selection: $defaultOrientation, help: "Controls how new tiled containers split.") {
                    Text("Automatic").tag(DefaultContainerOrientation.auto)
                    Text("Horizontal").tag(DefaultContainerOrientation.horizontal)
                    Text("Vertical").tag(DefaultContainerOrientation.vertical)
                } onChange: { persistRootString("default-root-container-orientation", defaultOrientation.rawValue) }
                .pickerStyle(.segmented)
                }
            }
            SettingsLayoutSpacingSection(model: model)
            SettingsWorkspaceLayoutSection(model: model)
            DisclosureGroup("Lone windows and fullscreen", isExpanded: $showsLoneWindows) {
                HStack {
                    Text("Size preset")
                    Spacer()
                    Button("Full") { applySizePreset(width: 1, height: 1) }
                    Button("Wide") { applySizePreset(width: 0.75, height: 1) }
                    Button("Centered") { applySizePreset(width: 0.75, height: 0.85) }
                }
                SettingsStepper(.fullscreenWidth, value: Binding(
                    get: { Int((fullscreenWidth * 100).rounded()) },
                    set: { fullscreenWidth = Double($0) / 100 }), range: 10...100,
                    help: "Share of the available width for a lone tiled window or WinMuxX fullscreen. A display can use its own width on the Displays page, and that takes priority.", unit: "%") {
                    persistConfig(section: nil, key: "fullscreen-width", value: String(format: "%.2f", fullscreenWidth))
                }
                SettingsStepper(.fullscreenHeight, value: Binding(
                    get: { Int((fullscreenHeight * 100).rounded()) },
                    set: { fullscreenHeight = Double($0) / 100 }), range: 10...100,
                    help: "Share of available height for a lone tiled window or WinMuxX fullscreen.", unit: "%") {
                    persistConfig(section: nil, key: "fullscreen-height", value: String(format: "%.2f", fullscreenHeight))
                }
                Text("Applies after sidebar and outer gaps. Lone windows and fullscreen stay centered.")
                    .font(.callout).foregroundStyle(.secondary)
                if let width = focus.workspace.windowWidthSettings.fullscreenWidth {
                    Text("Current workspace: \(Int((width * 100).rounded()))% · \(focus.workspace.workspaceMonitor.name)")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("Current workspace uses the legacy aspect-ratio setting. Saving a width switches to percentage sizing.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Text("Resizing width keeps the window tiled. Changing height makes it floating and preserves the gesture’s size and position.")
                    .font(.callout).foregroundStyle(.secondary)

            }
            masterSettingsSection
            scrollingSettingsSection
            SettingsSection("Pointer focus") {
                SettingsToggle(.focusFollowsMouse, isOn: $focusFollowsMouse, help: "Focus the tiled window after the pointer rests over it.") {
                    persistRootBool("focus-follows-mouse", focusFollowsMouse)
                }
                Text("A delay of 0 focuses immediately. Mouse clicks and window manipulation always take priority.")
                    .font(.callout).foregroundStyle(.secondary)
                DisclosureGroup("Follow app activation", isExpanded: $showsFollowActivation) {
                SettingsToggle(.followAppActivation, isOn: $followAppActivation,
                    help: "When another app comes to the front (Dock, Cmd-Tab, a notification), focus follows it to its workspace. A floating window on a hidden workspace comes to the current one instead.") {
                    persistConfig(section: "follow-app-activation", key: "enabled", value: followAppActivation ? "true" : "false")
                }
                SettingsTextField("Apps not followed", id: "follow-app-activation.exclude-apps", text: $followAppActivationExcluded,
                    help: "Comma-separated bundle IDs whose activation leaves focus where it is, for example com.apple.finder.") {
                    persistConfig(section: "follow-app-activation", key: "exclude-apps", value: tomlCommaSeparatedStringArray(followAppActivationExcluded))
                }
                .disabled(!followAppActivation)
                }
            }
            SettingsSection("Mouse and trackpad") {
                ForEach(windowMouseGestures(shakeEnabled: config.enableShakeToToggleTiling, doubleSided: doubleSidedWindows), id: \.gesture) { item in
                    LabeledContent(item.gesture) { Text(item.effect).multilineTextAlignment(.trailing) }
                }
            }
            SettingsSection("Window tabs") {
                SettingsTabGroupPreview(enabled: tabEnabled)
                if !tabEnabled { Text("Tab strip height is available when Show tab strips is enabled.").font(.callout).foregroundStyle(.secondary) }
                SettingsToggle(.tabEnabled, isOn: $tabEnabled, help: "Display browser-like tabs for stacked windows.") { persistConfig(section: "window-tabs", key: "enabled", value: tabEnabled ? "true" : "false") }
                DisclosureGroup("Tab strip options", isExpanded: $showsTabOptions) {
                SettingsStepper("Tab strip height", id: "window-tabs.height", value: $tabHeight, range: 28...80, help: "Height of the tab bar, in tab groups and Tabbed workspaces, and of the zone at the top of a tab group that accepts a dragged window as a new tab.") { persistConfig(section: "window-tabs", key: "height", value: "\(tabHeight)") }
                .disabled(!tabEnabled)


                SettingsToggle("Double-sided windows", id: "window-tabs.double-sided-windows", isOn: $doubleSidedWindows, help: "Replace two-window tab strips with two sides. Option-click anywhere in the window or press Option-Tab to flip.") {
                    persistSettingsConfig(section: "window-tabs", key: "double-sided-windows",
                        renderedValue: doubleSidedWindows ? "true" : "false", model: model)
                }
                .disabled(!tabEnabled)
                Text("Option-click anywhere in the window or press Option-Tab to flip between two windows. Three or more windows use tabs. Show tab strips must be enabled. When it is off, groups use overlapping windows with offsets. The flip shows each window as a card with its app's icon and respects Reduce Motion.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                }
            }
            DisclosureGroup("Advanced layout", isExpanded: $showsAdvancedLayout) {
                DisclosureGroup("Minimum sizes and layout fit") {
                    learnedMinimumsSection
                    fitDiagnosticsSection
                }
                SettingsToggle(.shakeToToggleTiling, isOn: $enableShakeToToggleTiling, help: "Shake a window by its title bar to switch between floating and tiled.") { persistRootBool("enable-shake-to-toggle-tiling", enableShakeToToggleTiling) }
                DisclosureGroup("Container normalization", isExpanded: $showsNormalization) {
                SettingsToggle("Flatten matching containers", id: "enable-normalization-flatten-containers", isOn: $flattenContainers, help: "Simplify adjacent containers with the same layout orientation.") { persistRootBool("enable-normalization-flatten-containers", flattenContainers) }
                SettingsToggle("Normalize nested orientations", id: "enable-normalization-opposite-orientation-for-nested-containers", isOn: $normalizeNestedContainers, help: "Avoid nested tiled containers with the same orientation.") { persistRootBool("enable-normalization-opposite-orientation-for-nested-containers", normalizeNestedContainers) }
                }
            }

        }
        .navigationTitle("Windows & Layout")
        .onChange(of: searchTarget, initial: true) {
            guard let id = searchTarget?.id else { return }
            if [SettingsControl.flattenContainers.id, SettingsControl.normalizeNestedContainers.id].contains(id) {
                showsAdvancedLayout = true
                showsNormalization = true
            }
            if ["auto-add-new-windows-to-tab-group", "automatically-unhide-macos-hidden-apps"].contains(id) { showsNewWindowMore = true }
            if id == "window-actions-hold" { showsWindowActions = true }
            if id == "default-root-container-orientation" { showsOrientation = true }
            if ["fullscreen-width", "fullscreen-height"].contains(id) { showsLoneWindows = true }
            if id.hasPrefix("master.") { showsMaster = true }
            if id.hasPrefix("scrolling.") { showsScrolling = true }
            if id.hasPrefix("follow-app-activation.") { showsFollowActivation = true }
            if ["window-tabs.height", "window-tabs.double-sided-windows"].contains(id) { showsTabOptions = true }
            if id == "enable-shake-to-toggle-tiling" { showsAdvancedLayout = true }
        }
        .onAppear { refreshFitDiagnostics() }
        .onChange(of: minimums.revision) { refreshFitDiagnostics() }
        .confirmationDialog("Forget all learned minimum sizes?", isPresented: $confirmsForgetAllMinimums, titleVisibility: .visible) {
            Button("Forget All", role: .destructive) { minimums.forgetAll() }
        } message: {
            Text("WinMuxX will relearn app minimums from future resize attempts.")
        }
        .confirmationDialog("Forget this app's learned minimum size?", isPresented: Binding(
            get: { confirmsForgetApp != nil },
            set: { if !$0 { confirmsForgetApp = nil } }
        ), titleVisibility: .visible) {
            Button("Forget", role: .destructive) {
                if let evidence = confirmsForgetApp { minimums.forget(evidence.bundleId) }
                confirmsForgetApp = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let evidence = confirmsForgetApp {
                Text("\(minimumAppName(evidence.bundleId)) (\(evidence.bundleId)) will be tiled without its learned minimum until relearned.")
            }
        }

    }

    private var learnedMinimumsSection: some View {
        SettingsSection("Learned minimum sizes") {
            if minimums.snapshot.isEmpty {
                Text("No confirmed app minimum sizes have been saved.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(minimums.snapshot) { evidence in
                    HStack(spacing: 12) {
                        Image(nsImage: minimumAppIcon(evidence.bundleId))
                            .resizable().frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(minimumAppName(evidence.bundleId)).font(.body)
                            Text(evidence.bundleId).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(minimumSizeDescription(evidence.size)).font(.callout.monospacedDigit())
                            if !evidence.unknownAxes.isEmpty {
                                Text("Unknown \(evidence.unknownAxes.joined(separator: ", "))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Button("Forget") { confirmsForgetApp = evidence }
                            .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 4)
                }
                Button("Forget All…", role: .destructive) { confirmsForgetAllMinimums = true }
                    .padding(.top, 4)
            }
            Text("Only stable, confirmed resize refusals are saved. Forgetting an app also clears its current evidence and prevents an older saved snapshot from restoring it.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var fitDiagnosticsSection: some View {
        SettingsSection("Layout fit diagnostics") {
            if fitIssues.isEmpty {
                Text("No tiled group exceeds its available layout area.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(fitIssues) { issue in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tiled group minimum exceeds its layout area")
                            .font(.body)
                        Text("\(workspaceTitle(workspaceDisplayName(runtime.workspaces.workspaceById[issue.workspaceId]?.name ?? issue.workspaceId.rawValue))) · minimum \(minimumSizeDescription(issue.minimumSize)) · available \(minimumSizeDescription(issue.availableSize))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func refreshFitDiagnostics() {
        fitIssues = workspaceFitIssues(in: orderedWorkspacesForPresentation())
    }

    private var scrollingSettingsSection: some View {
        DisclosureGroup("Scrolling workspaces", isExpanded: $showsScrolling) {
            SettingsStepper("New column width", id: "scrolling.column-width", value: $scrollingColumnWidth, range: 10...100,
                help: "Share of the display a new column takes on the strip.", unit: "%") {
                persistConfig(section: "scrolling", key: "column-width", value: String(Double(scrollingColumnWidth) / 100))
            }
            SettingsTextField("Width presets", id: "scrolling.width-presets", text: $scrollingWidthPresets,
                help: "Ascending shares from 0.1 to 1 that Next and Previous Column Width step through, for example 0.3333333333333333, 0.5, 0.7, 1. Next wraps from the last back to the first.") {
                persistConfig(section: "scrolling", key: "width-presets", value: "[" + scrollingWidthPresets.split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ") + "]")
            }
            SettingsStepper("Edge preview", id: "scrolling.edge-preview", value: $scrollingEdgePreview, range: 0...40,
                help: "How much of a column off the display stays visible at its edge.", unit: "pt") {
                persistConfig(section: "scrolling", key: "edge-preview", value: "\(scrollingEdgePreview)")
            }
            SettingsPicker("Scroll to focus", id: "scrolling.center-focused-column", selection: $scrollingCenter,
                help: "How the strip scrolls when focus moves to a column: just far enough, centring it when it would be cut off, or always centring it.") {
                Text("Just enough").tag(ScrollingCenterMode.never)
                Text("Center when cut off").tag(ScrollingCenterMode.onOverflow)
                Text("Always center").tag(ScrollingCenterMode.always)
            } onChange: { persistConfig(section: "scrolling", key: "center-focused-column", value: "'\(scrollingCenter.rawValue)'") }
            SettingsToggle("Show the strip map", id: "scrolling.minimap-enabled", isOn: $scrollingMinimap,
                help: "A map of the strip's columns appears while you scroll it and with Toggle Strip Map; click a column to go to it, or drag it to reorder.") {
                persistConfig(section: "scrolling", key: "minimap-enabled", value: scrollingMinimap ? "true" : "false")
            }
        }
    }

    private var masterSettingsSection: some View {
        DisclosureGroup("Master workspaces", isExpanded: $showsMaster) {
            SettingsStepper("Main window size", id: "master.size", value: $masterSize, range: 10...90,
                help: "Share of the display the main window takes. Dragging the split changes it per workspace.", unit: "%") {
                persistConfig(section: "master", key: "size", value: String(Double(masterSize) / 100))
            }
            SettingsPicker("Main window side", id: "master.side", selection: $masterSide, help: "Where the main window sits; the stack takes the other side.") {
                Text("Left").tag(MasterSide.left)
                Text("Right").tag(MasterSide.right)
                Text("Top").tag(MasterSide.top)
                Text("Bottom").tag(MasterSide.bottom)
            } onChange: { persistConfig(section: "master", key: "side", value: "'\(masterSide.rawValue)'") }
        }
    }

    private func applySizePreset(width: Double, height: Double) {
        fullscreenWidth = width
        fullscreenHeight = height
        persistSettingsConfigEdits([
            .init(section: nil, key: "fullscreen-width", renderedValue: String(width)),
            .init(section: nil, key: "fullscreen-height", renderedValue: String(height)),
        ], model: model, draftIDs: ["fullscreen-width", "fullscreen-height"])
    }

}


private func minimumAppName(_ bundleId: String) -> String {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.localizedName
        ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId).flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String }
        ?? bundleId
}

private func minimumAppIcon(_ bundleId: String) -> NSImage {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: "Application") ?? NSImage(size: NSSize(width: 24, height: 24))
}

private func minimumSizeDescription(_ size: CGSize) -> String {
    let width = size.width == 0 ? "?" : String(Int(size.width.rounded()))
    let height = size.height == 0 ? "?" : String(Int(size.height.rounded()))
    return "\(width) × \(height)"
}

/// The pointer and trackpad gestures WinMuxX responds to, listed on Settings → Windows.
/// They have no controls of their own, so they were only discoverable from the README.
func windowMouseGestures(shakeEnabled: Bool, doubleSided: Bool) -> [(gesture: String, effect: String)] {
    var gestures: [(gesture: String, effect: String)] = [
        ("Drag a window onto another's middle", "Swap the two windows"),
        ("Drag onto another window's side", "Place it beside that window"),
        ("Drag onto another window's top strip", "Add it to that window's tabs"),
        ("Drag a tab out of its strip", "Take the window out of the group"),
        ("Drag a tiled window's edge", "Resize it and its neighbours"),
        ("Drag a window onto a sidebar workspace", "Move it to that workspace"),
        ("Rest the pointer on a tab group's top edge", "Open the hover bar"),
        ("Three-finger swipe up or down", "Switch workspace, when Workspace swipes is on"),
        ("Three-finger swipe left or right", "Scroll a Scrolling workspace's strip"),
    ]
    if doubleSided { gestures.insert(("Option-click a two-window group", "Flip to the other window"), at: 6) }
    if shakeEnabled { gestures.insert(("Shake a window while dragging it", "Toggle floating and tiling"), at: 6) }
    return gestures
}
