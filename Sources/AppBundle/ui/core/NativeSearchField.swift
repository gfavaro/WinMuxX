import AppKit

final class NativeSearchField: NSSearchField {
    var onAttach: (@MainActor () -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onAttach?()
    }

    /// ⌘F focuses search whenever its window is key, as in Settings.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isSettingsFindShortcut(event.modifierFlags, event.charactersIgnoringModifiers), let window, event.window === window {
            return window.makeFirstResponder(self)
        }
        return super.performKeyEquivalent(with: event)
    }
}
