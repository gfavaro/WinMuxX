import SwiftUI

struct SettingsConfigurationView: View {
    var model: ShortcutSettingsModel
    var onNavigate: (SettingsSidebarItem) -> Void = { _ in }
    @State private var showsReference = false
    @Environment(\.settingsSearchTarget) private var searchTarget
    var body: some View {
        VStack(spacing: 12) {
            Picker("Configuration section", selection: $showsReference) {
                Text("Editor").tag(false)
                Text("Reference").tag(true)
            }
            .pickerStyle(.segmented).padding(.horizontal, 20)
            if showsReference { ShortcutConfigurationReferenceView(onNavigate: onNavigate) }
            else { ShortcutAdvancedView(model: model) }
        }
        .onChange(of: searchTarget, initial: true) {
            // TOML-only controls (docs/SETTINGS_TIERING.md) live here now.
            if let id = searchTarget?.id, SettingsControl(rawValue: id)?.referenceSectionID != nil {
                showsReference = true
            }
        }
    }
}
