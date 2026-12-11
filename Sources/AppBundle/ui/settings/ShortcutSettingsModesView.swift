import AppKit
import MASShortcut
import SwiftUI

/// The mode browser: every non-main mode's bindings (chords, taps, and
/// read-only sequences), editable in place. Mode options (timeout,
/// indicator) stay TOML-only and are summarized, not edited, here.
struct ModesBindingsSection: View {
    var model: ShortcutSettingsModel
    var query: String

    var body: some View {
        ForEach(model.modeInfos()) { info in
            ModeBindingsSectionView(model: model, info: info, query: query)
        }
        if model.modeInfos().isEmpty {
            Section("Modes") {
                SettingsDescription("No extra modes defined. Add one in TOML under [mode.<name>] (see Config & Reference › Keyboard) — e.g. a leader mode entered with a chord like alt-cmd-space.")
            }
        }
    }
}

private struct ModeBindingsSectionView: View {
    var model: ShortcutSettingsModel
    let info: ShortcutSettingsModel.ModeInfo
    var query: String

    @State private var newChordShortcut: MASShortcut?
    @State private var newChordCommand = ""
    @State private var newTapNotation = "right-cmd"
    @State private var newTapCommand = ""

    private func filtered(_ rows: [ShortcutSettingsModel.Summary]) -> [ShortcutSettingsModel.Summary] {
        guard !query.isEmpty else { return rows }
        return rows.filter {
            $0.notation.localizedCaseInsensitiveContains(query) || $0.command.localizedCaseInsensitiveContains(query)
        }
    }

