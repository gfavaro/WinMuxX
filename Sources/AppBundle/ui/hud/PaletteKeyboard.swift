import AppKit

func paletteQuickSelectIndex(characters: String?, modifiers: NSEvent.ModifierFlags,
                             hasMarkedText: Bool) -> Int? {
    guard !hasMarkedText,
          modifiers.intersection([.command, .option, .control, .shift]) == .command,
          let digit = characters.flatMap(Int.init), (1...9).contains(digit) else { return nil }
    return digit - 1
}

enum PaletteToggleAction: Equatable {
    case recent, groupByWorkspace
}

/// ⇧⌘R / ⇧⌘G flip the palette's Recent and Group toggles, the only controls
/// otherwise reachable only by pointer. Yields to IME composition like
/// quick-select.
func paletteToggleAction(characters: String?, modifiers: NSEvent.ModifierFlags,
                         hasMarkedText: Bool) -> PaletteToggleAction? {
    guard !hasMarkedText,
          modifiers.intersection([.command, .option, .control, .shift]) == [.command, .shift],
          let character = characters?.lowercased(), character.count == 1 else { return nil }
    if character == "r" {
        return PaletteToggleAction.recent
    }
    if character == "g" {
        return PaletteToggleAction.groupByWorkspace
    }
    return nil
}
