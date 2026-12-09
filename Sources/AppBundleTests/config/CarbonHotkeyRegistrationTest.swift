import AppKit
import Carbon
import HotKey
import XCTest
@testable import AppBundle

@MainActor
final class CarbonHotkeyRegistrationTest: XCTestCase {
    private final class Backend: CarbonHotkeyRegistrationBackend {
        var registerResult: OSStatus = noErr
        var unregisterResult: OSStatus = noErr
        private(set) var registered = Set<UInt32>()

        func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) -> OSStatus {
            if registerResult == noErr { registered.insert(id) }
            return registerResult
        }

        func unregister(id: UInt32) -> OSStatus {
            if unregisterResult == noErr { registered.remove(id) }
            return unregisterResult
        }
    }

    func testRegistrationFailureRetainsCarbonStatusAndCanRetry() {
        let backend = Backend()
        backend.registerResult = OSStatus(-987)
        let registry = CarbonHotkeyRegistry(backend: backend, installEventHandler: { noErr })
        let key = registry.makeHotKey(key: Key(carbonKeyCode: 0)!, modifiers: [], keyDownHandler: {})
        XCTAssertEqual(key.registrationStatus, .failed(OSStatus(-987)))
        backend.registerResult = noErr
        key.isEnabled = true
        XCTAssertEqual(key.registrationStatus, .registered)
        XCTAssertTrue(backend.registered.contains(key.id))
    }

    func testPauseAndResumeUpdateRegistrationStatus() {
        let backend = Backend()
        let registry = CarbonHotkeyRegistry(backend: backend, installEventHandler: { noErr })
        let key = registry.makeHotKey(key: Key(carbonKeyCode: 0)!, modifiers: [], keyDownHandler: {})
        key.isEnabled = false
        XCTAssertEqual(key.registrationStatus, .inactive)
        XCTAssertFalse(backend.registered.contains(key.id))
        key.isEnabled = true
        XCTAssertEqual(key.registrationStatus, .registered)
    }

    func testUnregisterFailureIsReportedAndLaterReactivationCanRecover() {
        let backend = Backend()
        let registry = CarbonHotkeyRegistry(backend: backend, installEventHandler: { noErr })
        let key = registry.makeHotKey(key: Key(carbonKeyCode: 0)!, modifiers: [], keyDownHandler: {})
        backend.unregisterResult = OSStatus(-987)
        key.isEnabled = false
        XCTAssertEqual(key.registrationStatus, .failed(OSStatus(-987)))
        XCTAssertTrue(backend.registered.contains(key.id))
        backend.unregisterResult = noErr
        key.isEnabled = true
        XCTAssertEqual(key.registrationStatus, .registered)
    }

    func testEventHandlerFailurePreventsRegistration() {
        let backend = Backend()
        let registry = CarbonHotkeyRegistry(backend: backend, installEventHandler: { OSStatus(-987) })
        let key = registry.makeHotKey(key: Key(carbonKeyCode: 0)!, modifiers: [], keyDownHandler: {})
        XCTAssertEqual(key.registrationStatus, .failed(OSStatus(-987)))
        XCTAssertTrue(backend.registered.isEmpty)
    }
}
