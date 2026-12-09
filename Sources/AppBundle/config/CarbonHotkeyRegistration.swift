import AppKit
import Carbon
import HotKey

enum CarbonHotkeyRegistrationStatus: Equatable {
    case inactive
    case registered
    case failed(OSStatus)
}

@MainActor
protocol CarbonHotkeyRegistrationBackend: AnyObject {
    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) -> OSStatus
    func unregister(id: UInt32) -> OSStatus
}

@MainActor
private final class NativeCarbonHotkeyBackend: CarbonHotkeyRegistrationBackend {
    private var references: [UInt32: EventHotKeyRef] = [:]

    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) -> OSStatus {
        guard references[id] == nil else { return noErr }
        var reference: EventHotKeyRef?
        let eventID = EventHotKeyID(signature: CarbonHotkeyRegistry.signature, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, eventID, GetEventDispatcherTarget(), 0, &reference)
        guard status == noErr else { return status }
        guard let reference else { return OSStatus(paramErr) }
        references[id] = reference
        return noErr
    }

    func unregister(id: UInt32) -> OSStatus {
        guard let reference = references[id] else { return noErr }
        let status = UnregisterEventHotKey(reference)
        if status == noErr { references[id] = nil }
        return status
    }
}

@MainActor
private final class CarbonHotkeyEventHandler {
    static let shared = CarbonHotkeyEventHandler()
    private var reference: EventHandlerRef?

    func installIfNeeded() -> OSStatus {
        guard reference == nil else { return noErr }
        var eventReference: EventHandlerRef?
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            winmuxxCarbonHotkeyEventHandler,
            1,
            &spec,
            nil,
            &eventReference
        )
        guard status == noErr else { return status }
        guard let eventReference else { return OSStatus(paramErr) }
        reference = eventReference
        return noErr
    }
}

@MainActor
final class CarbonHotkeyRegistry {
    static let signature: FourCharCode = 0x574D7858 // "WMxX"
    static func live() -> CarbonHotkeyRegistry {
        CarbonHotkeyRegistry(backend: NativeCarbonHotkeyBackend(), installEventHandler: {
            CarbonHotkeyEventHandler.shared.installIfNeeded()
        })
    }

    private final class WeakHotkey {
        weak var value: CarbonHotKey?
        init(_ value: CarbonHotKey) { self.value = value }
    }

    private let backend: any CarbonHotkeyRegistrationBackend
    private let installEventHandler: () -> OSStatus
    private var nextID: UInt32 = 0
    private var hotkeys: [UInt32: WeakHotkey] = [:]

    init(backend: any CarbonHotkeyRegistrationBackend, installEventHandler: @escaping () -> OSStatus) {
        self.backend = backend
        self.installEventHandler = installEventHandler
    }

    func makeHotKey(key: Key, modifiers: NSEvent.ModifierFlags, keyDownHandler: @escaping () -> Void) -> CarbonHotKey {
        nextID &+= 1
        if nextID == 0 { nextID = 1 }
        let hotkey = CarbonHotKey(id: nextID, keyCode: key.carbonKeyCode, modifiers: modifiers.carbonFlags,
            keyDownHandler: keyDownHandler, registry: self)
        hotkeys[nextID] = WeakHotkey(hotkey)
        hotkey.isEnabled = true
        return hotkey
    }

    fileprivate func setEnabled(_ hotkey: CarbonHotKey, _ enabled: Bool) -> CarbonHotkeyRegistrationStatus {
        guard hotkeys[hotkey.id]?.value === hotkey else { return .failed(OSStatus(paramErr)) }
        guard enabled else {
            let status = backend.unregister(id: hotkey.id)
            return status == noErr ? .inactive : .failed(status)
        }
        let handlerStatus = installEventHandler()
        guard handlerStatus == noErr else { return .failed(handlerStatus) }
        let status = backend.register(id: hotkey.id, keyCode: hotkey.keyCode, modifiers: hotkey.modifiers)
        return status == noErr ? .registered : .failed(status)
    }

    fileprivate func remove(_ hotkey: CarbonHotKey) {
        let status = backend.unregister(id: hotkey.id)
        if status == noErr, hotkeys[hotkey.id]?.value === hotkey { hotkeys[hotkey.id] = nil }
    }

    /// Unregister every hotkey this registry ever made (runtime replacement in tests).
    func shutdown() {
        for (id, weak) in hotkeys {
            _ = backend.unregister(id: id)
            weak.value?.invalidate()
        }
        hotkeys.removeAll()
    }

    fileprivate func dispatch(_ event: EventRef?) -> OSStatus {
        guard let event else { return OSStatus(eventNotHandledErr) }
        var eventID = EventHotKeyID()
        let status = GetEventParameter(event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &eventID)
        guard status == noErr else { return status }
        guard eventID.signature == Self.signature else { return OSStatus(eventNotHandledErr) }
        guard let hotkey = hotkeys[eventID.id]?.value else {
            // A hotkey whose unregister failed at teardown leaked its backend
            // registration: clean it up now so later presses reach the app.
            // (Alive-but-disabled hotkeys keep their entry for re-enable.)
            if let weak = hotkeys[eventID.id], weak.value == nil {
                _ = backend.unregister(id: eventID.id)
                hotkeys[eventID.id] = nil
            }
            return OSStatus(eventNotHandledErr)
        }
        guard hotkey.isEnabled, hotkey.registrationStatus == .registered else { return OSStatus(eventNotHandledErr) }
        hotkey.keyDownHandler?()
        return noErr
    }
}

@MainActor
final class CarbonHotKey {
    let id: UInt32
    fileprivate let keyCode: UInt32
    fileprivate let modifiers: UInt32
    let keyDownHandler: (() -> Void)?
    private weak var registry: CarbonHotkeyRegistry?
    private var enabled = false
    private(set) var registrationStatus: CarbonHotkeyRegistrationStatus = .inactive

    var isEnabled: Bool {
        get { enabled }
        set {
            // Retry a failed unregister too: status stays .failed while enabled
            // is already false, and the old guard made that state unrecoverable.
            guard newValue != enabled || (newValue && registrationStatus != .registered)
                || (!newValue && registrationStatus != .inactive) else { return }
            enabled = newValue
            registrationStatus = registry?.setEnabled(self, newValue) ?? .failed(OSStatus(paramErr))
        }
    }

    fileprivate init(id: UInt32, keyCode: UInt32, modifiers: UInt32, keyDownHandler: @escaping () -> Void,
                     registry: CarbonHotkeyRegistry) {
        self.id = id
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyDownHandler = keyDownHandler
        self.registry = registry
    }

    func invalidate() {
        isEnabled = false
        if registrationStatus == .inactive { registry = nil }
    }

    isolated deinit { registry?.remove(self) }
}

private func winmuxxCarbonHotkeyEventHandler(
    eventHandlerCall: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    nonisolated(unsafe) let borrowedEvent = event
    return MainActor.assumeIsolated { runtime.carbonHotkeys.dispatch(borrowedEvent) }
}
