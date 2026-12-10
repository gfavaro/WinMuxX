import SwiftUI

struct ShortcutSidebarSettingsView: View, SettingsPersisting {
    var model: ShortcutSettingsModel
    var settingsModel: ShortcutSettingsModel { model }
    @Environment(\.settingsSearchTarget) private var searchTarget
    @State private var showsRailOptions = false
    @State private var showsSidebarContent = false
    @SettingsDraft("workspace-sidebar.enabled", load: { config.workspaceSidebar.enabled }) private var sidebarEnabled: Bool
    @SettingsDraft("workspace-sidebar.display-mode", load: { SettingsSidebarDisplayMode(config.workspaceSidebar) }) private var sidebarDisplayMode: SettingsSidebarDisplayMode
    @SettingsDraft("workspace-sidebar.show-clock", load: { config.workspaceSidebar.showClock }) private var showClock: Bool
    @SettingsDraft("workspace-sidebar.show-seconds", load: { config.workspaceSidebar.showSeconds }) private var showSeconds: Bool
    @SettingsDraft("workspace-sidebar.show-date", load: { config.workspaceSidebar.showDate }) private var showDate: Bool
    @SettingsDraft("workspace-sidebar.show-weekday", load: { config.workspaceSidebar.showWeekday }) private var showWeekday: Bool
    @SettingsDraft("workspace-sidebar.width", load: { config.workspaceSidebar.width }) private var sidebarWidth: Int
    @SettingsDraft("workspace-sidebar.collapsed-width", load: { config.workspaceSidebar.collapsedWidth }) private var collapsedWidth: Int
    @SettingsDraft("workspace-sidebar.position", load: { config.workspaceSidebar.position }) private var sidebarPosition: WorkspaceSidebarPosition
    @SettingsDraft("workspace-sidebar.height-mode", load: { config.workspaceSidebar.heightMode ?? .standard }) private var sidebarHeightMode: WorkspaceSidebarHeightMode


