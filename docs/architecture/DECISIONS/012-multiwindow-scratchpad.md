# ADR-012 Multiwindow scratchpad

Status: Accepted by the Product Manager.

## Decision

Extend ADR-009 with a session-only queue. Each entry keeps its home workspace.
One entry can be shown on each visible workspace. Toggling on a workspace with a
shown entry parks it and moves it to the back of the queue. Otherwise it summons
the front entry, parking it on its previous display first if needed.

Return Home releases the entry as a float at home. Tile Here explicitly releases
and tiles the shown window on the current workspace. Stash on a shown entry also
performs Tile Here.

## Alternatives and compatibility

An ownerless queue would simplify floating across displays but would lose home
and project identity. A single shown entry globally would simplify focus
restoration but prevent using scratchpad tools on two displays at once.

Retain the existing recovery journal and workspace snapshot format. No migration
is needed. Keep all existing commands and bindings. Membership and queue order
last only for the current process.

## Risks and verification

Restore previous focus on the workspace from which a window is hidden or
transferred. Preserve recovery data when parking or frame confirmation fails.
Test queue order, home ownership, release, display disconnect, close, disable,
and failed native writes. Verify the two-display workflow separately on macOS.
