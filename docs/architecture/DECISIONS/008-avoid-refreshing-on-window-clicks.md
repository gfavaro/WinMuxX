# ADR-008: Avoid full refreshes on ordinary clicks inside managed windows

- Status: Accepted; Product Manager approval received 2026-11-28
- Date: 2026-11-28

## Context

Excel's Paste menu closes while WinMuxX is enabled and remains open while it is
paused. In the enabled capture, the Excel window stayed on the same workspace and
WinMuxX recorded no workspace change at the menu attempts. It did record Excel
accessibility popup/window events and refresh requests from global mouse-up events.
The paused comparison shows the menu remaining open for several seconds.

Observed in code: `GlobalObserver` schedules a full refresh after most global left
mouse-up events, including clicks inside an already managed window. The comment
names unfocused-window close clicks and delayed window creation as fallback cases.
AX `AXWindowCreated` and focus notifications also schedule refreshes. A newly
classified popup is placed in `MacosPopupWindowsContainer` and skips window rules,
but a refresh can still process the workspace model. The current evidence does not
isolate the mouse-up refresh from the AX-triggered refresh as the cause.

## Decision

Do not schedule the generic full refresh solely because of a mouse-up inside a
known managed window. Keep mouse-drag cleanup, sidebar hover updates and ordinary
workspace selection behavior. Retain a refresh fallback when the topmost window
under the pointer is unknown or unmanaged. Native WindowServer close events and
the existing AX destruction fallback continue to handle window closure. Continue
processing AX lifecycle notifications. After an AX refresh, skip the workspace
frame-layout pass only when the workspace tree, display ownership, focus, and
explicit workspace-selection generation all remain unchanged.

Validate the Excel Paste menu with WinMuxX enabled and verify that new regular
windows, close-button cleanup and desktop workspace selection still work.

## Alternatives considered

- Exempt Excel from WinMuxX observers: app-specific and likely to hide unrelated
  Excel windows and lifecycle changes.
- Debounce every mouse-up refresh: reduces refresh frequency but can still refresh
  while a menu is open.
- Leave behavior unchanged: Excel's Paste menu remains unreliable while WinMuxX
  is enabled.

## Consequences and risks

This changes runtime event processing only; it adds no configuration, persistence
or migration. Avoiding body-click refreshes may delay cleanup for an application
that fails to emit both AX and WindowServer closure notifications. The retained
fallback discovers windows clicked before they are known to WinMuxX; native
WindowServer close notifications and the AX destruction fallback remain
responsible for a managed window closed by a title-bar control. The AX guard still
performs discovery and model reconciliation, so it does not suppress necessary
creation, closure, minimize, focus, ownership, or display changes. The main risk is
an omitted layout input in the unchanged-state snapshot; the fingerprint must
include each input that can change workspace frames.

## Evidence and source references

- User A/B: Paste menu stays open with WinMuxX paused; closes with it enabled.
- Opt-in trace: no workspace activation at the observed menu attempts; Excel AX
  window/focus notifications and global mouse-up refreshes were recorded.
- [Global mouse and pointer observers](../../../Sources/AppBundle/GlobalObserver.swift)
- [AX refresh observer](../../../Sources/AppBundle/layout/refresh.swift)
- [Popup binding](../../../Sources/AppBundle/tree/NewWindowBinding.swift)
- [Popup callback handling](../../../Sources/AppBundle/tree/WindowDetectedCallbacks.swift)
- [Event processing overview](../EVENTS.md)
