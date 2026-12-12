import AppKit
import Common
import Foundation
import HotKey
import TOMLKit

@MainActor
final class HotkeyState {
    var hotkeys: [String: CarbonHotKey] = [:]
    var sideFilteredBindings: [Int64: [HotkeyBinding]] = [:]
    var activeTapBindings: [TapModifierKey: TapBinding] = [:]
    var pendingTapBindings: [TapModifierKey: TapBinding] = [:]
    var pressedTapModifiers: Set<TapModifierKey> = []
    /// When each pending tap's modifier went down; a hold past `tapBindingMaxHold` is no tap.
    var tapPressedAt: [TapModifierKey: ContinuousClock.Instant] = [:]
    var tapTriggerCount = 0
    var hotkeysSuspended = false
    var sequenceBindingsByPrefix: [Key: [SequenceBinding]] = [:]
    var sequenceBindingsPrefixKeys: Set<Key> = []
    /// Keys matched so far toward a sequence binding in the active mode
    /// (empty = no sequence in progress). Each step must land within
    /// `sequenceChordTimeoutNs` of the previous one.
    var sequenceProgress: [Key] = []
    var sequenceProgressTime: DispatchTime? = nil
    let modeSession = ModeSession()
    var activeMode: String? = mainModeId
    var pendingUnboundModeExit = false
    var unboundPassthroughKeyCode: Int64?
    var unboundPassthroughGeneration: UInt64 = 0

    isolated deinit {
        for key in hotkeys.values { key.invalidate() }
    }
}

@MainActor private var hotkeyState: HotkeyState { runtime.hotkeys }
@MainActor var sequenceBindingsPrefixKeys: Set<Key> {
    get { hotkeyState.sequenceBindingsPrefixKeys }
    set { hotkeyState.sequenceBindingsPrefixKeys = newValue }
}
/// A tap fires on release, unless another key or modifier was involved or it was held this long.
private let tapBindingMaxHold: Duration = .milliseconds(300)
/// Max time (ns) between prefix key and subsequent key for a sequence binding
private let sequenceChordTimeoutNs: UInt64 = 300_000_000 // 300ms

@MainActor func resetHotKeys() {
    SideFilteredHotkeys.shared.stopRecovery()
    hotkeyState.pendingUnboundModeExit = false
    hotkeyState.unboundPassthroughKeyCode = nil
    hotkeyState.modeSession.invalidate()
    TrayMenuModel.shared.modePresentation = nil
    // Explicitly unregister all hotkeys before dropping the map; a handler may still hold a key alive.
    for (_, key) in hotkeyState.hotkeys {
        key.invalidate()
    }
    hotkeyState.hotkeys = [:]
    hotkeyState.activeTapBindings = [:]
    hotkeyState.sideFilteredBindings = [:]
    hotkeyState.pendingTapBindings = [:]
    hotkeyState.pressedTapModifiers = []
    hotkeyState.sequenceBindingsByPrefix = [:]
    sequenceBindingsPrefixKeys = []
    hotkeyState.sequenceProgressTime = nil
    hotkeyState.sequenceProgress = []
    hotkeyState.hotkeysSuspended = false
}

@MainActor var activeMode: String? {
    get { hotkeyState.activeMode }
    set { hotkeyState.activeMode = newValue }
}
@MainActor func setHotkeysSuspended(_ suspended: Bool) {
    if hotkeyState.hotkeysSuspended == suspended { return }
    hotkeyState.hotkeysSuspended = suspended
    hotkeyState.pendingUnboundModeExit = false
    hotkeyState.unboundPassthroughKeyCode = nil
    if suspended {
        hotkeyState.pendingTapBindings = [:]
        hotkeyState.pressedTapModifiers = []
        hotkeyState.tapPressedAt = [:]
    }
    applyHotkeyEnabledState()
    hotkeyState.modeSession.activate()
    updateModePresentation()
}