    private var summaryLine: String {
        var parts: [String] = []
        parts.append(info.timeoutMs > 0 ? "timeout \(info.timeoutMs) ms" : "no timeout")
        if info.showIndicator {
            parts.append("indicator on" + (info.indicatorColor.map { " \($0)" } ?? ""))
        }
        if info.exitOnUnboundKey { parts.append("exits on unbound key") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let chords = filtered(info.chords)
        let taps = filtered(info.taps)
        let sequences = filtered(info.sequences)
        let searching = !query.isEmpty
        if !searching || !chords.isEmpty || !taps.isEmpty || !sequences.isEmpty {
            Section {
                SettingsDescription(summaryLine)
                ForEach(chords) { row in
                    ModeChordRow(model: model, modeName: info.name, summary: row)
                }
                ForEach(taps) { row in
                    ModeTapRow(model: model, modeName: info.name, summary: row)
                }
                ForEach(sequences) { row in
                    HStack(spacing: 8) {
                        Text(row.notation)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(row.command)
                            .font(.system(.body, design: .monospaced))
                            .lineLimit(1)
                        Spacer()
                        Text("sequence").font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Sequence \(row.notation) runs \(row.command) (read-only)")
                }
                if !searching {
                    HStack(spacing: 8) {
                        ShortcutRecorderView(
                            title: "New shortcut in mode \(info.name)",
                            shortcut: $newChordShortcut,
                            onChange: { _ in }
                        )
                        .frame(width: 160, height: 28)
                        TextField("Command", text: $newChordCommand)
                            .font(.system(.body, design: .monospaced))
                            .onSubmit(addChord)
                        Button("Add") { addChord() }
                            .disabled(newChordShortcut == nil || newChordCommand.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    HStack(spacing: 8) {
                        TextField("right-cmd", text: $newTapNotation)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 110)
                            .accessibilityLabel("Modifier tap key in mode \(info.name)")
                        TextField("Command for the tap", text: $newTapCommand)
                            .font(.system(.body, design: .monospaced))
                            .onSubmit(addTap)
                        Button("Add") { addTap() }
                            .disabled(newTapCommand.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            } header: {
                Text("Mode \(info.name)")
            } footer: {
                Text("Sequences are read-only here; mode options (timeout, indicator) are edited in TOML.")
            }
        }
    }

    private func addChord() {
        guard let shortcut = newChordShortcut, let notation = notation(from: shortcut) else { return }
        model.addModeBinding(modeName: info.name, notation: notation, command: newChordCommand, kind: .chord)
        if model.errorMessage == nil {
            newChordShortcut = nil
            newChordCommand = ""
        }
    }

    private func addTap() {
        model.addModeBinding(modeName: info.name,
                             notation: newTapNotation.trimmingCharacters(in: .whitespaces),
                             command: newTapCommand, kind: .tap)
        if model.errorMessage == nil {
            newTapCommand = ""
        }
    }
}

private struct ModeChordRow: View {
    var model: ShortcutSettingsModel
    let modeName: String
    let summary: ShortcutSettingsModel.Summary
    @State private var commandText: String

    init(model: ShortcutSettingsModel, modeName: String, summary: ShortcutSettingsModel.Summary) {
        self.model = model
        self.modeName = modeName
        self.summary = summary
        _commandText = State(initialValue: summary.command)
    }

    var body: some View {
        HStack(spacing: 8) {
            ShortcutRecorderView(
                title: "Shortcut \(summary.notation) in mode \(modeName)",
                shortcut: Binding(
                    get: { masShortcut(from: summary.notation) },
                    set: { shortcut in
                        if let shortcut, let notation = notation(from: shortcut) {
                            model.setModeBindingNotation(modeName: modeName, summary: summary, newNotation: notation, kind: .chord)
                        }
                    }
                ),
                onChange: { _ in }
            )
            .frame(width: 160, height: 28)
            TextField("Command", text: $commandText)
                .font(.system(.body, design: .monospaced))
                .accessibilityLabel("Command for \(summary.notation) in mode \(modeName)")
                .onSubmit { model.setModeBindingCommand(modeName: modeName, summary: summary, command: commandText, kind: .chord) }
            Button(role: .destructive) {
                model.deleteModeBinding(modeName: modeName, summary: summary, kind: .chord)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .help("Delete this shortcut")
            .accessibilityLabel("Delete shortcut \(summary.notation) in mode \(modeName)")
        }
        .onChange(of: summary.command) { _, newValue in commandText = newValue }
    }
}

private struct ModeTapRow: View {
    var model: ShortcutSettingsModel
    let modeName: String
    let summary: ShortcutSettingsModel.Summary
    @State private var notationText: String
    @State private var commandText: String

    init(model: ShortcutSettingsModel, modeName: String, summary: ShortcutSettingsModel.Summary) {
        self.model = model
        self.modeName = modeName
        self.summary = summary
        _notationText = State(initialValue: summary.notation)
        _commandText = State(initialValue: summary.command)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(displayBindingNotation(summary.notation))
                .font(.system(.body, design: .monospaced))
                .frame(width: 90, alignment: .leading)
                .accessibilityLabel("Modifier tap \(summary.notation) in mode \(modeName)")
            TextField("right-cmd", text: $notationText)
                .font(.system(.body, design: .monospaced))
                .frame(width: 110)
                .accessibilityLabel("Modifier side for tap \(summary.notation) in mode \(modeName)")
                .onSubmit { model.setModeBindingNotation(modeName: modeName, summary: summary, newNotation: notationText.trimmingCharacters(in: .whitespaces), kind: .tap) }
            TextField("Command", text: $commandText)
                .font(.system(.body, design: .monospaced))
                .accessibilityLabel("Command for tap \(summary.notation) in mode \(modeName)")
                .onSubmit { model.setModeBindingCommand(modeName: modeName, summary: summary, command: commandText, kind: .tap) }
            Button(role: .destructive) {
                model.deleteModeBinding(modeName: modeName, summary: summary, kind: .tap)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .help("Delete this tap shortcut")
            .accessibilityLabel("Delete tap shortcut \(summary.notation) in mode \(modeName)")
        }
        .onChange(of: summary.command) { _, newValue in commandText = newValue }
        .onChange(of: summary.notation) { _, newValue in notationText = newValue }
    }
}
