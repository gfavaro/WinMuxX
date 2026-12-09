import AppKit
import Common
import MASShortcut
import SwiftUI

struct WorkspaceShortcutSectionView: View {
    var model: ShortcutSettingsModel
    @State private var showsOverrides = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WorkspaceShortcutSummary()
            DisclosureGroup("Customize workspace shortcuts", isExpanded: $showsOverrides) {
                Menu("Apply paired shortcut preset") {
                    Button("Control to go, Control + Shift to send") {
                        model.applyPairedWorkspaceShortcuts(base: .control)
                    }
                    Button("Control + Option to go, add Shift to send") {
                        model.applyPairedWorkspaceShortcuts(base: [.control, .option])
                    }
                }
                Text("Presets change the numbered workspace patterns. Custom overrides stay in place.")
                    .font(.callout).foregroundStyle(.secondary)
                WorkspacePatternRow(model: model, kind: .switchTo)
                Divider()
                WorkspacePatternRow(model: model, kind: .moveTo)
                Divider()
                WorkspaceOverridesGrid(model: model)
                    .padding(.top, 8)
            }
            .font(.body.weight(.medium))
        }
        .padding(.vertical, 4)
    }
}

@MainActor
private struct WorkspaceShortcutSummary: View {
    var body: some View {
        let targets = menuWorkspaceTargets()
        let _ = TrayMenuModel.shared.shortcutRegistrationRevision
        let bindings = ActionMenuBindings(mode: activeMode.flatMap { config.modes[$0] })
        if targets.isEmpty {
            Text("No workspaces in this project.").foregroundStyle(.secondary)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Workspace")
                    Text("Go to workspace")
                    Text("Send window")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                ForEach(targets, id: \.workspace.name) { row in
                    GridRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(menuWorkspaceTitle(row.workspace))
                            Text(row.workspace.workspaceMonitor.name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        keycaps(["workspace", row.target], bindings: bindings)
                        keycaps(["move-node-to-workspace", row.target], bindings: bindings)
                    }
                }
            }
        }
    }

    private func keycaps(_ args: [String], bindings: ActionMenuBindings) -> some View {
        let hints: [String] = if case .cmd(let command) = parseCommand(args) {
            bindings.entries.filter { $0.commands.count == 1 && $0.commands[0].equals(command) }.map(shortcutHintText)
        } else { [] }
        return Text(hints.isEmpty ? "—" : hints.joined(separator: ", "))
            .font(.system(.callout, design: .monospaced))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            .accessibilityLabel(hints.isEmpty ? "No shortcut assigned" : hints.joined(separator: ", "))
    }
}

private struct WorkspacePatternRow: View {
    var model: ShortcutSettingsModel
    let kind: ShortcutSettingsModel.WorkspaceShortcutKind

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(kind == .switchTo ? "Switch workspaces" : "Move window to workspace")
                Text(kind.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            WorkspaceModifierMenu(model: model, kind: kind)
            Text(model.workspacePatternDisplay(for: kind))
                .font(.system(.body, design: .monospaced))
                .frame(width: 74, alignment: .trailing)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

private struct WorkspaceModifierMenu: View {
    var model: ShortcutSettingsModel
    let kind: ShortcutSettingsModel.WorkspaceShortcutKind

    private let modifiers: [(String, NSEvent.ModifierFlags)] = [
        ("Control", .control),
        ("Option", .option),
        ("Command", .command),
        ("Shift", .shift),
    ]

    var body: some View {
        Menu {
            ForEach(modifiers, id: \.0) { label, modifier in
                Toggle(label, isOn: Binding(
                    get: { model.workspacePatternIncludesModifier(modifier, kind: kind) },
                    set: { model.setWorkspacePatternModifier(modifier, enabled: $0, kind: kind) }
                ))
            }
        } label: {
            Text("Modifiers")
        }
        .menuStyle(.borderedButton)
        .controlSize(.regular)
        .frame(width: 94)
    }
}

private struct WorkspaceOverridesGrid: View {
    var model: ShortcutSettingsModel

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("Workspace").foregroundStyle(.secondary)
                Text("Switch").foregroundStyle(.secondary)
                Text("Move").foregroundStyle(.secondary)
            }
            .font(.callout)

            ForEach(model.workspaceNumbers, id: \.self) { workspaceName in
                GridRow {
                    Text(workspaceTitle(workspaceDisplayName(workspaceName)))
                        .frame(minWidth: 78, alignment: .leading)
                    WorkspaceOverrideRecorder(model: model, workspaceName: workspaceName, kind: .switchTo)
                    WorkspaceOverrideRecorder(model: model, workspaceName: workspaceName, kind: .moveTo)
                }
            }
        }
    }
}

private struct WorkspaceOverrideRecorder: View {
    var model: ShortcutSettingsModel
    let workspaceName: String
    let kind: ShortcutSettingsModel.WorkspaceShortcutKind

    var body: some View {
        ShortcutRecorderView(
            title: "\(kind.title) workspace \(workspaceName) shortcut",
            shortcut: Binding(
                get: { model.workspaceOverrideShortcutValue(workspaceName: workspaceName, kind: kind) },
                set: { model.setWorkspaceOverrideShortcutValue($0, workspaceName: workspaceName, kind: kind) }
            ),
            onChange: { _ in }
        )
        .frame(width: 150, height: 28)
    }
}


struct WorkspaceGestureSettings: View {
    var model: ShortcutSettingsModel
    @SettingsDraft("workspace-swipe.enabled", load: { config.workspaceSwipe.enabled }) private var enabled: Bool
    @SettingsDraft("workspace-swipe.axis", load: { config.workspaceSwipe.axis.rawValue }) private var axis: String

    var body: some View {
        SettingsPicker(.workspaceSwipes, selection: Binding(get: { enabled ? axis : "off" }, set: apply),
                       help: "Left and right always pan columns in Scrolling when workspace gestures are enabled.") {
            Text("Off").tag("off")
            Text("Vertical").tag("vertical")
            Text("Horizontal").tag("horizontal")
        } onChange: {}
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Text(DockWorkspaceSwipeSource.shared.status)
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func apply(_ selection: String) {
        enabled = selection != "off"
        var edits = [SettingsConfigEdit(section: "workspace-swipe", key: "enabled", renderedValue: String(enabled))]
        if enabled {
            axis = selection
            edits.append(.init(section: "workspace-swipe", key: "axis", renderedValue: settingsQuotedString(axis)))
        }
        persistSettingsConfigEdits(edits, model: model)
    }
}
