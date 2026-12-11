import AppKit
import MASShortcut
import SwiftUI

final class WorkspaceSidebarProjectRenameNSTextField: NSTextField {
    var onAttach: (@MainActor () -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAttach?() }
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        debugLog(.sidebarRename, "textField becomeFirstResponder result=\(result) windowKey=\(window?.isKeyWindow.description ?? "nil") firstResponder=\(String(describing: window?.firstResponder))")
        return result
    }

    override func resignFirstResponder() -> Bool {
        debugLog(.sidebarRename, "textField resignFirstResponder windowKey=\(window?.isKeyWindow.description ?? "nil") firstResponder=\(String(describing: window?.firstResponder))")
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        debugLog(.sidebarRename, "textField keyDown keyCode=\(event.keyCode) chars=\(event.charactersIgnoringModifiers ?? "nil") stringBefore=\(stringValue)")
        super.keyDown(with: event)
    }
}

struct WorkspaceSidebarProjectRenameTextField: NSViewRepresentable {
    @Binding var text: String
    let onCommit: @MainActor @Sendable () -> Void
    let onCancel: @MainActor @Sendable () -> Void
    let onPanelReady: @MainActor (WorkspaceSidebarPanel) -> Void

    func makeNSView(context: Context) -> NSTextField {
        debugLog(.sidebarRename, "makeNSView text=\(text)")
        let field = WorkspaceSidebarProjectRenameNSTextField(string: text)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = context.environment.workspaceSidebarAppearance == .system ? .labelColor : .white
        field.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        field.font = .systemFont(ofSize: 12.5, weight: .medium)
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.onAttach = { [weak field, weak coordinator = context.coordinator] in
            if let field { coordinator?.focus(field) }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.textColor = context.environment.workspaceSidebarAppearance == .system ? .labelColor : .white
        field.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        debugLog(.sidebarRename, "updateNSView didFocus=\(context.coordinator.didFocus) text=\(text) field=\(field.stringValue) windowKey=\(field.window?.isKeyWindow.description ?? "nil") firstResponder=\(String(describing: field.window?.firstResponder))")
        if field.stringValue != text {
            field.stringValue = text
        }
        field.delegate = context.coordinator
        DispatchQueue.main.async {
            context.coordinator.focus(field)
        }
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.isAttached = false
        coordinator.stopWaitingForKey()
        (field as? WorkspaceSidebarProjectRenameNSTextField)?.onAttach = nil
        field.delegate = nil
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onCommit: onCommit, onCancel: onCancel, onPanelReady: onPanelReady)
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        @Binding var text: String
        let onCommit: @MainActor @Sendable () -> Void
        let onCancel: @MainActor @Sendable () -> Void
        let onPanelReady: @MainActor (WorkspaceSidebarPanel) -> Void
        var isAttached = true
        var didFocus = false
        private var keyObserver: NSObjectProtocol?

        init(
            text: Binding<String>,
            onCommit: @escaping @MainActor @Sendable () -> Void,
            onCancel: @escaping @MainActor @Sendable () -> Void,
            onPanelReady: @escaping @MainActor (WorkspaceSidebarPanel) -> Void
        ) {
            _text = text
            self.onCommit = onCommit
            self.onCancel = onCancel
            self.onPanelReady = onPanelReady
        }

        @MainActor
        func focus(_ field: NSTextField) {
            guard isAttached, !didFocus else { return }
            // The field's attachment calls this again.
            guard let window = field.window else { return }
            let panel = (window as? WorkspaceSidebarPanel) ?? WorkspaceSidebarPanel.shared
            debugLog(.sidebarRename, "focus before panelKey=\(panel.isKeyWindow) fieldWindowKey=\(window.isKeyWindow) firstResponder=\(String(describing: window.firstResponder))")
            panel.prepareForInlineTextEditing()
            onPanelReady(panel)
            window.makeKeyAndOrderFront(nil)
            let didBecomeFirstResponder = window.makeFirstResponder(field)
            field.selectText(nil)
            didFocus = didBecomeFirstResponder && window.isKeyWindow && window.firstResponder === field.currentEditor()
            debugLog(.sidebarRename, "focus result makeFirstResponder=\(didBecomeFirstResponder) didFocus=\(didFocus) windowKey=\(window.isKeyWindow) firstResponder=\(String(describing: window.firstResponder)) currentEditor=\(String(describing: field.currentEditor())) selectedRange=\(field.currentEditor()?.selectedRange ?? NSRange(location: -1, length: -1))")
            if didFocus { stopWaitingForKey() } else if !window.isKeyWindow { focusWhenKey(field, window) }
        }

        /// A panel ordered front may become key a moment later; focus when it does.
        @MainActor
        private func focusWhenKey(_ field: NSTextField, _ window: NSWindow) {
            guard keyObserver == nil else { return }
            keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                                 object: window, queue: .main) { [weak self, weak field] _ in
                MainActor.assumeIsolated {
                    self?.stopWaitingForKey()
                    if let field { self?.focus(field) }
                }
            }
        }

