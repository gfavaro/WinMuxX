import Common
import SwiftUI

struct ShortcutGeneralSettingsView: View, SettingsPersisting {
    var model: ShortcutSettingsModel
    var displays: SettingsDisplaysModel
    var settingsModel: ShortcutSettingsModel { model }
    @Environment(\.settingsSearchTarget) private var searchTarget
    @State private var showsAdvanced = false
    var onConfiguration: () -> Void = {}
    @SettingsDraft("start-at-login", load: { config.startAtLogin }) private var startAtLogin: Bool
    @SettingsDraft("noop-beep", load: { config.noopBeep }) private var noopBeep: Bool
    @SettingsDraft("auto-reload-config", load: { config.autoReloadConfig }) private var autoReloadConfig: Bool

    @SettingsDraft("start-workspaces-on-main-monitor", load: { config.startWorkspacesOnMainMonitor }) private var startWorkspacesOnMain: Bool

    var body: some View {
        SettingsScrollView {
            SettingsSection("Setup Check") {
                SetupCheckView()
            }
            SettingsSection("Window management") {
                let enabled = TrayMenuModel.shared.isEnabled
                HStack {
                    Text(enabled ? "Window management is on" : "Window management is paused")
                    Spacer()
                    Button(enabled ? "Pause & Restore Windows" : "Resume") { toggleManagement() }
                }
                SettingsToggle(.startAtLogin, isOn: $startAtLogin, help: "Launch WinMuxX after you sign in.") {
                    persistRootBool("start-at-login", startAtLogin)
                }
            }
            DisclosureGroup("Advanced and diagnostics", isExpanded: $showsAdvanced) {
                SettingsToggle(.noopBeep, isOn: $noopBeep, help: "Beep when a shortcut finds nothing to do, like focus with no neighbouring window.") {
                    persistRootBool("noop-beep", noopBeep)
                }
                SettingsToggle(.startWorkspacesOnMain, isOn: $startWorkspacesOnMain, help: "Start existing workspaces on the main display. Takes effect at next launch.") {
                    persistRootBool("start-workspaces-on-main-monitor", startWorkspacesOnMain)
                }
                SettingsSection("Configuration") {
                    SettingsToggle(.autoReloadConfig, isOn: $autoReloadConfig, help: "Apply valid edits saved from another editor automatically.") {
                        persistRootBool("auto-reload-config", autoReloadConfig)
                    }
                }
                SettingsSection("Troubleshooting") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Diagnostics")
                            Text("Permissions, displays and tiling state, with a button to copy the report for a bug report.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open Diagnostics…") { DiagnosticsWindowController.shared.show() }
                    }
                }
                SettingsActivitySection()
            }
            SettingsDisplaysView(model: model, displays: displays, onGeneral: {}, embedded: true)
        }
        .navigationTitle("General")
        .onChange(of: searchTarget, initial: true) {
            if let id = searchTarget?.id, ["noop-beep", "start-workspaces-on-main-monitor", "auto-reload-config"].contains(id) {
                showsAdvanced = true
            }
        }
    }

    private func toggleManagement() {
        guard case .cmd(let command) = parseCommand(["enable", "toggle"]),
              let token = RunSessionGuard.isServerEnabled(orIsEnableCommand: command) else { return }
        Task { @MainActor in
            await runUnattendedLightSession(.menuBarButton, token, shouldSchedulePostRefresh: true) {
                let result = try await [command].runCmdSeq(.defaultEnv, .emptyStdin)
                showShortcutFailure("Window management", result)
            }
        }
    }

}
