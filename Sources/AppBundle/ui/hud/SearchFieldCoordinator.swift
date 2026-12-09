import AppKit

/// Shared search-field delegate plumbing for the palette, sidebar and Settings
/// fields: text-change routing (`controlTextDidChange` → `searchChanged` →
/// `applyText`, with a per-surface marked-text policy in `shouldApplyText`) and
/// the selector-to-command `control(_:textView:doCommandBy:)` template.
/// Focus scheduling stays with each subclass — it genuinely differs per surface.
@MainActor
class SearchFieldCoordinatorBase<Command>: NSObject, NSSearchFieldDelegate {
    var isAttached = true
    var didFocus = false

    /// Whether a search/action string may be applied now. The palette and
    /// Settings fields refuse while IME composition is marked; the sidebar
    /// field applies text immediately.
    func shouldApplyText(_ field: NSSearchField) -> Bool { true }

    func applyText(_ string: String) {}

    func command(for selector: Selector) -> Command? { nil }

    func perform(_ command: Command) {}

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        searchChanged(field)
    }

    @objc func searchChanged(_ field: NSSearchField) {
        guard shouldApplyText(field) else { return }
        applyText(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard isAttached, !textView.hasMarkedText(), let command = command(for: selector) else { return false }
        applyText(textView.string)
        perform(command)
        return true
    }
}
