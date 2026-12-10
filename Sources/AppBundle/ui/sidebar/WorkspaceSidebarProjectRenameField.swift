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
    @State private var isCapturingShortcut = false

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
                Button(action: toggleShortcutCapture) {
                    Text(isCapturingShortcut
                        ? "Press keys… (Esc cancels)"
                        : shortcutNotation.map { displayBindingNotation($0) } ?? "Record…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(sidebarColors.foreground)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background {
                            RoundedRectangle(cornerRadius: workspaceSidebarRowCornerRadius, style: .continuous)
                                .fill(sidebarColors.foreground.opacity(isCapturingShortcut ? 0.22 : 0.12))
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Record a shortcut that jumps to this workspace")
                .accessibilityLabel("Go shortcut for workspace \(workspaceName)")
                .accessibilityHint(isCapturingShortcut ? "Press a shortcut chord, or Escape to cancel" : "Activate, then press a shortcut chord")
                if let shortcutNotation, !isCapturingShortcut {
                    Button {
                        if setWorkspaceGoShortcut(workspaceName: workspaceName, notation: nil) {
                            self.shortcutNotation = nil
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(sidebarColors.text(opacity: 0.7))
                    }
                    .buttonStyle(.plain)
                    .help("Remove the Go shortcut (\(displayBindingNotation(shortcutNotation)))")
                    .accessibilityLabel("Remove Go shortcut \(displayBindingNotation(shortcutNotation))")
                }
            }
        }
        .onAppear {
            shortcutNotation = workspaceOwnedGoShortcutNotation(
                workspaceName: workspaceName, model: ShortcutSettingsModel.shared)
            debugLog(.sidebarRename, "workspaceRenameField onAppear workspace=\(workspaceName) text=\(text)")
        }
        .onDisappear {
            debugLog(.sidebarRename, "workspaceRenameField onDisappear workspace=\(workspaceName) text=\(text)")
            WorkspaceSidebarPanel.activeInlineTextEditingPanel?.endInlineTextEditing()
        }
    }

    /// Capture is handled by the panel's keyDown, not a recorder view: in a
    /// nonactivating panel a recorder can enter its recording state while
    /// another app owns the keyboard and then never receive chords or
    /// Escape. Arming activates the app and keys the panel first, so the
    /// next chord (or Escape) deterministically reaches the handler.
    @MainActor
    private func toggleShortcutCapture() {
        if isCapturingShortcut {
            disarmShortcutCapture()
            return
        }
        guard let panel = WorkspaceSidebarPanel.activeInlineTextEditingPanel else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        isCapturingShortcut = true
        panel.inlineShortcutCapture = { [self] event in
            if event.keyCode == 53 {
                disarmShortcutCapture()
                return true
            }
            let modifiers = event.modifierFlags.intersection([.option, .command, .control, .shift])
            guard !modifiers.isEmpty else { return true }
            let shortcut = MASShortcut(keyCode: Int(event.keyCode), modifierFlags: modifiers)
            guard let notation = notation(from: shortcut) else { return true }
            if setWorkspaceGoShortcut(workspaceName: workspaceName, notation: notation) {
                shortcutNotation = notation
            }
            disarmShortcutCapture()
            return true
        }
    }

    @MainActor
    private func disarmShortcutCapture() {
        isCapturingShortcut = false
        WorkspaceSidebarPanel.activeInlineTextEditingPanel?.inlineShortcutCapture = nil
    }

    @MainActor
    private func startInlineTextEditing(on panel: WorkspaceSidebarPanel) {
        WorkspaceSidebarPanel.activeInlineTextEditingPanel?.endInlineTextEditing()
        panel.beginInlineTextEditing(commitsOnOutsidePointer: true, onCancel: onCancel)
    }
}
