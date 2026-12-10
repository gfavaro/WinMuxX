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