@MainActor func activateMode(_ targetMode: String?, preservingUnboundKey: Bool = false, runCallbacks: Bool = true) async throws {
    hotkeyState.pendingUnboundModeExit = false
    if !preservingUnboundKey { hotkeyState.unboundPassthroughKeyCode = nil }
    let owner = runtime
    let previousMode = activeMode
    let mode = targetMode.flatMap { config.modes[$0] }
    let targetBindings = mode?.bindings ?? [:]
    hotkeyState.sideFilteredBindings = Dictionary(grouping: targetBindings.values.filter { config.modifierSides.restricts($0.modifiers) },
        by: { Int64($0.keyCode.carbonKeyCode) })
    hotkeyState.activeTapBindings = mode?
        .tapBindings
        .values
        .reduce(into: [:]) { $0[$1.trigger] = $1 } ?? [:]
    hotkeyState.pendingTapBindings = [:]
    hotkeyState.pressedTapModifiers = []
    for binding in targetBindings.values where !config.modifierSides.restricts(binding.modifiers) && !hotkeyState.hotkeys.keys.contains(binding.descriptionWithKeyCode) {
        hotkeyState.hotkeys[binding.descriptionWithKeyCode] = runtime.carbonHotkeys.makeHotKey(key: binding.keyCode, modifiers: binding.modifiers, keyDownHandler: { [weak owner] in
            let generation = MainActor.assumeIsolated { owner?.hotkeys.modeSession.generation }
            Task { @MainActor in
                guard let owner else { return }
                owner.withValue {
                    if hotkeyState.hotkeysSuspended || generation != hotkeyState.modeSession.generation { return }
                    noteTapBindingKeyDown()
                    guard let current = activeMode.flatMap({ config.modes[$0] })?.bindings[binding.descriptionWithKeyCode] else { return }
                    triggerBinding(current.descriptionWithKeyNotation, current.commands)
                }
            }
        })
    }
    // Populate sequence binding lookup tables
    hotkeyState.sequenceBindingsByPrefix = [:]
    sequenceBindingsPrefixKeys = []
    hotkeyState.sequenceProgressTime = nil
    hotkeyState.sequenceProgress = []
    if let seqBindings = mode?.sequenceBindings.values {
        for seq in seqBindings {
            hotkeyState.sequenceBindingsByPrefix[seq.prefix, default: []].append(seq)
            sequenceBindingsPrefixKeys.insert(seq.prefix)
        }
    }
    if mode?.exitOnUnboundKey == true || targetBindings.values.contains(where: { config.modifierSides.restricts($0.modifiers) }),
       !SideFilteredHotkeys.shared.install() {
        MessageModel.shared.message = Message(description: "Keyboard shortcuts", body: "Could not install keyboard event handling for side-filtered shortcuts or exiting on unbound keys. Check WinMuxX Accessibility access, then reload the configuration.")
    } else {
        SideFilteredHotkeys.shared.stopRecovery()
        TrayMenuModel.shared.shortcutHealth = .available
    }
    let oldMode = activeMode
    activeMode = targetMode
    if oldMode != targetMode { runtime.publicState.previousMode = oldMode }
    applyHotkeyEnabledState()
    hotkeyState.modeSession.activate(preservingAcceptedWork: true)
    updateModePresentation()
    ModeHintPanel.shared.update()
    if oldMode != targetMode {
        broadcastEvent(.modeChanged(mode: targetMode))
        if runCallbacks && !config.onModeChanged.isEmpty {
            guard let token: RunSessionGuard = .isServerEnabled else { return }
            let context = hookEnvironment(event: "mode-changed", previousMode: previousMode)
            let modeSession = hotkeyState.modeSession
            let activity = modeSession.begin(expected: modeSession.generation)
            defer { if let activity { modeSession.finish(activity) } }
            let commands = config.onModeChanged
            try await runLightSession(.onModeChanged, token) {
                _ = try await commands.runCmdSeq(context, .emptyStdin)
            }
        }
    }
}