        @MainActor
        func stopWaitingForKey() {
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
            keyObserver = nil
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text = field.stringValue
            debugLog(.sidebarRename, "controlTextDidChange text=\(text)")
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            debugLog(.sidebarRename, "control command=\(commandSelector) text=\(textView.string)")
            guard !textView.hasMarkedText() else { return false }
            switch commandSelector {
                case #selector(NSResponder.insertNewline(_:)):
                    text = textView.string
                    onCommit()
                    return true
                case #selector(NSResponder.cancelOperation(_:)):
                    onCancel()
                    return true
                default:
                    return false
            }
        }
    }
}

struct WorkspaceSidebarProjectRenameField: View {
    @SidebarColors var sidebarColors: WorkspaceSidebarPalette
    let project: WorkspaceSidebarProjectViewModel
    @Binding var text: String
    let onCommit: @MainActor @Sendable () -> Void
    let onCancel: @MainActor @Sendable () -> Void

    var body: some View {
        WorkspaceSidebarProjectRenameTextField(
            text: $text,
            onCommit: onCommit,
            onCancel: onCancel,
            onPanelReady: { panel in
                startInlineTextEditing(on: panel)
            },
        )
            .padding(.horizontal, 6)
            .frame(height: workspaceSidebarDropdownHeight)
            .background {
                RoundedRectangle(cornerRadius: workspaceSidebarPlateCornerRadius, style: .continuous)
                    .fill(sidebarColors.foreground.opacity(0.12))
            }
            .overlay {
                RoundedRectangle(cornerRadius: workspaceSidebarPlateCornerRadius, style: .continuous)
                    .strokeBorder(workspaceSidebarProjectColor(projectId: project.id, configuredHex: project.colorHex).opacity(0.75), lineWidth: 0.8)
            }
            .onAppear {
                debugLog(.sidebarRename, "renameField onAppear project=\(project.id.rawValue) text=\(text)")
            }
            .onDisappear {
                debugLog(.sidebarRename, "renameField onDisappear project=\(project.id.rawValue) text=\(text)")
                WorkspaceSidebarPanel.activeInlineTextEditingPanel?.endInlineTextEditing()
            }
    }

    @MainActor
    private func startInlineTextEditing(on panel: WorkspaceSidebarPanel) {
        WorkspaceSidebarPanel.activeInlineTextEditingPanel?.endInlineTextEditing()
        panel.beginInlineTextEditing(commitsOnOutsidePointer: true, onCancel: onCancel)
    }

}

