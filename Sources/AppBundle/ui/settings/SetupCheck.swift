import AppKit
import Common
import SwiftUI

/// One thing WinMuxX needs from macOS, and how to fix it when it is missing.
struct SetupCheckItem: Equatable, Identifiable {
    let id: String
    let title: String
    let ok: Bool
    let detail: String
    var fixURL: String? = nil
}

/// What the checks read, so tests can supply it.
struct SetupCheckInput {
    var accessibilityGranted: Bool
    var otherWindowManagers: [String]
    var workspaceSwipe: Bool
    /// macOS trackpad setting: 2 assigns the gesture to three fingers.
    var macThreeFingerVerticalSwipe: Bool

    @MainActor static var current: Self {
        return Self(
            accessibilityGranted: AXIsProcessTrusted(),
            otherWindowManagers: runningOtherWindowManagers(),
            workspaceSwipe: config.workspaceSwipe.enabled,
            macThreeFingerVerticalSwipe: macTrackpadGesture("TrackpadThreeFingerVertSwipeGesture") == 2,
        )
    }
}

private let accessibilitySettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
private let trackpadSettings = "x-apple.systempreferences:com.apple.Trackpad-Settings.extension"

func setupCheckItems(_ input: SetupCheckInput) -> [SetupCheckItem] {
    var items = [
        SetupCheckItem(id: "accessibility", title: "Accessibility permission", ok: input.accessibilityGranted,
                       detail: input.accessibilityGranted ? "Granted." : "WinMuxX cannot move or resize windows without it. Turn on WinMuxX in Privacy & Security › Accessibility.",
                       fixURL: input.accessibilityGranted ? nil : accessibilitySettings),
        SetupCheckItem(id: "other-window-managers", title: "No other window manager", ok: input.otherWindowManagers.isEmpty,
                       detail: input.otherWindowManagers.isEmpty ? "None running." : "\(input.otherWindowManagers.joined(separator: ", ")) also moves windows; quit it so the two do not fight."),
    ]
    // The swipe is macOS's own: it needs Mission Control's gesture on three fingers.
    if input.workspaceSwipe {
        items.append(SetupCheckItem(id: "three-finger-swipe", title: "Three-finger swipe up and down", ok: input.macThreeFingerVerticalSwipe,
            detail: input.macThreeFingerVerticalSwipe
                ? "Three fingers up or down move to the workspace below or above, in sidebar order, with macOS's own recognition. Mission Control stays on its keyboard shortcut."
                : "Set Trackpad › More Gestures › Mission Control to three fingers; WinMuxX switches workspaces with that swipe.",
            fixURL: input.macThreeFingerVerticalSwipe ? nil : trackpadSettings))
    }
    return items
}

/// Healthy setup can collapse to a one-line summary; loading and failures
/// need the detailed checklist. Shared by Quick Settings and full Settings.
func setupCheckIsExpanded(_ items: [SetupCheckItem]) -> Bool {
    items.isEmpty || items.contains { !$0.ok }
}

func setupCheckSummary(_ items: [SetupCheckItem]) -> String {
    if items.isEmpty { return "Checking setup…" }
    let attentionCount = items.count { !$0.ok }
    if attentionCount == 0 { return "All checks passed" }
    return attentionCount == 1 ? "1 check needs attention" : "\(attentionCount) checks need attention"
}

private let setupCheckDismissedKey = "setupCheck.shown.virtual"

@MainActor func openSettingsPage(_ item: SettingsSidebarItem) {
    UserDefaults.standard.set(item.rawValue, forKey: "settings.selectedPage")
    ShortcutSettingsModel.shared.requestWindowOpen()
}

@MainActor func openSettingsGeneralPage() {
    openSettingsPage(.general)
}

/// Opens Settings › General while something needs attention, until the user
/// dismisses it (the flag is set by the Dismiss button, not by opening) or
/// every check passes.
@MainActor func showSetupCheckIfNeeded() {
    guard !isUnitTest else { return }
    let items = setupCheckItems(.current)
    guard items.contains(where: { !$0.ok }) else {
        UserDefaults.standard.set(true, forKey: setupCheckDismissedKey)
        return
    }
    guard !UserDefaults.standard.bool(forKey: setupCheckDismissedKey) else { return }
    openSettingsGeneralPage()
}

struct SetupCheckView: View {
    @State private var items: [SetupCheckItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if setupCheckIsExpanded(items) {
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(item.ok ? .green : .orange)
                            .accessibilityLabel(item.ok ? "OK" : "Needs attention")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if let fix = item.fixURL.flatMap(URL.init(string:)) {
                            Button("Open Settings") { NSWorkspace.shared.open(fix) }
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text(setupCheckSummary(items))
                    Spacer()
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                Spacer()
                Button("Dismiss") { UserDefaults.standard.set(true, forKey: setupCheckDismissedKey) }
                Button("Check Again") { items = setupCheckItems(.current) }
            }
        }
        .onAppear { items = setupCheckItems(.current) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            items = setupCheckItems(.current)
        }
    }
}
