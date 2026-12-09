# ADR-009: Scratchpad window residency

Status: Accepted by the Product Manager

The entry count and release behavior are amended by [ADR-012](012-multiwindow-scratchpad.md).

## Context

A scratchpad makes utility windows available on the focused display without
rearranging its workspace. WinMuxX currently associates floating windows with a
workspace. Hidden windows require recoverable frames, and display selection must
preserve workspace ownership. A scratchpad changes window residency and needs an
explicit contract before implementation.

## Proposed decision

Keep one session-only scratchpad. Each entry retains its home workspace and
project. Accept individual floating and ordinary tiled windows. Convert a tiled window
to a float in its home workspace only after confirmed parking. This lets its
layout reflow and defines Return without recreating the previous split. Stash records a recoverable
frame before parking the window. Summon displays an entry as a float on the
focused display without modifying that display's workspace tree. Hide it on a
workspace switch and restore focus. An explicit return releases it as an ordinary
floating window on its home workspace. The existing recovery journal remains the
source for restoring windows after termination or failure. Scratchpad membership lasts for the current process. Keep one summoned window
at a time and clamp its frame to the destination display's usable area. Reject
windows inside tab groups, native fullscreen windows, and minimized windows in
the first version. Start disabled and make shortcuts user-configurable.

When the summoned display disconnects, park the entry and let the existing
workspace policy choose focus. Closing a window removes the entry. Use the
existing workspace deletion fallback for the home workspace. If that operation
cannot establish a successor, release the window before deleting its home.
Disabling scratchpad releases entries as ordinary floats. If a native operation
fails, retain the recovery data and expose the failure rather than marking the
operation complete.

Pinning is a separate future feature. A pinned float retains its home workspace
and is visible across workspaces on one display. An entry cannot be pinned and
in the scratchpad simultaneously.

## Alternatives and trade-offs

An ownerless scratchpad, as in Spaceman, simplifies workspace-independent
visibility but requires a new owner and a rule for returning windows to projects.
Retaining home membership supports project identity but requires visibility and
focus paths to distinguish a summoned window from its home workspace. Persisting
scratchpad membership across restarts is more convenient but adds matching and
schema complexity. Retaining the original tile location would require restoring
nested structure that may have changed while the window was absent.

## Compatibility and risks

Existing workspace snapshots and TOML remain readable without migration. Reuse
existing recovery data rather than overwriting it. Window closure, home workspace
deletion, display disconnect, native frame rejection, tab groups, shutdown and
unexpected termination need explicit handling before implementation. Verify
identity and actual frame before treating recovery as complete. Avoid recording
scratchpad membership in the existing snapshot unless a later decision approves a
schema change.

## Verification

Test stash, summon, hide and return with two workspaces and displays, including
focus and unchanged destination tiles. Cover failed parking, app exit, display
disconnect, feature disable, shutdown and crash recovery. Validate real native
window movement separately from model tests.

## Implementation prerequisite

Introduce a single resolver for a managed window's presentation destination.
Initially derive it from the existing workspace policy and preserve the current
behavior. Route parking, floating reveal and native focus eligibility through
that resolver. Keep the workspace tree and restart snapshot as the source of
membership. Then add scratchpad as an alternate presentation state.

The current refresh path chooses parking and reveal by walking workspace trees.
The native reveal also validates the window's owning workspace after the AX
round trip. A command that directly moves a window would race these paths and
could re-park a summoned window or reveal a stashed one on the next refresh.
Validate unchanged workspace switching, tab concealment, Scrolling, and
floating reveal before adding the alternate presentation state.
