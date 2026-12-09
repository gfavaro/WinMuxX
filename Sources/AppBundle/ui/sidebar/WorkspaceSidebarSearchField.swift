import AppKit
import SwiftUI

struct WorkspaceSidebarSearchField: NSViewRepresentable {
    @Binding var text: String
    let requestsFocus: Bool
    let onEditorReady: @MainActor (WorkspaceSidebarPanel) -> Void
    let onCommand: @MainActor (WorkspaceSidebarInlineTextKey) -> Void

    func makeNSView(context: Context) -> NativeSearchField {
        let field = NativeSearchField()
        field.placeholderString = "Search or use ↑ ↓…"
        field.setAccessibilityLabel("Search windows")
        field.setAccessibilityHelp("Up and down select a workspace or window. Return activates it. Escape closes the sidebar.")
        field.controlSize = .small
        field.font = .systemFont(ofSize: 12)
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.recentsAutosaveName = nil
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        field.onAttach = { [weak field, weak coordinator = context.coordinator] in
            guard let field, let coordinator else { return }
            coordinator.scheduleFocus(field)
        }
        return field
    }

    func updateNSView(_ field: NativeSearchField, context: Context) {
        context.coordinator.parent = self
        let appearance: NSAppearance.Name = context.environment.colorScheme == .dark ? .darkAqua : .aqua
        if field.appearance?.name != appearance { field.appearance = NSAppearance(named: appearance) }
        if field.stringValue != text { field.stringValue = text }
        if !requestsFocus { context.coordinator.didFocus = false }
        context.coordinator.scheduleFocus(field)
    }

    static func dismantleNSView(_ field: NativeSearchField, coordinator: Coordinator) {
        field.onAttach = nil
        field.delegate = nil
        field.target = nil
        coordinator.isAttached = false
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: SearchFieldCoordinatorBase<WorkspaceSidebarInlineTextKey> {
        var parent: WorkspaceSidebarSearchField

        init(parent: WorkspaceSidebarSearchField) { self.parent = parent }

        func scheduleFocus(_ field: NSSearchField) {
            guard parent.requestsFocus, !didFocus else { return }
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, self.isAttached,
                      self.parent.requestsFocus, !self.didFocus,
                      let panel = field.window as? WorkspaceSidebarPanel,
                      panel.inlineTextEditingActive else { return }
                panel.prepareForInlineTextEditing()
                if panel.makeFirstResponder(field) {
                    // Keep the buffered first keystroke and append at its end.
                    field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
                    self.didFocus = true
                    self.parent.onEditorReady(panel)
                }
            }
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField,
                  let panel = field.window as? WorkspaceSidebarPanel else { return }
            didFocus = true
            parent.onEditorReady(panel)
        }

        override func applyText(_ string: String) { parent.text = string }

        override func command(for selector: Selector) -> WorkspaceSidebarInlineTextKey? {
            // Composition and all editing commands belong to the native editor
            // (the base template refuses marked text before mapping).
            switch selector {
                case #selector(NSResponder.moveUp(_:)): return .moveUp
                case #selector(NSResponder.moveDown(_:)): return .moveDown
                case #selector(NSResponder.insertNewline(_:)): return .commit
                case #selector(NSResponder.cancelOperation(_:)): return .cancel
                case #selector(NSResponder.moveToBeginningOfDocument(_:)): return .home
                case #selector(NSResponder.moveToEndOfDocument(_:)): return .end
                case #selector(NSResponder.pageUp(_:)): return .pageUp
                case #selector(NSResponder.pageDown(_:)): return .pageDown
                default: return nil
            }
        }

        override func perform(_ command: WorkspaceSidebarInlineTextKey) { parent.onCommand(command) }
    }
}
