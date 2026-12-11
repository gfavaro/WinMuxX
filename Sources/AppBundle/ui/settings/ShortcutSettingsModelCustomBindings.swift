import Common
import Foundation

extension ShortcutSettingsModel {
    enum CustomBindingKind: String, CaseIterable {
        case chord = "binding"
        case tap = "binding-tap"

        var title: String {
            switch self {
                case .chord: "Shortcut"
                case .tap: "Modifier tap"
            }
        }
    }

    func customBindings(kind: CustomBindingKind) -> [Summary] {
        switch kind {
            case .chord: customBindings
            case .tap: tapBindings
        }
    }

    /// Rebinds a nerd-authored chord by recording a new shortcut.
    func setCustomBindingNotation(_ notation: String, for summary: Summary, kind: CustomBindingKind) {
        guard kind == .chord else { return }
        if notation != summary.notation,
           customBindings.contains(where: { $0.notation == notation }) {
            errorMessage = "'\(notation)' is already used by another custom shortcut."
            return
        }
        if notation != summary.notation,
           let actionId = assignments.first(where: { $0.value == notation })?.key,
           let title = actionsById[actionId]?.title {
            errorMessage = "'\(notation)' is already used by \(title)."
            return
        }
        var rows = customBindings
        guard let index = rows.firstIndex(where: { $0.id == summary.id }) else { return }
        rows[index] = Summary(id: "binding:\(notation)", notation: notation, command: summary.command)
        persistCustomBindings(rows, kind: kind)
    }

    /// Rebinds a modifier-tap entry; notation must name one modifier side.
    func setTapBindingNotation(_ notation: String, for summary: Summary) {
        guard TapModifierKey(rawValue: notation) != nil else {
            errorMessage = "A modifier tap names one side, such as right-cmd or left-alt."
            return
        }
        if notation != summary.notation,
           tapBindings.contains(where: { $0.notation == notation }) {
            errorMessage = "'\(notation)' already has a tap shortcut."
            return
        }
        var rows = tapBindings
        guard let index = rows.firstIndex(where: { $0.id == summary.id }) else { return }
        rows[index] = Summary(id: "tap:\(notation)", notation: notation, command: summary.command)
        persistCustomBindings(rows, kind: .tap)
    }

    /// Changes the command an entry runs. A `; `-separated list chains commands.
    func setCustomBindingCommand(_ command: String, for summary: Summary, kind: CustomBindingKind) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "The command is empty."
            return
        }
        let segments = trimmed.components(separatedBy: "; ")
        guard segments.allSatisfy({ canonicalConfigCommandScript($0) != nil }) else {
            errorMessage = "That command does not parse: \(trimmed)"
            return
        }
        var rows = customBindings(kind: kind)
        guard let index = rows.firstIndex(where: { $0.id == summary.id }) else { return }
        rows[index] = Summary(id: summary.id, notation: summary.notation, command: trimmed)
        persistCustomBindings(rows, kind: kind)
    }

    func addCustomBinding(notation: String, command: String, kind: CustomBindingKind) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !notation.isEmpty else {
            errorMessage = "Record a shortcut and enter a command first."
            return
        }
        if kind == .tap {
            guard TapModifierKey(rawValue: notation) != nil else {
                errorMessage = "A modifier tap names one side, such as right-cmd or left-alt."
                return
            }
        }
        guard trimmed.components(separatedBy: "; ").allSatisfy({ canonicalConfigCommandScript($0) != nil }) else {
            errorMessage = "That command does not parse: \(trimmed)"
            return
        }
        guard !customBindings(kind: kind).contains(where: { $0.notation == notation }) else {
            errorMessage = "'\(notation)' is already used."
            return
        }
        let prefix = kind == .chord ? "binding" : "tap"
        var rows = customBindings(kind: kind)
        rows.append(Summary(id: "\(prefix):\(notation)", notation: notation, command: trimmed))
        rows.sort { $0.notation < $1.notation }
        persistCustomBindings(rows, kind: kind)
    }

    func deleteCustomBinding(_ summary: Summary, kind: CustomBindingKind) {
        let rows = customBindings(kind: kind).filter { $0.id != summary.id }
        persistCustomBindings(rows, kind: kind)
    }

    func persistCustomBindings(_ rows: [Summary], kind: CustomBindingKind) {
        let assignments = Dictionary(uniqueKeysWithValues: rows.map { ($0.notation, $0.command) })
        let removingNotations = Set(customBindings(kind: kind).map(\.notation))
        let tableKey = kind.rawValue
        enqueueSettingsSave(ids: ["mode.main.\(tableKey)"], title: "custom shortcuts", retry: { [weak self] in
            guard let self else { return }
            self.persistCustomBindings(self.customBindings(kind: kind), kind: kind)
        }) { [self] in
            let targetUrl = try configAccess.edit { current in
                updateCustomBindingConfig(in: current, modeName: mainModeId, tableKey: tableKey,
                    assignments: assignments, removingNotations: removingNotations)
            }
            guard try await configAccess.reload(targetUrl) else {
                throw shortcutSettingsError("Saved custom shortcuts, but could not reload the config.")
            }
            reload()
        }
    }
}

// MARK: - Mode browser (non-main modes)

extension ShortcutSettingsModel {
    struct ModeInfo: Identifiable {
        let name: String
        let timeoutMs: Int
        let showIndicator: Bool
        let indicatorColor: String?
        let exitOnUnboundKey: Bool
        let chords: [Summary]
        let taps: [Summary]
        let sequences: [Summary]

        var id: String { name }
    }

