import AppKit
import MASShortcut
import SwiftUI

/// The nerds' own bindings: entries in [mode.main.binding] and
/// [mode.main.binding-tap] that are not one of the curated actions above.
/// Chord rows rebind with a recorder; tap rows edit their modifier side as
/// notation. Commands are text so any script the TOML accepts works here.
struct CustomBindingsSection: View {
    var model: ShortcutSettingsModel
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

    var body: some View {
        let chords = filtered(model.customBindings(kind: .chord))
        let taps = filtered(model.customBindings(kind: .tap))
        Section {
            if chords.isEmpty && taps.isEmpty {
                SettingsDescription("None yet. Bindings you add in TOML — app launchers, scripts, anything the curated list does not cover — appear here for rebinding and editing.")
            }
            ForEach(chords) { row in
                CustomChordRow(model: model, summary: row)
            }
            ForEach(taps) { row in
                CustomTapRow(model: model, summary: row)
            }
        } header: {
            Text("Your shortcuts")
        } footer: {
            Text("Multi-step sequences (a leader key followed by another key) stay in TOML for now; everything else here edits the same [mode.main.binding] and [mode.main.binding-tap] tables.")
        }

        Section("Add your own") {
            HStack(spacing: 8) {
                ShortcutRecorderView(
                    title: "New custom shortcut",
                    shortcut: $newChordShortcut,
                    onChange: { _ in }
                )
                .frame(width: 160, height: 28)
                TextField("Command, e.g. exec-and-forget open -a Safari", text: $newChordCommand)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(addChord)
                Button("Add") { addChord() }
                    .disabled(newChordShortcut == nil || newChordCommand.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack(spacing: 8) {
                TextField("right-cmd", text: $newTapNotation)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 110)
                    .accessibilityLabel("Modifier tap key")
                TextField("Command for the tap", text: $newTapCommand)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(addTap)
                Button("Add") { addTap() }
                    .disabled(newTapCommand.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            SettingsDescription("Chain commands with `; ` to run several in sequence, for example `palette --group-by-workspace; mode main`. Press Return in a command field to save it.")
        }
    }

    private func addChord() {
        guard let shortcut = newChordShortcut, let notation = notation(from: shortcut) else { return }
        model.addCustomBinding(notation: notation, command: newChordCommand, kind: .chord)
        if model.errorMessage == nil {
            newChordShortcut = nil
            newChordCommand = ""
        }
    }

    private func addTap() {
        model.addCustomBinding(notation: newTapNotation.trimmingCharacters(in: .whitespaces),
                               command: newTapCommand, kind: .tap)
        if model.errorMessage == nil {
            newTapCommand = ""
        }
    }
}

private struct CustomChordRow: View {
    var model: ShortcutSettingsModel
    let summary: ShortcutSettingsModel.Summary
    @State private var commandText: String

    init(model: ShortcutSettingsModel, summary: ShortcutSettingsModel.Summary) {
        self.model = model
        self.summary = summary
        _commandText = State(initialValue: summary.command)
    }

    var body: some View {
        HStack(spacing: 8) {
            ShortcutRecorderView(
                title: "Custom shortcut \(summary.notation)",
                shortcut: Binding(
                    get: { masShortcut(from: summary.notation) },
                    set: { shortcut in
                        if let shortcut, let notation = notation(from: shortcut) {
                            model.setCustomBindingNotation(notation, for: summary, kind: .chord)
                        }
                    }
                ),
                onChange: { _ in }
            )
            .frame(width: 160, height: 28)
            TextField("Command", text: $commandText)
                .font(.system(.body, design: .monospaced))
                .accessibilityLabel("Command for \(summary.notation)")
                .onSubmit { model.setCustomBindingCommand(commandText, for: summary, kind: .chord) }
            Button(role: .destructive) {
                model.deleteCustomBinding(summary, kind: .chord)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .help("Delete this shortcut")
            .accessibilityLabel("Delete shortcut \(summary.notation)")
        }
        .onChange(of: summary.command) { _, newValue in commandText = newValue }
    }
}

private struct CustomTapRow: View {
    var model: ShortcutSettingsModel
    let summary: ShortcutSettingsModel.Summary
    @State private var notationText: String
    @State private var commandText: String

    init(model: ShortcutSettingsModel, summary: ShortcutSettingsModel.Summary) {
        self.model = model
        self.summary = summary
        _notationText = State(initialValue: summary.notation)
        _commandText = State(initialValue: summary.command)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(displayBindingNotation(summary.notation))
                .font(.system(.body, design: .monospaced))
                .frame(width: 90, alignment: .leading)
                .accessibilityLabel("Modifier tap \(summary.notation)")
            TextField("right-cmd", text: $notationText)
                .font(.system(.body, design: .monospaced))
                .frame(width: 110)
                .accessibilityLabel("Modifier side for tap \(summary.notation)")
                .onSubmit { model.setTapBindingNotation(notationText.trimmingCharacters(in: .whitespaces), for: summary) }
            TextField("Command", text: $commandText)
                .font(.system(.body, design: .monospaced))
                .accessibilityLabel("Command for tap \(summary.notation)")
                .onSubmit { model.setCustomBindingCommand(commandText, for: summary, kind: .tap) }
            Button(role: .destructive) {
                model.deleteCustomBinding(summary, kind: .tap)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .help("Delete this tap shortcut")
            .accessibilityLabel("Delete tap shortcut \(summary.notation)")
        }
        .onChange(of: summary.command) { _, newValue in commandText = newValue }
        .onChange(of: summary.notation) { _, newValue in notationText = newValue }
    }
}
