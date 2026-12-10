import MASShortcut
import SwiftUI

struct ShortcutRecorderView: NSViewRepresentable {
    var title = "Shortcut"
    @Binding var shortcut: MASShortcut?
    var onChange: (MASShortcut?) -> Void

    final class Coordinator {
        var isSynchronizingShortcut = false
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> RecordingAwareShortcutView {
        let recorder = RecordingAwareShortcutView(frame: .zero)
        recorder.shortcutValidator = nil
        recorder.setAccessibilityLabel(title)
        recorder.setAccessibilityHelp("Activate to record a shortcut. Press Escape to cancel recording.")
        recorder.onRecordingChanged = { [weak recorder] isRecording in
            Task { @MainActor in
                setHotkeysSuspended(isRecording)
                if isRecording, let window = recorder?.window {
                    // A recorder in a nonactivating panel (sidebar rename)
                    // can enter recording while another app owns the
                    // keyboard; chords and Escape would never reach it.
                    // Activate and take key so recording can actually finish.
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKey()
                }
            }
        }
        recorder.shortcutValueChange = { sender in
            let newValue = sender.shortcutValue
            guard !context.coordinator.isSynchronizingShortcut else { return }
            shortcut = newValue
            onChange(newValue)
        }
        return recorder
    }

    func updateNSView(_ nsView: RecordingAwareShortcutView, context: Context) {
        nsView.setAccessibilityLabel(title)
        guard !nsView.isRecording else { return }
        let shouldUpdate: Bool
        if let shortcut, let existing = nsView.shortcutValue {
            shouldUpdate = !existing.isEqual(shortcut)
        } else {
            shouldUpdate = (shortcut != nil) || (nsView.shortcutValue != nil)
        }
        if shouldUpdate {
            context.coordinator.isSynchronizingShortcut = true
            defer { context.coordinator.isSynchronizingShortcut = false }
            nsView.shortcutValue = shortcut
        }
    }

    static func dismantleNSView(_ nsView: RecordingAwareShortcutView, coordinator: Coordinator) {
        nsView.onRecordingChanged = { _ in }
        Task { @MainActor in
            setHotkeysSuspended(false)
        }
    }
}

final class RecordingAwareShortcutView: MASShortcutView {
    var onRecordingChanged: (Bool) -> Void = { _ in }

    override var isRecording: Bool {
        didSet {
            guard oldValue != isRecording else { return }
            onRecordingChanged(isRecording)
        }
    }
}
