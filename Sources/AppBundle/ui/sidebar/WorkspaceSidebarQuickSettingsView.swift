import AppKit
import Common
import SwiftUI

/// The one decision needed for the expanded-only Quick Settings shortcut.
enum WorkspaceSidebarQuickSettingsDecision: Equatable {
    case workspaces
    case quickSettings
}

func workspaceSidebarQuickSettingsDecision(isCompact: Bool, showsQuickSettings: Bool) -> WorkspaceSidebarQuickSettingsDecision {
    if isCompact { return .workspaces }
    return showsQuickSettings ? .quickSettings : .workspaces
}

/// Quick Settings follows the same reveal threshold as expanded workspace
/// rows: below it the pane is neither shown nor interactive.
func workspaceSidebarQuickSettingsOpacity(expansionProgress: CGFloat) -> Double {
    expansionProgress >= workspaceSidebarRowsRevealProgress ? 1 : 0
}

/// Healthy setup stays a single status row in Quick Settings. The detailed
/// checklist expands only while loading or when a check needs attention.
func workspaceSidebarQuickSettingsSetupIsExpanded(items: [SetupCheckItem]) -> Bool {
    items.isEmpty || items.contains { !$0.ok }
}

func workspaceSidebarQuickSettingsSetupSummary(items: [SetupCheckItem]) -> String {
    if items.isEmpty { return "Checking setup…" }
    let attentionCount = items.count { !$0.ok }
    if attentionCount == 0 { return "All checks passed" }
    return attentionCount == 1 ? "1 check needs attention" : "\(attentionCount) checks need attention"
}

struct WorkspaceSidebarQuickSettingsFooterControl: View {
    @SidebarColors var sidebarColors: WorkspaceSidebarPalette
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 7) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                Text("Quick Settings")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(sidebarColors.text(opacity: 0.45))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(sidebarColors.foreground)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: workspaceSidebarSectionCornerRadius, style: .continuous)
                    .fill(sidebarColors.foreground.opacity(isSelected ? 0.16 : 0.07))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "Hide Quick Settings" : "Show Quick Settings")
        .accessibilityValue(isSelected ? "Shown" : "Hidden")
        .help(isSelected ? "Return to workspaces" : "Open everyday settings in the sidebar")
    }
}

struct WorkspaceSidebarQuickSettingsView: View {
    @SidebarColors var sidebarColors: WorkspaceSidebarPalette
    let sectionWidth: CGFloat
    var expansionProgress: CGFloat = 1
    let onClose: () -> Void

    @State private var defaultLayout = config.defaultRootLayoutChoice
    @State private var bordersEnabled = config.windowBorders.enabled
    @State private var focusFollowsMouse = config.focusFollowsMouse
    @State private var automaticallyTileNewWindows = config.automaticallyTileNewWindows
    @State private var workspaceSwipeEnabled = config.workspaceSwipe.enabled
    @State private var setupItems: [SetupCheckItem] = []

    var body: some View {
        GeometryReader { proxy in
            quickSettingsContent(width: proxy.size.width)
        }
        .opacity(workspaceSidebarQuickSettingsOpacity(expansionProgress: expansionProgress))
        .allowsHitTesting(expansionProgress >= workspaceSidebarRowsRevealProgress)
    }

    private func quickSettingsContent(width: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Button(action: onClose) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                                .accessibilityHidden(true)
                            Text("Workspaces")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(sidebarColors.foreground)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to workspaces")
                    .accessibilityHint("Escape also returns to workspaces")

                    Text("Quick Settings")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(sidebarColors.foreground)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityAddTraits(.isHeader)
                }