@MainActor private func triggerBinding(_ binding: String, _ commands: [any Command]) {
    if hotkeyState.hotkeysSuspended || hotkeyState.pendingUnboundModeExit || hotkeyState.unboundPassthroughKeyCode != nil { return }
    let owner = runtime
    let session = hotkeyState.modeSession
    let expected = session.generation
    guard let token = session.begin(expected: expected) else { return }
    Task {
        await owner.withValue {
            defer { session.finish(token) }
            guard session.generation == token.generation else { return }
            if let activeMode {
                broadcastEvent(.bindingTriggered(
                    mode: activeMode,
                    binding: binding,
                ))
                do {
                    try await runCommandSession(
                        .hotkeyBinding,
                        .checkServerIsEnabledOrDie(),
                        isQuery: commands.allSatisfy { $0.isQuery || $0.isPresentation },
                        shouldSchedulePostRefresh: !commands.canSkipPostCommandRefresh
                    ) { () throws in
                        let result = try await commands.runCmdSeq(.defaultEnv, .emptyStdin)
                        showShortcutFailure(binding, result)
                    }
                } catch {
                    recordSessionFailure(error, .hotkeyBinding)
                    if !(error is CancellationError) {
                        NoticePanel.shared.show(title: "\(binding) failed", body: error.localizedDescription, seconds: 2.5)
                    }
                }
            }
        }
    }
}

/// A shortcut has no terminal to print to, so its error shows briefly on screen.
/// Failures without a message (an ordinary no-op) stay silent unless the
/// no-op beep is on, so a dead-feeling shortcut is distinguishable from a missing one.
@MainActor func showShortcutFailure(_ binding: String, _ result: CmdResult) {
    guard result.exitCode != 0 else { return }
    if let message = result.stderr.first(where: { !$0.isEmpty }) {
        NoticePanel.shared.show(title: "\(binding) did not run", body: message, seconds: 2.5)
    } else if config.noopBeep {
        NSSound.beep()
    }
}

/// Arms sequence matching at a prefix key (used by tests and kept for
/// monitor compatibility). Monitors normally go through
/// `handleSequenceKeyDown`, which arms on the same keys.
@MainActor func noteSequencePrefixKeyPressed(_ prefix: Key) {
    hotkeyState.sequenceProgress = [prefix]
    hotkeyState.sequenceProgressTime = DispatchTime.now()
    ModeHintPanel.shared.showSequenceContinuation(path: [prefix])
}

@MainActor private func clearSequenceProgress() {
    hotkeyState.sequenceProgress = []
    hotkeyState.sequenceProgressTime = nil
    ModeHintPanel.shared.update()
}

/// Advances multi-level sequence matching (`g-w-1` style) for one key down.
/// Called from both key monitors for every key event. Returns true if the
/// event was consumed (exact match or a continuation step); arming a fresh
/// prefix does not consume (the prefix is often Escape and must still act).
@MainActor func handleSequenceKeyDown(event: NSEvent) -> Bool {
    guard !hotkeyState.hotkeysSuspended, hotkeyState.unboundPassthroughKeyCode == nil, TrayMenuModel.shared.isEnabled else { return false }
    guard let key = Key(carbonKeyCode: UInt32(event.keyCode)) else { return false }
    let sequences: [SequenceBinding] = activeMode.flatMap { config.modes[$0].map { Array($0.sequenceBindings.values) } } ?? []
    guard !sequences.isEmpty else { return false }

    if !hotkeyState.sequenceProgress.isEmpty {
        let fresh = hotkeyState.sequenceProgressTime.map {
            DispatchTime.now().uptimeNanoseconds - $0.uptimeNanoseconds < sequenceChordTimeoutNs
        } ?? false
        if fresh {
            // Backspace steps back one layer (LeaderKey/Tuna-style); it is
            // consumed whenever a sequence is in progress, never passed on.
            if key == .delete {
                hotkeyState.sequenceProgress.removeLast()
                hotkeyState.sequenceProgressTime = DispatchTime.now()
                if hotkeyState.sequenceProgress.isEmpty {
                    clearSequenceProgress()
                } else {
                    ModeHintPanel.shared.showSequenceContinuation(path: hotkeyState.sequenceProgress)
                }
                return true
            }
            let next = hotkeyState.sequenceProgress + [key]
            if let exact = sequences.first(where: { $0.path == next }) {
                clearSequenceProgress()
                triggerBinding(exact.descriptionWithKeyNotation, exact.commands)
                ModeHintPanel.shared.update()
                return true
            }
            if sequences.contains(where: { $0.path.count > next.count && Array($0.path.prefix(next.count)) == next }) {
                hotkeyState.sequenceProgress = next
                hotkeyState.sequenceProgressTime = DispatchTime.now()
                ModeHintPanel.shared.showSequenceContinuation(path: next)
                return true
            }
        }
        clearSequenceProgress()
        return false
    }

    if sequences.contains(where: { $0.path.first == key }) {
        hotkeyState.sequenceProgress = [key]
        hotkeyState.sequenceProgressTime = DispatchTime.now()
        ModeHintPanel.shared.showSequenceContinuation(path: [key])
    }
    return false
}

