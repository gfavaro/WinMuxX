import Common
import Foundation
import SwiftUI

@MainActor
func openConfigFile() {
    switch findCustomConfigUrl() {
        case .file(let url):
            NSWorkspace.shared.open(url)
        case .noCustomConfigExists:
            let createdUrl = try? ensureBootstrapConfigExistsIfNeeded()
            NSWorkspace.shared.open(createdUrl ?? preferredEditableConfigUrl())
        case .ambiguousConfigError:
            NSWorkspace.shared.open(preferredEditableConfigUrl())
    }
}

@MainActor @ViewBuilder
func openConfigButton(showShortcutGroup: Bool = false) -> some View {
    let button = Button("Open config") { openConfigFile() }
        .keyboardShortcut(",", modifiers: .command)
    if showShortcutGroup {
        shortcutGroup(label: Text("⌘ ,"), content: button)
    } else {
        button
    }
}

@MainActor @ViewBuilder
func reloadConfigButton(showShortcutGroup: Bool = false) -> some View {
    if let token: RunSessionGuard = .isServerEnabled {
        let button = Button("Reload config") {
            Task {
                await runUnattendedLightSession(.menuBarButton, token) { _ = try await reloadConfig() }
            }
        }.keyboardShortcut("R", modifiers: .command)
        if showShortcutGroup {
            shortcutGroup(label: Text("⌘ R"), content: button)
        } else {
            button
        }
    }
}

func shortcutGroup(label: some View, content: some View) -> some View {
    GroupBox {
        VStack(alignment: .trailing, spacing: 6) {
            label
                .foregroundStyle(Color.secondary)
            content
        }
    }
}
