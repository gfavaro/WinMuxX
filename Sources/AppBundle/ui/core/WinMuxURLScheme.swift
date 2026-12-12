import AppKit
import Common
import SparkleSupport

/// `winmuxx://` URL-handling for external launchers (Leader Key, Alfred,
/// Raycast, shell scripts). This is an allowlist, not a command pipe: each
/// route is rebuilt from validated parts into one fixed command shape, so
/// a crafted URL cannot reach arbitrary commands (no exec, no config edits).
enum WinMuxURLScheme {
    static let scheme = "winmuxx"

    /// Maps a URL to the internal command string to run, or nil to ignore it.
    @MainActor
    static func command(for url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme, let host = url.host?.lowercased() else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func queryValue(_ name: String) -> String? {
            query.first { $0.name == name }?.value
        }
        switch host {
            case "workspace":
                if path.first == "next" { return "workspace next" }
                if path.first == "prev" { return "workspace prev" }
                guard let target = path.first, isSafeTarget(target) else { return nil }
                return "workspace \(target)"
            case "move-window":
                guard let target = path.first, isSafeTarget(target) else { return nil }
                return "move-node-to-workspace \(target)"
            case "mode":
                guard let name = path.first, isSafeTarget(name), config.modes[name] != nil else { return nil }
                return "mode \(name)"
            case "focus":
                guard let direction = path.first, ["left", "right", "up", "down"].contains(direction) else { return nil }
                return "focus \(direction)"
            case "layout":
                guard let layout = path.first,
                      ["dwindle", "master", "tiles", "tabbed", "scrolling"].contains(layout) else { return nil }
                return "workspace-layout \(layout)"
            case "palette":
                if queryValue("recent") == "1" { return "palette --recent" }
                if queryValue("group") == "1" { return "palette --group-by-workspace" }
                return "palette"
            case "open-sidebar":
                return "open-sidebar"
            default:
                return nil
        }
    }

    private static func isSafeTarget(_ target: String) -> Bool {
        !target.isEmpty && target.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || CharacterSet(charactersIn: "-._").contains($0)
        }
    }

    @MainActor
    static func handle(_ urls: [URL]) {
        for url in urls {
            if url.host?.lowercased() == "check-for-updates" {
                AutomaticUpdates.checkForUpdates()
                continue
            }
            guard let commandString = command(for: url),
                  case .cmd(let command) = parseCommand(commandString) else { continue }
            guard let token = RunSessionGuard.isServerEnabled else { continue }
            Task { @MainActor in
                try? await runLightSession(.menuBarButton, token, shouldSchedulePostRefresh: !command.canSkipPostCommandRefresh) {
                    _ = try? await [command].runCmdSeq(.defaultEnv, .emptyStdin)
                }
            }
        }
    }
}