@MainActor func noteTapBindingKeyDown() {
    if hotkeyState.hotkeysSuspended { return }
    hotkeyState.pendingTapBindings = [:]
}

@MainActor func noteTapBindingFlagsChanged(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
    if hotkeyState.hotkeysSuspended || hotkeyState.pendingUnboundModeExit || hotkeyState.unboundPassthroughKeyCode != nil { return }
    if hotkeyState.activeTapBindings.isEmpty && hotkeyState.pendingTapBindings.isEmpty { return }
    guard let tapModifier = TapModifierKey(keyCode: keyCode) else { return }

    // Rebuild the pressed-modifier state from the event snapshot instead of only
    // applying the single changed key. macOS can occasionally drop a modifier
    // release event; if that happens, a stale entry here makes later single-key
    // tap launchers look like multi-modifier chords and they stop firing.
    hotkeyState.pressedTapModifiers = tapModifiersPressed(in: modifierFlags)

    if hotkeyState.pressedTapModifiers.contains(tapModifier) {
        let hadOtherPressedModifiers = !hotkeyState.pressedTapModifiers.subtracting([tapModifier]).isEmpty
        hotkeyState.pendingTapBindings = [:]
        if !hadOtherPressedModifiers, let binding = hotkeyState.activeTapBindings[tapModifier] {
            hotkeyState.pendingTapBindings[tapModifier] = binding
            hotkeyState.tapPressedAt[tapModifier] = .now
        }
        return
    }

    let pressedAt = hotkeyState.tapPressedAt.removeValue(forKey: tapModifier)
    if let binding = hotkeyState.pendingTapBindings.removeValue(forKey: tapModifier),
       hotkeyState.pressedTapModifiers.isEmpty,
       let pressedAt, pressedAt.duration(to: .now) <= tapBindingMaxHold {
        hotkeyState.tapTriggerCount += 1
        triggerBinding(binding.descriptionWithKeyNotation, binding.commands)
    }
}

private func tapModifiersPressed(in modifierFlags: NSEvent.ModifierFlags) -> Set<TapModifierKey> {
    Set(TapModifierKey.allCases.filter { $0.isPressed(in: modifierFlags) })
}

@MainActor private func applyHotkeyEnabledState() {
    let targetBindings = activeMode.flatMap { config.modes[$0] }?.bindings ?? [:]
    for (binding, key) in hotkeyState.hotkeys {
        key.isEnabled = !hotkeyState.hotkeysSuspended && !hotkeyState.pendingUnboundModeExit && hotkeyState.unboundPassthroughKeyCode == nil && targetBindings[binding].map { !config.modifierSides.restricts($0.modifiers) } == true
    }
    TrayMenuModel.shared.shortcutRegistrationRevision &+= 1
}

@MainActor func carbonHotkeyRegistration(for binding: HotkeyBinding) -> (status: CarbonHotkeyRegistrationStatus, isSuspended: Bool)? {
    guard let hotkey = hotkeyState.hotkeys[binding.descriptionWithKeyCode] else { return nil }
    return (hotkey.registrationStatus, hotkeyState.hotkeysSuspended)
}

@MainActor func tapBindingPressedModifiersForTests() -> Set<TapModifierKey> {
    hotkeyState.pressedTapModifiers
}

@MainActor func tapBindingTriggerCountForTests() -> Int {
    hotkeyState.tapTriggerCount
}

@MainActor func hasPendingTapBindingForTests() -> Bool {
    !hotkeyState.pendingTapBindings.isEmpty
}

@MainActor func sideFilteredBinding(keyCode: Int64, flags: NSEvent.ModifierFlags) -> HotkeyBinding? {
    guard !hotkeyState.hotkeysSuspended, !hotkeyState.pendingUnboundModeExit, hotkeyState.unboundPassthroughKeyCode == nil, TrayMenuModel.shared.isEnabled, activeMode != nil else { return nil }
    return hotkeyState.sideFilteredBindings[keyCode]?.first { config.modifierSides.matches($0.modifiers, flags: flags) }
}

