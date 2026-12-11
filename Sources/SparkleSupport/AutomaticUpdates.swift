import Foundation
import Sparkle

/// Coordinates application updates from the fork's own release appcast.
/// The feed URL and public key are injected into the built app's Info.plist
/// by script/fork-build.sh (only when a public key is configured); builds
/// without them stay inert and never contact any upstream feed.
@MainActor
public enum AutomaticUpdates {
    private static var updaterController: SPUStandardUpdaterController?

    /// Starts Sparkle's periodic update checks for the main application bundle.
    public static func start() {
        guard updaterController == nil,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    /// Displays Sparkle's standard update-checking interface.
    public static func checkForUpdates() {
        start()
        updaterController?.checkForUpdates(nil)
    }
}