    var body: some View {
        SettingsScrollView {
            SettingsSection("Sidebar") {
                SettingsToggle(.sidebarEnabled, isOn: $sidebarEnabled, help: "Show the workspace rail on configured displays.") { sidebarBool("enabled", sidebarEnabled) }
                DisclosureGroup("Rail appearance and size", isExpanded: $showsRailOptions) {
                SettingsPicker(.sidebarDisplayMode, selection: $sidebarDisplayMode, help: "Choose a compact rail, reveal at the display edge, or keep the sidebar expanded with reserved window space.") {
                    Text("Compact rail").tag(SettingsSidebarDisplayMode.compact)
                    Text("Auto-hide").tag(SettingsSidebarDisplayMode.autoHide)
                    Text("Always expanded").tag(SettingsSidebarDisplayMode.expanded)
                } onChange: { persistSidebarDisplayMode() }
                .disabled(!sidebarEnabled)
                SettingsPicker("Expanded sidebar size", id: "workspace-sidebar.width", selection: $sidebarWidth,
                               help: "Width of the expanded sidebar: Small 200 pt, Medium 240 pt, Large 280 pt.") {
                    Text("Small").tag(200).disabled(collapsedWidth >= 200)
                    Text("Medium").tag(240).disabled(collapsedWidth >= 240)
                    Text("Large").tag(280).disabled(collapsedWidth >= 280)
                    if ![200, 240, 280].contains(sidebarWidth) {
                        Text("Custom (\(sidebarWidth) pt)").tag(sidebarWidth)
                    }
                } onChange: { sidebarInt("width", sidebarWidth) }
                .disabled(!sidebarEnabled)
                SettingsPicker("Collapsed sidebar size", id: "workspace-sidebar.collapsed-width", selection: $collapsedWidth,
                               help: "Width of the collapsed rail: Small 36 pt, Medium 44 pt, Large 56 pt. Auto-hide uses this size when revealing the rail.") {
                    Text("Small").tag(36).disabled(sidebarWidth <= 36)
                    Text("Medium").tag(44).disabled(sidebarWidth <= 44)
                    Text("Large").tag(56).disabled(sidebarWidth <= 56)
                    if ![36, 44, 56].contains(collapsedWidth) {
                        Text("Custom (\(collapsedWidth) pt)").tag(collapsedWidth)
                    }
                } onChange: { sidebarInt("collapsed-width", collapsedWidth) }
                .disabled(!sidebarEnabled || sidebarDisplayMode == .expanded)
                SettingsPicker(.sidebarPosition, selection: $sidebarPosition, help: "Choose the display edge. Windows reserve space on the selected side.") {
                    Text("Left").tag(WorkspaceSidebarPosition.left)
                    Text("Right").tag(WorkspaceSidebarPosition.right)
                } onChange: { persist("workspace-sidebar", "position", "'\(sidebarPosition.rawValue)'") }
                .disabled(!sidebarEnabled)
                SettingsPicker("Sidebar height", id: "workspace-sidebar.height-mode", selection: $sidebarHeightMode, help: "Standard and Full fill the safe height below the menu bar. Centered fits content up to 90% of that height. The menu bar always stays clear.") {
                    Text("Standard").tag(WorkspaceSidebarHeightMode.standard)
                    Text("Centered").tag(WorkspaceSidebarHeightMode.centered)
                    Text("Full").tag(WorkspaceSidebarHeightMode.full)
                } onChange: { persist("workspace-sidebar", "height-mode", "'\(sidebarHeightMode.rawValue)'") }
                .disabled(!sidebarEnabled)
                }
            }
            DisclosureGroup("Sidebar content", isExpanded: $showsSidebarContent) {
                if !sidebarEnabled {
                    SettingsDescription("Enable Show sidebar to change its content.")
                } else if !showClock {
                    SettingsDescription("Enable Show clock to choose seconds, date, and weekday.")
                }
                VStack(spacing: 12) {
                    SettingsToggle(.showClock, isOn: $showClock) { sidebarBool("show-clock", showClock) }
                    .disabled(!sidebarEnabled)

                    SettingsPicker(.clockDetail, selection: clockDetailBinding,
                                   help: "Extra detail shown under the time in the expanded sidebar.") {
                        Text("Time only").tag("off")
                        Text("With seconds").tag("seconds")
                        Text("With date").tag("date")
                        Text("With weekday").tag("weekday")
                        Text("With everything").tag("full")
                    } onChange: {}
                    .disabled(!sidebarEnabled || !showClock)
                    .opacity(sidebarEnabled && showClock ? 1 : 0.45)
                    .padding(.leading, 18)
                }
            }
        }
        .navigationTitle("Sidebar")
        .onChange(of: searchTarget, initial: true) {
            guard let id = searchTarget?.id else { return }
            if ["workspace-sidebar.display-mode",
                "workspace-sidebar.width", "workspace-sidebar.collapsed-width", "workspace-sidebar.position",
                "workspace-sidebar.height-mode"].contains(id) { showsRailOptions = true }
            if ["workspace-sidebar.show-clock", "workspace-sidebar.clock-detail"].contains(id) { showsSidebarContent = true }
        }
    }

    /// One picker for the three clock-detail booleans (keys unchanged in TOML).
    private var clockDetailBinding: Binding<String> {
        Binding(
            get: {
                switch (showSeconds, showDate, showWeekday) {
                    case (false, false, false): "off"
                    case (true, false, false): "seconds"
                    case (false, true, false): "date"
                    case (false, false, true): "weekday"
                    default: "full"
                }
            },
            set: { value in
                let detail: (Bool, Bool, Bool) = switch value {
                    case "seconds": (true, false, false)
                    case "date": (false, true, false)
                    case "weekday": (false, false, true)
                    case "full": (true, true, true)
                    default: (false, false, false)
                }
                showSeconds = detail.0; showDate = detail.1; showWeekday = detail.2
                sidebarBool("show-seconds", detail.0)
                sidebarBool("show-date", detail.1)
                sidebarBool("show-weekday", detail.2)
            },
        )
    }

    private func persistSidebarDisplayMode() {
        persistSettingsConfigEdits(sidebarDisplayMode.edits, model: model, draftIDs: ["workspace-sidebar.display-mode"])
    }
    private func sidebarBool(_ key: String, _ value: Bool) { persist("workspace-sidebar", key, value ? "true" : "false") }
    private func sidebarInt(_ key: String, _ value: Int) { persist("workspace-sidebar", key, "\(value)") }
}
