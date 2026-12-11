# ADR-015: Number workspaces in sidebar order

Status: Accepted order model; stored-number mechanism superseded by [ADR-017](017-positional-workspace-numbering.md). Supersedes ADR-014's stable-number behavior for explicit reordering.

## Problem and proposed behavior

When a user reorders workspaces, numbered Go and Send targets currently remain
attached to their original workspace. Instead, after an explicit reorder,
assign the available positive numbers to numbered workspaces in sidebar order.
For example, moving numbered workspace 6 before 1 makes it target 1 and shifts
the other numbered workspaces. A custom sidebar label stays with its workspace.
Letter-identity workspaces retain their identity and do not consume a number.
Workspace identity, project membership, display ownership and window trees stay
unchanged. A no-op or cancelled drag changes nothing.

## Existing shortcut configuration

Bindings specify commands, not a workspace identity inferred from a key. For
example, `alt-w = "workspace 3"` currently targets numeric slot 3, while
`alt-w = "workspace W"` targets letter W. Changing the former to follow a
particular workspace would require rewriting configuration or a new binding
model. The proposed rule keeps commands unchanged: numeric targets follow the
renumbered slots and letter targets remain attached to their letter identity.
Custom labels do not determine whether a workspace is numbered or lettered.

## Compatibility and migration

Retain the existing optional saved number field and restore existing numbers on
startup without renumbering. On a successful explicit reorder, update numbers
in the affected project and persist the resulting order and numbers together.
Configured persistent numeric workspaces currently reserve fixed numbers and
cannot be dragged; keep their reservations, allocate other numbers around them,
and do not silently change configured names or TOML. Existing `--name` commands
continue to target internal identity. Other projects and display ownership do
not change. Change Number remains an explicit override; a later reorder assigns
numbers from the new order again.

## Alternatives and trade-offs

Keeping ADR-014 avoids redirecting shortcuts but conflicts with the requested
sidebar behavior. Rewriting bindings on drag would preserve key-to-workspace
associations, but introduces config mutations and ambiguity for multiple or
compound bindings. Slot-based commands keep configuration intact, at the cost
that numeric shortcuts and rules now reach a different workspace after reorder.

## Verification

Test moving numbered workspaces in both directions, mixed letter and numbered
workspaces, custom labels, numeric and letter Go/Send targets, fixed numeric
reservations, no-op/cancel, project isolation, and restoration after restart.
Check live window membership, layouts and display ownership. Run `make check`
and separately validate the sidebar gesture on macOS.
