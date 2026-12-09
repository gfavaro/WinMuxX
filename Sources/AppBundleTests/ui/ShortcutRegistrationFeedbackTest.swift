@testable import AppBundle
import XCTest

final class ShortcutRegistrationFeedbackTest: XCTestCase {
    func testUnavailableSideAwareBindingGetsPerBindingWarning() {
        XCTAssertEqual(
            shortcutSideRegistrationMessage(isInActiveMode: true, health: .unavailable),
            "Unavailable: side-specific keyboard monitoring is unavailable."
        )
    }

    func testHealthyOrInactiveBindingDoesNotGetFailureWarning() {
        XCTAssertEqual(shortcutSideRegistrationMessage(isInActiveMode: true, health: .available),
                       "Available with side-specific monitoring.")
        XCTAssertEqual(shortcutSideRegistrationMessage(isInActiveMode: false, health: .unavailable),
                       "Inactive in the current mode.")
    }

    func testCarbonRegistrationFeedbackShowsStatusOnlyForActiveUnsuspendedShortcuts() {
        XCTAssertEqual(carbonRegistrationMessage(status: .registered, isInActiveMode: true, isSuspended: false), "Registered.")
        XCTAssertEqual(carbonRegistrationMessage(status: .failed(-987), isInActiveMode: false, isSuspended: false),
                       "Inactive in the current mode.")
        XCTAssertEqual(carbonRegistrationMessage(status: .failed(-987), isInActiveMode: true, isSuspended: true),
                       "Paused while shortcut handling is suspended.")
        XCTAssertEqual(carbonRegistrationMessage(status: .failed(-987), isInActiveMode: true, isSuspended: false),
                       "Unavailable: macOS rejected this shortcut (OSStatus -987).")
        XCTAssertEqual(carbonRegistrationMessage(status: .inactive, isInActiveMode: true, isSuspended: false),
                       "Saved but not registered in the active mode.")
    }
}
