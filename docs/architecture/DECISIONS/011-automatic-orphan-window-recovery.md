# ADR-011: Automatically restore verified orphaned parked windows

- Status: Accepted by the Product Manager (2026-12-01)
- Date: 2026-12-01

## Context

The recovery journal records original frames synchronously before WinMuxX changes
native geometry. After an unexpected termination, recovery is currently an
explicit menu action. The journal matches windows conservatively by WindowServer
ID, process, bundle and launch date, but it does not record the manager's final
frame for every window. Automatically restoring every journal entry could
therefore overwrite visible tiled windows or a window the user moved after a
crash.

The existing manual recovery action now also checks that a window's native frame
did not change while identity, display and Accessibility checks were in flight.
That closes an interaction race, but it does not provide automatic orphan
recovery.

## Decision

On a later launch, automatically restore only journal-matched windows that are
still visibly parked at a known WinMuxX offscreen parking position on a currently
connected display. Compute the parking candidates from the observed native frame
size and current display geometry; require a close positional match and the
existing exact recovery identity. Restore the recorded original frame only when
the window is reachable, not minimized or fullscreen, and its frame remains
unchanged during the native checks. Verify the resulting frame before removing
the entry. Leave uncertain, moved, disconnected, minimized, fullscreen,
unresponsive or rejected windows untouched and available through the existing
manual recovery action.

Visible tiled windows are not automatically moved to their old pre-tiling frame.
This keeps automatic recovery narrowly focused on orphaned windows that the
crashed manager left offscreen.

## Why this approach

It can recover known offscreen orphans without interpreting the workspace
snapshot as a command to move live windows. It adds no automatic workspace or
display reassignment and retains the current manual recovery path for cases that
cannot be proven safe.

## Alternatives considered

- Automatically restore every exact journal identity. This can overwrite a
  visible window's intentional post-crash movement and is rejected.
- Keep recovery fully manual. This is safest but leaves known parked windows
  stranded until the user finds the menu action.
- Persist each window's last manager-written frame and compare it on next launch.
  This offers stronger evidence for visible windows but adds synchronous writes
  to the journal and a persistence compatibility concern; defer unless the
  parking-position rule proves insufficient.

## Compatibility, risks and verification

No journal schema migration is proposed for the parking-only approach. Existing
journals remain readable and keep their current manual fallback. Older builds
are unaffected because this changes only the new build's startup behavior.
Risk remains that an application's own offscreen position resembles a WinMuxX
parking position; exact identity, geometry and native-state checks reduce but do
not eliminate that risk. Geometry tests cover both corners, display origins,
visible windows and unknown offscreen positions. Existing journal and restore
tests cover carried entries and frame stability; the full suite passed 1661
Swift tests plus schema and Python checks on 2026-12-01. A native crash/relaunch
test with a disposable app and multiple displays remains necessary before
claiming the behavior works on desktop.

## Source references

[Recovery controller](../../../Sources/AppBundle/recovery/WindowRecoveryController.swift),
[journal](../../../Sources/AppBundle/recovery/WindowRecoveryJournal.swift),
[parking predicate](../../../Sources/AppBundle/layout/WorkspaceWindowReveal.swift),
[parking tests](../../../Sources/AppBundleTests/ui/WorkspaceWindowRevealTest.swift),
[recovery state](../STATE.md),
[restart identity](002-restart-identity.md).