struct WorkspaceSidebarWorkspaceRenameField: View {
    @SidebarColors var sidebarColors: WorkspaceSidebarPalette
    @Binding var text: String
    let workspaceName: String
    let onCommit: @MainActor @Sendable () -> Void
    let onCancel: @MainActor @Sendable () -> Void
    @State private var shortcutNotation: String?
    @State private var hasOwnedShortcut = false
    @State private var isCapturingShortcut = false
    @State private var captureMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WorkspaceSidebarProjectRenameTextField(
                text: $text,
                onCommit: onCommit,
                onCancel: onCancel,
                onPanelReady: { panel in
                    startInlineTextEditing(on: panel)
                },
            )
            .padding(.horizontal, 6)
            .frame(height: 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: workspaceSidebarRowCornerRadius, style: .continuous)
                    .fill(sidebarColors.foreground.opacity(0.12))
            }
            .overlay {
                RoundedRectangle(cornerRadius: workspaceSidebarRowCornerRadius, style: .continuous)
                    .strokeBorder(sidebarColors.foreground.opacity(0.62), lineWidth: 0.8)
            }

            HStack(spacing: 6) {
                Text("Shortcut")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(sidebarColors.text(opacity: 0.7))
                ShortcutCaptureButton(
                    title: isCapturingShortcut
                        ? "Press keys… (Esc cancels)"
                        : shortcutNotation.map { displayBindingNotation($0) } ?? "Record…",
                    isCapturing: isCapturingShortcut,
                    onMouseDown: { toggleShortcutCapture() },
                )
                .frame(maxWidth: .infinity, minHeight: 24)
                .help("Record a shortcut that jumps to this workspace")
                .accessibilityLabel("Go shortcut for workspace \(workspaceName)")
                .accessibilityHint(isCapturingShortcut ? "Press a shortcut chord, or Escape to cancel" : "Activate, then press a shortcut chord")
                if hasOwnedShortcut, !isCapturingShortcut {
                    Button {
                        if setWorkspaceGoShortcut(workspaceName: workspaceName, notation: nil) {
                            shortcutNotation = workspaceEffectiveGoShortcutNotation(
                                workspaceName: workspaceName, model: ShortcutSettingsModel.shared)
                            hasOwnedShortcut = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(sidebarColors.text(opacity: 0.7))
                    }
                    .buttonStyle(.plain)
                    .help("Remove the Go shortcut (\(shortcutNotation.map(displayBindingNotation) ?? ""))")
                    .accessibilityLabel("Remove Go shortcut \(shortcutNotation.map(displayBindingNotation) ?? "")")
                }
            }
        }
        .onAppear {
            shortcutNotation = workspaceEffectiveGoShortcutNotation(
                workspaceName: workspaceName, model: ShortcutSettingsModel.shared)
            hasOwnedShortcut = workspaceOwnedGoShortcutNotation(
                workspaceName: workspaceName, model: ShortcutSettingsModel.shared) != nil
            debugLog(.sidebarRename, "workspaceRenameField onAppear workspace=\(workspaceName) text=\(text)")
        }
        .onDisappear {
            disarmShortcutCapture()
            debugLog(.sidebarRename, "workspaceRenameField onDisappear workspace=\(workspaceName) text=\(text)")
            WorkspaceSidebarPanel.activeInlineTextEditingPanel?.endInlineTextEditing()
        }
    }

    /// Capture runs on a local event monitor, not a recorder view and not
    /// the panel's keyDown: in a nonactivating panel a recorder can enter
    /// its recording state while another app owns the keyboard and then
    /// never receive chords or Escape, and window keyDown dispatch reaches
    /// the text field first anyway. Arming activates the app and keys the
    /// panel, then the monitor consumes the next chord (or Escape) before
    /// any responder sees it — keys cannot leak into the label field.
    @MainActor
    private func toggleShortcutCapture() {
        if isCapturingShortcut {
            disarmShortcutCapture()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        WorkspaceSidebarPanel.activeInlineTextEditingPanel?.makeKeyAndOrderFront(nil)
        isCapturingShortcut = true
        captureMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [self] event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.intersection([.option, .command, .control, .shift])
            MainActor.assumeIsolated {
                if keyCode == 53 {
                    // Escape always leaves the editor (disarm + cancel), so
                    // it can never feel like a dead key.
                    disarmShortcutCapture()
                    onCancel()
                    return
                }
                guard !modifiers.isEmpty else { return }
                let shortcut = MASShortcut(keyCode: Int(keyCode), modifierFlags: modifiers)
                if let notation = notation(from: shortcut),
                   setWorkspaceGoShortcut(workspaceName: workspaceName, notation: notation) {
                    shortcutNotation = notation
                    hasOwnedShortcut = true
                }
                disarmShortcutCapture()
            }
            return nil
        }
    }

    @MainActor
    private func disarmShortcutCapture() {
        isCapturingShortcut = false
        if let captureMonitor {
            NSEvent.removeMonitor(captureMonitor)
            self.captureMonitor = nil
        }
    }

    @MainActor
    private func startInlineTextEditing(on panel: WorkspaceSidebarPanel) {
        WorkspaceSidebarPanel.activeInlineTextEditingPanel?.endInlineTextEditing()
        panel.beginInlineTextEditing(commitsOnOutsidePointer: true, onCancel: onCancel)
    }
}

/// Capture button that arms on mouse-down (synchronously, before any
/// activation-click semantics can eat the press) and swallows the click —
/// arming is the whole interaction; the chord itself goes to the monitor.
private struct ShortcutCaptureButton: NSViewRepresentable {
    var title: String
    var isCapturing: Bool
    var onMouseDown: @MainActor () -> Void

    func makeNSView(context: Context) -> ShortcutCaptureNSButton {
        let button = ShortcutCaptureNSButton()
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.onMouseDown = onMouseDown
        return button
    }

    func updateNSView(_ nsView: ShortcutCaptureNSButton, context: Context) {
        nsView.title = title
        nsView.onMouseDown = onMouseDown
        nsView.isHighlighted = isCapturing
    }
}

private final class ShortcutCaptureNSButton: NSButton {
    var onMouseDown: (@MainActor () -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
    }
}
