import AppKit
import Common
import CoreGraphics

enum WorkspaceSidebarInlineTextKey: Equatable {
    case text(String)
    case deleteBackward
    case deleteForward
    case deleteWordBackward
    case deleteToBeginningOfLine
    case moveUp
    case moveDown
    case home
    case end
    case pageUp
    case pageDown
    case commit
    case cancel
    case ignored
}


private let workspaceSidebarInlineTextEventTapCallback: CGEventTapCallBack = { _, type, event, _ in
    // macOS switches a tap off when the main thread stalls or the user interrupts it; a rename
    // under way must keep its keys rather than send them to the app behind it. The tap's source
    // is on the main run loop, so this runs on the main thread.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated {
            if let tap = WorkspaceSidebarPanel.activeInlineTextEditingPanel?.inlineTextEditingKeyEventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        }
        return Unmanaged.passUnretained(event)
    }
    guard type == .keyDown else { return Unmanaged.passUnretained(event) }
    let key = workspaceSidebarInlineTextKey(from: event)
    if case .ignored = key {
        return Unmanaged.passUnretained(event)
    }
    DispatchQueue.main.async {
        _ = WorkspaceSidebarPanel.activeInlineTextEditingPanel?.handleInlineTextEditingKey(key)
    }
    return nil
}

func workspaceSidebarInlineTextKey(from event: CGEvent) -> WorkspaceSidebarInlineTextKey {
    var modifiers: NSEvent.ModifierFlags = []
    if event.flags.contains(.maskCommand) { modifiers.insert(.command) }
    if event.flags.contains(.maskAlternate) { modifiers.insert(.option) }
    if event.flags.contains(.maskControl) { modifiers.insert(.control) }
    return workspaceSidebarInlineTextKey(
        keyCode: event.getIntegerValueField(.keyboardEventKeycode),
        modifiers: modifiers,
        text: {
            var length = 0
            var chars = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
            guard length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length)
        },
    )
}

/// Read text only after handling navigation keys and excluding command shortcuts.
func workspaceSidebarInlineTextKey(
    keyCode: Int64,
    modifiers: NSEvent.ModifierFlags,
    text: () -> String?,
) -> WorkspaceSidebarInlineTextKey {
    switch keyCode {
        case 36, 76: return .commit
        case 53: return .cancel
        case 51:
            if modifiers.contains(.command) { return .deleteToBeginningOfLine }
            if modifiers.contains(.option) { return .deleteWordBackward }
            return .deleteBackward
        case 117: return .deleteForward
        case 126: return .moveUp
        case 125: return .moveDown
        case 115: return .home
        case 119: return .end
        case 116: return .pageUp
        case 121: return .pageDown
        default: break
    }
    guard modifiers.intersection([.command, .option, .control]).isEmpty,
          let text = text(), !text.isEmpty,
          !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    else { return .ignored }
    return .text(text)
}

func workspaceSidebarInlineTextKey(from event: NSEvent) -> WorkspaceSidebarInlineTextKey {
    workspaceSidebarInlineTextKey(keyCode: Int64(event.keyCode), modifiers: event.modifierFlags, text: { event.characters })
}

extension WorkspaceSidebarPanel {
    func inlineTextKey(from event: NSEvent) -> WorkspaceSidebarInlineTextKey {
        workspaceSidebarInlineTextKey(from: event)
    }