/// Observe before Carbon dispatch, but let the original event reach its app.
/// Disable the old layer immediately and activate main on the next actor turn.
/// Keep shortcuts disabled through key-up: Carbon dispatch can happen after that
/// turn, so merely deferring activation does not protect the original key-down.
@MainActor @discardableResult
func exitModeForUnboundKey(keyCode: Int64, flags: NSEvent.ModifierFlags) -> Bool {
    guard !hotkeyState.hotkeysSuspended, !hotkeyState.pendingUnboundModeExit,
          TrayMenuModel.shared.isEnabled, let name = activeMode, name != mainModeId,
          let mode = config.modes[name], mode.exitOnUnboundKey else { return false }
    if mode.bindings.values.contains(where: {
        Int64($0.keyCode.carbonKeyCode) == keyCode && config.modifierSides.matches($0.modifiers, flags: flags)
    }) { return false }
    // Preserve sequence prefixes and a valid pending continuation.
    let plain = flags.intersection([.command, .control, .option, .shift]).isEmpty
    // Backspace steps back a layer mid-sequence (see handleSequenceKeyDown).
    if plain, keyCode == Int64(Key.delete.carbonKeyCode), !hotkeyState.sequenceProgress.isEmpty,
       let time = hotkeyState.sequenceProgressTime,
       DispatchTime.now().uptimeNanoseconds - time.uptimeNanoseconds < sequenceChordTimeoutNs {
        return false
    }
    if plain, sequenceBindingsPrefixKeys.contains(where: { Int64($0.carbonKeyCode) == keyCode }) { return false }
    if plain, !hotkeyState.sequenceProgress.isEmpty,
       let time = hotkeyState.sequenceProgressTime,
       DispatchTime.now().uptimeNanoseconds - time.uptimeNanoseconds < sequenceChordTimeoutNs,
       let key = Key(carbonKeyCode: UInt32(truncatingIfNeeded: keyCode)),
       mode.sequenceBindings.values.contains(where: {
           $0.path.count > hotkeyState.sequenceProgress.count
               && Array($0.path.prefix(hotkeyState.sequenceProgress.count + 1)) == hotkeyState.sequenceProgress + [key]
       }) {
        return false
    }
    let owner = runtime
    hotkeyState.pendingUnboundModeExit = true
    hotkeyState.unboundPassthroughKeyCode = keyCode
    hotkeyState.unboundPassthroughGeneration &+= 1
    hotkeyState.modeSession.invalidate()
    let generation = hotkeyState.modeSession.generation
    for key in hotkeyState.hotkeys.values { key.isEnabled = false }
    hotkeyState.pendingTapBindings = [:]
    owner.task {
        guard hotkeyState.modeSession.generation == generation, hotkeyState.pendingUnboundModeExit else { return }
        do { try await activateMode(mainModeId, preservingUnboundKey: true) }
        catch { NSLog("WinMuxX unbound-key mode exit failed: %@", String(describing: error)) }
    }
    return true
}

/// Observe key-up before forwarding it, but restore shortcuts only after returning
/// from the tap. Registering Carbon inside this callback can treat the original
/// chord as still held and immediately consume it. A nil key handles tap recovery.
@MainActor func finishUnboundKeyPassThrough(keyCode: Int64?) {
    guard let held = hotkeyState.unboundPassthroughKeyCode,
          keyCode == nil || keyCode == held else { return }
    let generation = hotkeyState.unboundPassthroughGeneration
    runtime.task {
        guard hotkeyState.unboundPassthroughGeneration == generation,
              hotkeyState.unboundPassthroughKeyCode == held else { return }
        hotkeyState.unboundPassthroughKeyCode = nil
        applyHotkeyEnabledState()
    }
}

@MainActor func handleSideFilteredKeyDown(keyCode: Int64, flags: NSEvent.ModifierFlags) -> Bool {
    guard let binding = sideFilteredBinding(keyCode: keyCode, flags: flags) else { return false }
    noteTapBindingKeyDown()
    triggerBinding(binding.descriptionWithKeyNotation, binding.commands)
    return true
}
