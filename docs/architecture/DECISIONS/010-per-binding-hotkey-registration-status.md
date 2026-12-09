# ADR-010: Expose per-binding hotkey registration status

- Status: Accepted by the Product Manager (2026-12-01)
- Date: 2026-12-01

## Context

Settings currently reads saved bindings, but WinMuxX cannot reliably say whether
each ordinary global shortcut registered with macOS. The `HotKey` 0.2.1 package
calls `RegisterEventHotKey` and discards its `OSStatus`; it retains a `HotKey`
object even when registration fails. WinMuxX can identify a narrower failure:
side-filtered bindings depend on a Core Graphics event tap, whose aggregate
health is already tracked. Settings now marks those bindings individually when
the active mode cannot use the event tap.

## Decision

For complete saved-versus-running feedback, an AppBundle-owned global shortcut
registration adapter retains each binding's registration result and failure
status, and publishes that value to Settings without changing TOML bindings or
their notation. Rows distinguish a registered binding, one inactive in the
current mode, a paused shortcut, and known OS registration failures.
Side-filtered bindings keep their separate event-tap health path.

## Why this approach

Registration must be performed by the component that owns the Carbon event
hotkey reference; a second probe cannot distinguish a failed first registration
from its own duplicate-registration error. An AppBundle adapter keeps that
ownership and exposes the result instead of guessing from a `HotKey` object's
existence.

## Alternatives considered

- Keep only the current aggregate and side-filtered warnings. This is accurate
  but cannot fulfill per-binding Carbon registration feedback.
- Maintain a local fork of `HotKey` that exposes `RegisterEventHotKey` results.
  This is a smaller code change but adds a forked dependency and update burden.
- Attempt a second Carbon registration as a probe. Rejected because WinMuxX's
  own successful registration makes the probe look like a conflict.

## Compatibility, risks and verification

No configuration or persistence migration is proposed. Existing shortcut
notation, command dispatch, modifier-side filtering and sequence/tap handling
remain unchanged. The adapter replaces only ordinary Carbon registration and
must preserve pause, reset, active-mode changes and callback ordering. A mistake
could leave shortcuts registered after a mode change or stop all shortcuts.
Tests inject registration results for success, failure, event-handler install
failure, pause/resume and unregister failure. Settings feedback tests cover
active, inactive and side-filtered states. Native validation should still
confirm actual conflicting shortcuts and user feedback on macOS.

## Implementation and validation

Implemented in the AppBundle Carbon registry and Settings feedback path. The
focused suites passed 75 tests and the full `make check` gate passed 1661 Swift
tests plus schema and Python checks on 2026-12-01. Real global hotkey conflicts
have not been validated in the desktop session.

## Source references

[Hotkey binding lifecycle](../../../Sources/AppBundle/config/HotkeyBinding.swift),
[side-filtered event tap](../../../Sources/AppBundle/config/SideFilteredHotkeys.swift),
[Carbon adapter](../../../Sources/AppBundle/config/CarbonHotkeyRegistration.swift),
[current per-binding status](../../../Sources/AppBundle/ui/settings/ShortcutRegistrationFeedback.swift),
[Shortcut Settings](../../../Sources/AppBundle/ui/settings/ShortcutSettingsView.swift),
[registry tests](../../../Sources/AppBundleTests/config/CarbonHotkeyRegistrationTest.swift),
[feedback tests](../../../Sources/AppBundleTests/ui/ShortcutRegistrationFeedbackTest.swift).