    /// Every defined mode except main, with its bindings as summaries.
    /// Unlike main, non-main modes have no managed actions: every binding
    /// in their tables is listed (and editable) here.
    func modeInfos() -> [ModeInfo] {
        config.modes.keys.sorted().filter { $0 != mainModeId }.map { name in
            guard let mode = config.modes[name] else { return ModeInfo(name: name, timeoutMs: 0, showIndicator: false, indicatorColor: nil, exitOnUnboundKey: false, chords: [], taps: [], sequences: []) }
            func summaries(_ bindings: [HotkeyBinding]) -> [Summary] {
                bindings.map { Summary(id: "binding:\($0.descriptionWithKeyNotation)", notation: $0.descriptionWithKeyNotation, command: $0.commands.prettyDescription) }
                    .sorted { $0.notation < $1.notation }
            }
            return ModeInfo(
                name: name,
                timeoutMs: mode.timeoutMs,
                showIndicator: mode.showIndicator,
                indicatorColor: mode.indicatorColor,
                exitOnUnboundKey: mode.exitOnUnboundKey,
                chords: summaries(Array(mode.bindings.values)),
                taps: mode.tapBindings.values.map { Summary(id: "tap:\($0.descriptionWithKeyNotation)", notation: $0.descriptionWithKeyNotation, command: $0.commands.prettyDescription) }
                    .sorted { $0.notation < $1.notation },
                sequences: mode.sequenceBindings.values.map { Summary(id: "sequence:\($0.descriptionWithKeyNotation)", notation: $0.descriptionWithKeyNotation, command: $0.commands.prettyDescription) }
                    .sorted { $0.notation < $1.notation },
            )
        }
    }

    private func modeSummaries(modeName: String, kind: CustomBindingKind) -> [Summary] {
        switch kind {
            case .chord:
                modeInfos().first { $0.name == modeName }?.chords ?? []
            case .tap:
                modeInfos().first { $0.name == modeName }?.taps ?? []
        }
    }

    func setModeBindingNotation(modeName: String, summary: Summary, newNotation: String, kind: CustomBindingKind) {
        if kind == .tap, TapModifierKey(rawValue: newNotation) == nil {
            errorMessage = "A modifier tap names one side, such as right-cmd or left-alt."
            return
        }
        var rows = modeSummaries(modeName: modeName, kind: kind)
        if newNotation != summary.notation, rows.contains(where: { $0.notation == newNotation }) {
            errorMessage = "'\(newNotation)' is already used in mode \(modeName)."
            return
        }
        guard let index = rows.firstIndex(where: { $0.id == summary.id }) else { return }
        let prefix = kind == .chord ? "binding" : "tap"
        rows[index] = Summary(id: "\(prefix):\(newNotation)", notation: newNotation, command: summary.command)
        persistModeBindings(rows, modeName: modeName, kind: kind)
    }

    func setModeBindingCommand(modeName: String, summary: Summary, command: String, kind: CustomBindingKind) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "The command is empty."
            return
        }
        guard trimmed.components(separatedBy: "; ").allSatisfy({ canonicalConfigCommandScript($0) != nil }) else {
            errorMessage = "That command does not parse: \(trimmed)"
            return
        }
        var rows = modeSummaries(modeName: modeName, kind: kind)
        guard let index = rows.firstIndex(where: { $0.id == summary.id }) else { return }
        rows[index] = Summary(id: summary.id, notation: summary.notation, command: trimmed)
        persistModeBindings(rows, modeName: modeName, kind: kind)
    }

    func deleteModeBinding(modeName: String, summary: Summary, kind: CustomBindingKind) {
        let rows = modeSummaries(modeName: modeName, kind: kind).filter { $0.id != summary.id }
        persistModeBindings(rows, modeName: modeName, kind: kind)
    }

    func addModeBinding(modeName: String, notation: String, command: String, kind: CustomBindingKind) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !notation.isEmpty else {
            errorMessage = "Record a shortcut and enter a command first."
            return
        }
        if kind == .tap, TapModifierKey(rawValue: notation) == nil {
            errorMessage = "A modifier tap names one side, such as right-cmd or left-alt."
            return
        }
        guard trimmed.components(separatedBy: "; ").allSatisfy({ canonicalConfigCommandScript($0) != nil }) else {
            errorMessage = "That command does not parse: \(trimmed)"
            return
        }
        var rows = modeSummaries(modeName: modeName, kind: kind)
        guard !rows.contains(where: { $0.notation == notation }) else {
            errorMessage = "'\(notation)' is already used in mode \(modeName)."
            return
        }
        let prefix = kind == .chord ? "binding" : "tap"
        rows.append(Summary(id: "\(prefix):\(notation)", notation: notation, command: trimmed))
        rows.sort { $0.notation < $1.notation }
        persistModeBindings(rows, modeName: modeName, kind: kind)
    }

    func persistModeBindings(_ rows: [Summary], modeName: String, kind: CustomBindingKind) {
        let assignments = Dictionary(uniqueKeysWithValues: rows.map { ($0.notation, $0.command) })
        let removingNotations = Set(modeSummaries(modeName: modeName, kind: kind).map(\.notation))
        let tableKey = kind.rawValue
        enqueueSettingsSave(ids: ["mode.\(modeName).\(tableKey)"], title: "mode shortcuts", retry: { [weak self] in
            guard let self else { return }
            self.persistModeBindings(self.modeSummaries(modeName: modeName, kind: kind), modeName: modeName, kind: kind)
        }) { [self] in
            let targetUrl = try configAccess.edit { current in
                updateCustomBindingConfig(in: current, modeName: modeName, tableKey: tableKey,
                    assignments: assignments, removingNotations: removingNotations)
            }
            guard try await configAccess.reload(targetUrl) else {
                throw shortcutSettingsError("Saved mode shortcuts, but could not reload the config.")
            }
            reload()
        }
    }
}