    func beginInlineTextEditing(
        locksExpansion: Bool = true,
        cancelsOnPointerExit: Bool = true,
        activatesWindow: Bool = true,
        commitsOnOutsidePointer: Bool = false,
        onCancel: (@MainActor () -> Void)? = nil,
        onKeyDown: (@MainActor (WorkspaceSidebarInlineTextKey) -> Void)? = nil
    ) {
        guard !isRetired else { return }
        debugLog(.sidebarRename, "beginInlineTextEditing isKeyBefore=\(isKeyWindow) firstResponder=\(String(describing: firstResponder)) mouseInside=\(isMouseInsideVisibleRegion())")
        inlineTextEditingActive = true
        inlineTextEditingLocksExpansion = locksExpansion
        inlineTextEditingCancelsOnPointerExit = cancelsOnPointerExit
        WorkspaceSidebarPanel.activeInlineTextEditingPanel = self
        inlineTextEditingCancel = onCancel
        inlineTextEditingKeyDown = onKeyDown
        inlineTextEditingCommitsOnOutsidePointer = commitsOnOutsidePointer
        inlineTextEditingStartedAt = .now
        inlineTextEditingPointerEnteredVisibleRegion = isMouseInsideVisibleRegion()
        prepareForInlineTextEditing(activatesWindow: activatesWindow)
        installInlineTextEditingEventMonitors()
        if onKeyDown != nil {
            installInlineTextEditingKeyEventTap()
        } else {
            removeInlineTextEditingKeyEventTap()
        }
    }

    func endInlineTextEditing() {
        inlineShortcutCapture = nil
        guard inlineTextEditingActive else { return }
        debugLog(.sidebarRename, "endInlineTextEditing isKey=\(isKeyWindow) firstResponder=\(String(describing: firstResponder))")
        inlineTextEditingActive = false
        inlineTextEditingLocksExpansion = true
        inlineTextEditingCancelsOnPointerExit = true
        if WorkspaceSidebarPanel.activeInlineTextEditingPanel === self {
            WorkspaceSidebarPanel.activeInlineTextEditingPanel = nil
        }
        inlineTextEditingCancel = nil
        inlineTextEditingKeyDown = nil
        inlineTextEditingCommitsOnOutsidePointer = false
        inlineTextEditingPointerEnteredVisibleRegion = false
        removeInlineTextEditingEventMonitors()
        removeInlineTextEditingKeyEventTap()
        // After the caller finishes tearing the editor down, not a guessed 40 ms later.
        DispatchQueue.main.async { [weak self] in
            self?.updateHoverStateFromMousePosition()
        }
    }

    func prepareForInlineTextEditing(activatesWindow: Bool = true) {
        guard !isRetired else { return }
        debugLog(.sidebarRename, "prepareForInlineTextEditing before visible=\(isVisible) isKey=\(isKeyWindow) ignoresMouse=\(ignoresMouseEvents) firstResponder=\(String(describing: firstResponder))")
        // Focusing the editor must not cancel an in-flight reveal or its backing resize.
        expandSidebar(to: max(CGFloat(config.workspaceSidebar.width), state.visibleWidth))
        ignoresMouseEvents = false
        orderFrontRegardless()
        guard activatesWindow else { return }
        makeKeyAndOrderFront(nil)
        makeKey()
        NSApp.activate(ignoringOtherApps: true)
        debugLog(.sidebarRename, "prepareForInlineTextEditing after visible=\(isVisible) isKey=\(isKeyWindow) ignoresMouse=\(ignoresMouseEvents) firstResponder=\(String(describing: firstResponder)) activeApp=\(NSApp.isActive)")
    }

    /// Outside-click ends rename sessions by committing (Finder convention);
    /// search sessions cancel as before.
    func outsidePointerEndInlineTextEditing() {
        if inlineTextEditingCommitsOnOutsidePointer {
            inlineTextEditingKeyDown?(.commit)
        } else {
            cancelInlineTextEditing()
        }
    }

    func cancelInlineTextEditing() {
        guard inlineTextEditingActive else { return }
        debugLog(.sidebarRename, "cancelInlineTextEditing isKey=\(isKeyWindow) firstResponder=\(String(describing: firstResponder))")
        inlineTextEditingCancel?()
    }

    func handleInlineTextEditingKey(_ key: WorkspaceSidebarInlineTextKey) -> Bool {
        guard inlineTextEditingActive, let inlineTextEditingKeyDown else { return false }
        debugLog(.sidebarRename, "handleInlineTextEditingKey key=\(key)")
        inlineTextEditingKeyDown(key)
        if case .ignored = key {
            return false
        }
        return true
    }

