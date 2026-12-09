import Common
import Foundation

@MainActor
func persistSettingsConfig(section: String?, key: String, renderedValue: String, model: ShortcutSettingsModel, onSaved: (() -> Void)? = nil) {
    persistSettingsConfigEdits([SettingsConfigEdit(section: section, key: key, renderedValue: renderedValue)], model: model, onSaved: onSaved)
}

/// Settings panes persist through the shared save queue; the helpers below are the
/// one-line shims panes used to copy per-view (`persist`, `persistRootBool`, …).
/// A pane conforms by exposing its model as `settingsModel`; call sites keep
/// their names. Panes with genuinely different saves (mode options) keep their own.
@MainActor
protocol SettingsPersisting {
    var settingsModel: ShortcutSettingsModel { get }
}

@MainActor
extension SettingsPersisting {
    func persist(_ section: String?, _ key: String, _ value: String) {
        persistSettingsConfig(section: section, key: key, renderedValue: value, model: settingsModel)
    }

    func persistConfig(section: String?, key: String, value: String) {
        persist(section, key, value)
    }

    func persistRootBool(_ key: String, _ value: Bool) {
        persist(nil, key, value ? "true" : "false")
    }

    func persistRootString(_ key: String, _ value: String) {
        persist(nil, key, "'\(value)'")
    }
}

@MainActor
func persistSettingsConfigEdits(_ edits: [SettingsConfigEdit], model: ShortcutSettingsModel, draftIDs: Set<String> = [], draftSnapshot: [String: SettingsDraftStore.Entry]? = nil, onSaved: (() -> Void)? = nil) {
    let settingIDs = Set(edits.map { [$0.section, $0.key].compactMap { $0 }.joined(separator: ".") })
    let submittedDrafts = draftSnapshot ?? model.drafts.entries.filter { settingIDs.union(draftIDs).contains($0.key) }
    persistSettingsDocumentEdit(model: model, settingIDs: settingIDs, submittedDrafts: submittedDrafts, onSaved: onSaved) {
        applyingSettingsConfigEdits(edits, to: $0)
    }
}

@MainActor
func persistSettingsDocumentEdit(model: ShortcutSettingsModel, settingIDs: Set<String>, submittedDrafts: [String: SettingsDraftStore.Entry] = [:], onSaved: (() -> Void)? = nil, onFailure: ((Error) -> Void)? = nil, edit: @escaping (String) throws -> String) {
    let settingTitle = model.activeSettingTitle
    model.activeSettingTitle = nil
    model.enqueueSettingsSave(ids: settingIDs, title: settingTitle, retry: { [weak model] in
        guard let model else { return }
        model.activeSettingTitle = settingTitle
        persistSettingsDocumentEdit(model: model, settingIDs: settingIDs, submittedDrafts: submittedDrafts, onSaved: onSaved, onFailure: onFailure, edit: edit)
    }) {
        do {
            let url = try model.configAccess.edit(edit)
            guard try await model.configAccess.reload(url) else { throw NSError(domain: winMuxAppId, code: 1, userInfo: [NSLocalizedDescriptionKey: "Saved the setting, but could not reload the config."]) }
            if model !== ShortcutSettingsModel.shared { model.reload() }
            model.drafts.acknowledge(submittedDrafts)
            onSaved?()
        } catch {
            onFailure?(error)
            throw error
        }
    }
}
