import AppKit
import Carbon
import Observation
import Common
import Foundation

@MainActor
@Observable
public final class ShortcutSettingsModel {
    public static let shared = ShortcutSettingsModel()

    var sections: [Section] = []
    var assignments: [String: String] = [:] { didSet { conflictMessages = nil } }
    var tapBindings: [Summary] = []
    var customBindings: [Summary] = [] { didSet { conflictMessages = nil } }
    /// macOS's own shortcuts, read when Settings loads; never changed by WinMuxX.
    var systemShortcuts: [SystemShortcut] = isUnitTest ? [] : SystemShortcuts.current() { didSet { conflictMessages = nil } }
    private var conflictMessages: [String: String]?

    /// Why this action's shortcut clashes and which free keys would not, or nil.
    func shortcutConflict(for actionId: String) -> String? {
        if conflictMessages == nil {
            conflictMessages = shortcutConflictMessages(assignments: assignments, titles: actionsById.mapValues(\.title),
                customNotations: customBindings.map(\.notation), system: systemShortcuts)
        }
        return conflictMessages?[actionId]
    }

    func registrationStatus(for actionId: String) -> String? {
        guard let notation = bindingNotation(for: actionId),
              let binding = config.modes[mainModeId]?.bindings.values.first(where: {
                  $0.descriptionWithKeyNotation == notation && actionIdByCommand[$0.commands.prettyDescription] == actionId
              }) else { return nil }
        _ = TrayMenuModel.shared.shortcutRegistrationRevision
        let active = activeMode == mainModeId
        if config.modifierSides.restricts(binding.modifiers) {
            if active && IsSecureEventInputEnabled() { return "Paused by macOS Secure Input." }
            return shortcutSideRegistrationMessage(isInActiveMode: active, health: TrayMenuModel.shared.shortcutHealth)
        }
        guard let registration = carbonHotkeyRegistration(for: binding) else {
            return active ? "Waiting for shortcut registration." : "Inactive in the current mode."
        }
        if active && registration.status == .registered && IsSecureEventInputEnabled() &&
            binding.modifiers.intersection([.control, .command]).isEmpty {
            return "Paused by macOS Secure Input."
        }
        return carbonRegistrationMessage(status: registration.status, isInActiveMode: active,
                                         isSuspended: registration.isSuspended)
    }
    var workspaceNumbers: [String] = []
    var workspaceSwitchModifiers: NSEvent.ModifierFlags = defaultWorkspaceSwitchModifiers
    var workspaceMoveModifiers: NSEvent.ModifierFlags = defaultWorkspaceMoveModifiers
    var workspaceOverrides: [WorkspaceOverride] = []
    public var openRequestId: Int = 0
    /// The settings pages exist only while their window is open; see ShortcutSettingsWindowContent.
    var isWindowShown = false
    var failedSaveRevision: Int = 0
    var settingsRevision: Int = 0
    var savingSettingIDs: Set<String> = []
    var failedSettingIDs: Set<String> = []
    /// Set by the save banner's "Show" button; consumed by the settings window.
    var pendingSearchDestination: SettingsSearchDestination?
    var retrySettingsSave: (() -> Void)?
    var configurationDraft: RawConfigDraft?
    var failedSettingTitle: String? = nil
    var activeSettingTitle: String? = nil
    var errorMessage: String? = nil

    let saveQueue = SettingsSaveQueue()
    let configAccess: SettingsConfigAccess
    let drafts: SettingsDraftStore
    var bindingsDraftRevision = 0
    var savedBindingsRevision = 0

    var actionsById: [String: Action] = [:]
    var actionIdByCommand: [String: String] = [:]

    init(configAccess: SettingsConfigAccess = .native, drafts: SettingsDraftStore = .shared) {
        self.configAccess = configAccess
        self.drafts = drafts
        reload()
    }
}