    func shouldCancelInlineTextEditingForOutsidePointer(isMouseDown: Bool) -> Bool {
        guard inlineTextEditingCancelsOnPointerExit else { return false }
        if isMouseInsideVisibleRegion() {
            inlineTextEditingPointerEnteredVisibleRegion = true
            return false
        }
        if inlineTextEditingPointerEnteredVisibleRegion {
            debugLog(.sidebarRename, "outsidePointerCancel afterEntered isMouseDown=\(isMouseDown)")
            return true
        }
        let shouldCancel = isMouseDown && Date().timeIntervalSince(inlineTextEditingStartedAt) > 0.25
        if shouldCancel {
            debugLog(.sidebarRename, "outsidePointerCancel clickGraceElapsed")
        }
        return shouldCancel
    }

    func installInlineTextEditingEventMonitors() {
        removeInlineTextEditingEventMonitors()
        let mouseDownMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let localMouseDown = NSEvent.addLocalMonitorForEvents(matching: mouseDownMask) { [weak self] event in
            guard let self else { return event }
            if !self.isEventInsideVisibleRegion(event),
               self.shouldCancelInlineTextEditingForOutsidePointer(isMouseDown: true)
            {
                Task { @MainActor in self.outsidePointerEndInlineTextEditing() }
            }
            return event
        }
        let localMouseMove = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { [weak self] event in
            guard let self else { return event }
            if self.shouldCancelInlineTextEditingForOutsidePointer(isMouseDown: false) {
                Task { @MainActor in self.outsidePointerEndInlineTextEditing() }
            }
            return event
        }
        let globalMouseDown = NSEvent.addGlobalMonitorForEvents(matching: mouseDownMask) { [weak self] event in
            Task { @MainActor in
                guard let self else { return }
                if !self.isScreenPointInsideVisibleRegion(event.locationInWindow),
                   self.shouldCancelInlineTextEditingForOutsidePointer(isMouseDown: true)
                {
                    self.outsidePointerEndInlineTextEditing()
                }
            }
        }
        let globalMouseMove = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.shouldCancelInlineTextEditingForOutsidePointer(isMouseDown: false) {
                    self.outsidePointerEndInlineTextEditing()
                }
            }
        }
        inlineTextEditingEventMonitors = [localMouseDown, localMouseMove, globalMouseDown, globalMouseMove].compactMap { $0 }
    }

    func removeInlineTextEditingEventMonitors() {
        for monitor in inlineTextEditingEventMonitors {
            NSEvent.removeMonitor(monitor)
        }
        inlineTextEditingEventMonitors = []
    }

    func installInlineTextEditingKeyEventTap() {
        removeInlineTextEditingKeyEventTap()
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: workspaceSidebarInlineTextEventTapCallback,
            userInfo: nil
        ) else {
            debugLog(.sidebarRename, "installKeyEventTap failed")
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            debugLog(.sidebarRename, "installKeyEventTap source failed")
            return
        }
        inlineTextEditingKeyEventTap = tap
        inlineTextEditingKeyEventTapRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        debugLog(.sidebarRename, "installKeyEventTap ok")
    }

    func removeInlineTextEditingKeyEventTap() {
        if let source = inlineTextEditingKeyEventTapRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = inlineTextEditingKeyEventTap {
            CFMachPortInvalidate(tap)
        }
        inlineTextEditingKeyEventTap = nil
        inlineTextEditingKeyEventTapRunLoopSource = nil
    }

    func isEventInsideVisibleRegion(_ event: NSEvent) -> Bool {
        guard event.window === self else { return false }
        let point = convertPoint(toScreen: event.locationInWindow)
        return isScreenPointInsideVisibleRegion(point)
    }

    func isScreenPointInsideVisibleRegion(_ point: CGPoint) -> Bool {
        guard isVisible else { return false }
        let visibleRegion = workspaceSidebarVisibleFrame(panel: frame, width: state.visibleWidth, position: config.workspaceSidebar.position)
        return visibleRegion.contains(point)
    }
}
