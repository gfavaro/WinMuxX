import AppKit
import SwiftUI

enum SettingsSearchSubmit {
    case submit
}

/// The Settings sidebar search field. SwiftUI's `.searchable` field ignored ⌘F and never
/// reported Return on the supported macOS versions; this AppKit field handles both.
struct SettingsSearchField: NSViewRepresentable {
    @Binding var text: String
    let onSubmit: @MainActor () -> Void

    func makeNSView(context: Context) -> SettingsSearchNSField {
        let field = SettingsSearchNSField()
        field.placeholderString = "Find settings"
        field.setAccessibilityLabel("Find settings")
        field.setAccessibilityHelp("Return opens the first result. Tab moves to the results.")
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.recentsAutosaveName = nil
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        return field
    }

    func updateNSView(_ field: SettingsSearchNSField, context: Context) {
        context.coordinator.parent = self
        if !overlayHasMarkedText(field.currentEditor()), field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    static func dismantleNSView(_ field: SettingsSearchNSField, coordinator: Coordinator) {
        field.delegate = nil
        field.target = nil
    }

    @MainActor final class Coordinator: SearchFieldCoordinatorBase<SettingsSearchSubmit> {
        var parent: SettingsSearchField

        init(parent: SettingsSearchField) { self.parent = parent }

        override func shouldApplyText(_ field: NSSearchField) -> Bool {
            !overlayHasMarkedText(field.currentEditor())
        }

        override func applyText(_ string: String) { parent.text = string }

        override func command(for selector: Selector) -> SettingsSearchSubmit? {
            selector == #selector(NSResponder.insertNewline(_:)) ? .submit : nil
        }

        override func perform(_ command: SettingsSearchSubmit) { parent.onSubmit() }
    }
}

final class SettingsSearchNSField: NSSearchField {
    /// The window offers unhandled key equivalents to its views, so ⌘F reaches this field
    /// whenever its Settings window is key, without a menu item.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isSettingsFindShortcut(event.modifierFlags, event.charactersIgnoringModifiers), let window, event.window === window {
            return window.makeFirstResponder(self)
        }
        return super.performKeyEquivalent(with: event)
    }
}

func isSettingsFindShortcut(_ modifiers: NSEvent.ModifierFlags, _ characters: String?) -> Bool {
    modifiers.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command && characters?.lowercased() == "f"
}
