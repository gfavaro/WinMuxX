import AppKit

func shortcutSideRegistrationMessage(isInActiveMode: Bool, health: ShortcutHealth) -> String {
    guard isInActiveMode else { return "Inactive in the current mode." }
    return health == .unavailable
        ? "Unavailable: side-specific keyboard monitoring is unavailable."
        : "Available with side-specific monitoring."
}

func carbonRegistrationMessage(status: CarbonHotkeyRegistrationStatus, isInActiveMode: Bool, isSuspended: Bool) -> String {
    guard isInActiveMode else { return "Inactive in the current mode." }
    if isSuspended { return "Paused while shortcut handling is suspended." }
    switch status {
    case .registered: return "Registered."
    case .inactive: return "Saved but not registered in the active mode."
    case .failed(let status): return "Unavailable: macOS rejected this shortcut (OSStatus \(status))."
    }
}
