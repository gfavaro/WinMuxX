# ADR-017: Positional workspace numbering (upstream model)

Status: Accepted. Supersedes ADR-014 entirely and ADR-015's stored-number
mechanism. Presentation order itself remains ADR-015/upstream: registry
(`workspaceOrder`) verbatim, most recently confirmed against upstream WinMux.

## Problem

Four numbering systems coexisted and disagreed in public: internal creation
names, stored stable numbers (ADR-014, narrowed by ADR-015), restored numbers,
and binding-derived Go keys. Surfaces derived display numbers from different
sources, producing user-visible mismatches (sidebar vs tray vs CLI vs menus,
e.g. a workspace displayed as 2 in the sidebar, 7 in the tray, and 5 in its
tooltip), plus an allocator with cache, renumber-on-reorder, and
compact-on-collect machinery whose only purpose was keeping those sources
consistent.

## Decision

Adopt upstream WinMux's model exactly:

- **Order is one thing.** Presentation order is `workspaceOrder` verbatim.
  Dragging updates the registry; frozen-world restore rewrites it from the
  envelope. Every surface (sidebar, CLI listings, menus, palette groups,
  swipe, next/prev) presents that order.
- **Numbers are positions.** Automatic workspaces are numbered 1..N by their
  place among automatic user-facing workspaces, computed live. There is no
  stored number: reordering re-derives numbers everywhere at once, and
  `alt-N` / `workspace N` always reach the Nth automatic space. `workspace
  --name X` remains the identity-addressed form.
- **Explicit names display verbatim.** Persistent and explicit workspaces
  show their configured names (numeric persistent names display their number)
  and are not numbered by the allocator. Mixed sets can therefore display
  repeated or out-of-sequence numbers, as upstream does.
- **Labels are display-only text.** A custom label shows bare (no
  "Workspace " prefix in the sidebar); numeric-only labels are ignored
  (they collide with positional numbers) and numeric rename commits reset.
- **Bindings never name workspaces in the UI.** The fork-only Go-key display
  layer (`workspaceNavigationShortcut` as a naming source) is removed from
  titles, badges, and tray text; the lookup remains for palette subtitles
  and diagnostics, where showing a binding is informative, not naming.

## Compatibility and migration

Persisted `stableWorkspaceNumber` / `restoredDisplayIndex` fields remain
read-compatible but no longer feed numbering or ordering; old snapshots
restore order from the persisted registry order, which restore already
rewrites. Existing TOML is unchanged in meaning: numeric targets were
already resolving positionally for automatic workspaces in most paths.
Internal names, rules, and recorded `--name` shortcuts are unaffected.

## Alternatives and trade-offs

- **ADR-014 stable slots** (previous): numbers stick to workspaces across
  reorders and restarts, at the cost of the allocator above and permanent
  divergence between position and number. Rejected by the user in favor of
  “alt+2 goes to the second space every time.”
- **Identity = key** (sidebar always sorted 0–9/A–Z by binding key):
  simplest naming story, but destroys custom arrangement, breaks saved
  references on rebind, and cannot represent multi-character labels.
- **Keep fork display-index sort:** presentation derived from computed
  numbers instead of the registry created a second ordering source that
  could scramble labels whenever numbers drifted from positions (the
  original ADR-015 bug). Verbatim registry order removes the class.

## Verification

Naming, presentation-order, retention, reorder, restart, persistent-config,
action-menu, and workspace-command suites encode the upstream semantics
(explicit names verbatim and reserving nothing in automatic numbering;
automatic positions first for numeric targets, `--name` for identity).
Live checks: sidebar/CLI/menus order identical, `workspace N` lands on the
Nth card, drag reorder renumbers everywhere at once, labels bare.