                section(title: "Tiling") {
                    Button {
                        toggleManagement()
                    } label: {
                        HStack(spacing: 8) {
                            Text(TrayMenuModel.shared.isEnabled ? "Pause window management" : "Resume window management")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer(minLength: 0)
                            Image(systemName: TrayMenuModel.shared.isEnabled ? "pause.circle" : "play.circle")
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(sidebarColors.foreground)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background {
                            RoundedRectangle(cornerRadius: workspaceSidebarSectionCornerRadius, style: .continuous)
                                .fill(sidebarColors.foreground.opacity(0.09))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Pauses tiling and restores managed windows, or resumes tiling")

                    labeledControl(title: "New workspace layout") {
                        layoutPicker(width: width)
                    }
                }

                section(title: "Everyday") {
                    toggleRow(
                        title: "Borders",
                        help: "Show the focused window border",
                        isOn: $bordersEnabled,
                        onChange: { persistBool(section: "borders", key: "enabled", value: bordersEnabled) },
                    )
                    toggleRow(
                        title: "Automatically tile new windows",
                        help: "Place new windows in the current tiled layout",
                        isOn: $automaticallyTileNewWindows,
                        onChange: { persistBool(section: nil, key: "automatically-tile-new-windows", value: automaticallyTileNewWindows) },
                    )
                    toggleRow(
                        title: "Focus follows pointer",
                        help: "Focus a tiled window after the pointer rests over it",
                        isOn: $focusFollowsMouse,
                        onChange: { persistBool(section: nil, key: "focus-follows-mouse", value: focusFollowsMouse) },
                    )
                    toggleRow(
                        title: "Three-finger workspace swipe",
                        help: "Switch workspaces with a three-finger vertical swipe",
                        isOn: $workspaceSwipeEnabled,
                        onChange: { persistBool(section: "workspace-swipe", key: "enabled", value: workspaceSwipeEnabled) },
                    )
                }

                section(title: "Setup") {
                    if workspaceSidebarQuickSettingsSetupIsExpanded(items: setupItems) {
                        if setupItems.isEmpty {
                            HStack(spacing: 7) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .foregroundStyle(sidebarColors.text(opacity: 0.55))
                                    .accessibilityHidden(true)
                                Text("Checking setup…")
                                    .font(.system(size: 12))
                                    .foregroundStyle(sidebarColors.text(opacity: 0.65))
                            }
                        } else {
                            ForEach(setupItems) { item in
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: item.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(item.ok ? Color.green : Color.orange)
                                        .accessibilityLabel(item.ok ? "OK" : "Needs attention")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(sidebarColors.foreground)
                                        Text(item.detail)
                                            .font(.system(size: 11))
                                            .foregroundStyle(sidebarColors.text(opacity: 0.62))
                                            .fixedSize(horizontal: false, vertical: true)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }

                        Button("Run Setup Check") {
                            setupItems = setupCheckItems(.current)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(sidebarColors.foreground)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(sidebarColors.foreground.opacity(0.09))
                        }
                        .accessibilityHint("Recheck Accessibility, conflicting window managers, and the trackpad gesture")
                    } else {
                        HStack(spacing: 7) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.green)
                                .accessibilityHidden(true)
                            Text(workspaceSidebarQuickSettingsSetupSummary(items: setupItems))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(sidebarColors.foreground)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Spacer(minLength: 0)

                            Button("Recheck") {
                                setupItems = setupCheckItems(.current)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(sidebarColors.foreground)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(sidebarColors.foreground.opacity(0.08))
                            }
                            .accessibilityHint("Recheck Accessibility, conflicting window managers, and the trackpad gesture")
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Setup: \(workspaceSidebarQuickSettingsSetupSummary(items: setupItems))")
                    }
                }

                Button {
                    openSettingsGeneralPage()
                } label: {
                    HStack(spacing: 7) {
                        Text("Open full Settings…")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 11, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(sidebarColors.foreground)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background {
                        RoundedRectangle(cornerRadius: workspaceSidebarSectionCornerRadius, style: .continuous)
                            .fill(sidebarColors.foreground.opacity(0.07))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Open detailed settings for shortcuts, displays, rules, and advanced options")
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 18)
        }
        .frame(width: width, alignment: .topLeading)
        .onAppear { refreshFromConfig() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshFromConfig()
        }
    }

    /// Five layout choices do not fit a ~280pt sidebar as segments (the
    /// screenshot showed "Scrolling" clipped). Wide enough → segmented;
    /// otherwise a compact menu picker. Persistence is identical.
    @ViewBuilder
    private func layoutPicker(width: CGFloat) -> some View {
        let picker = Picker("New workspace layout", selection: $defaultLayout) {
            Text("Dwindle").tag(DefaultRootLayoutChoice.container(.dwindle))
            Text("Master").tag(DefaultRootLayoutChoice.container(.master))
            Text("Tiles").tag(DefaultRootLayoutChoice.container(.tiles))
            Text("Tabbed").tag(DefaultRootLayoutChoice.container(.tabGroup))
            Text("Scrolling").tag(DefaultRootLayoutChoice.scrolling)
        }
        .labelsHidden()
        .accessibilityLabel("New workspace layout")
        .onChange(of: defaultLayout) { _, newValue in
            persist(SettingsConfigEdit(
                section: nil,
                key: "default-root-container-layout",
                renderedValue: "'\(newValue.rawValue)'",
            ))
        }

        if width >= 340 {
            picker.pickerStyle(.segmented)
        } else {
            picker.pickerStyle(.menu)
        }
    }

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(sidebarColors.text(opacity: 0.58))
                .accessibilityAddTraits(.isHeader)

            content()
        }
    }

    private func labeledControl<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(sidebarColors.foreground)
            content()
        }
    }

    private func toggleRow(title: String, help: String, isOn: Binding<Bool>, onChange: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: Binding(
                get: { isOn.wrappedValue },
                set: { newValue in
                    guard newValue != isOn.wrappedValue else { return }
                    isOn.wrappedValue = newValue
                    onChange()
                },
            )) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(sidebarColors.foreground)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch)
            .accessibilityLabel(title)
            .accessibilityHint(help)
        }
        .help(help)
    }

    private func refreshFromConfig() {
        defaultLayout = config.defaultRootLayoutChoice
        bordersEnabled = config.windowBorders.enabled
        focusFollowsMouse = config.focusFollowsMouse
        automaticallyTileNewWindows = config.automaticallyTileNewWindows
        workspaceSwipeEnabled = config.workspaceSwipe.enabled
        setupItems = setupCheckItems(.current)
    }

    private func persistBool(section: String?, key: String, value: Bool) {
        persist(SettingsConfigEdit(section: section, key: key, renderedValue: value ? "true" : "false"))
    }

    private func persist(_ edit: SettingsConfigEdit) {
        let id = [edit.section, edit.key].compactMap { $0 }.joined(separator: ".")
        persistSettingsDocumentEdit(
            model: ShortcutSettingsModel.shared,
            settingIDs: [id],
            onFailure: { error in
                MessageModel.shared.message = Message(
                    description: "Could not save Quick Settings",
                    body: error.localizedDescription,
                )
            },
        ) { applyingSettingsConfigEdits([edit], to: $0) }
    }

    private func toggleManagement() {
        guard case .cmd(let command) = parseCommand(["enable", "toggle"]),
              let token = RunSessionGuard.isServerEnabled(orIsEnableCommand: command)
        else { return }
        Task { @MainActor in
            await runUnattendedLightSession(.menuBarButton, token, shouldSchedulePostRefresh: true) {
                let result = try await [command].runCmdSeq(.defaultEnv, .emptyStdin)
                showShortcutFailure("Window management", result)
                refreshFromConfig()
            }
        }
    }
}
