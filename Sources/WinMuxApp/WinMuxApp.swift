import AppBundle
import SparkleSupport
import SwiftUI

// This file is shared between SPM and xcode project

@main
struct WinMuxApp: App {
    @NSApplicationDelegateAdaptor(WinMuxApplicationDelegate.self) var applicationDelegate
    @State var viewModel = TrayMenuModel.shared
    @State var shortcutSettingsModel = ShortcutSettingsModel.shared
    @Environment(\.openWindow) var openWindow: OpenWindowAction

    init() {
        initAppBundle()
        AutomaticUpdates.start()
        installNativeMenuBar()
    }

    var body: some Scene {
        getShortcutSettingsWindow(model: shortcutSettingsModel)
            .onChange(of: shortcutSettingsModel.openRequestId) {
                openShortcutSettingsWindow(openWindow)
            }
    }
}
