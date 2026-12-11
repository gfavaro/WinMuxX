# ADR-014: Keep numbered workspace targets stable

Status: Superseded by [ADR-015](015-workspace-order-numbering.md) for explicit reordering, and entirely by [ADR-017](017-positional-workspace-numbering.md) (upstream positional numbering).
Existing numeric shortcut destinations take priority during migration.

## Problem

Automatic numbers follow sidebar order and can compact after a workspace closes.
The same number is also a shortcut and command target, so rearranging the list
can redirect a learned shortcut.

## Proposed decision

Treat a numbered workspace as a stable slot within its project. At upgrade, use
the number that previously reached each workspace through Go and Send. Existing configured numeric workspaces keep their reserved numbers.
Afterward, moving a workspace in the sidebar changes its order only. Display
moves and temporary emptiness keep its number. A deleted workspace frees its
number for new workspaces without changing the numbers of survivors.

Use a stored workspace number separate from internal identity and sidebar order.
Resolve existing numeric go/send shortcuts against the stored slot. Preserve
internal-name resolution with --name and preserve user labels as aliases for
presentation. Renumbering is explicit and warns when it changes a shortcut target.
Use the existing restart workspace snapshot with an additive optional number,
assign legacy numbers only after restoring the old presentation, and reject or
report conflicting assignments before persisting. Existing TOML remains valid.

## Alternatives and trade-offs

Keep ordinal numbers and surface their instability. That preserves today’s
reordering behavior, but retains the destination surprises. Persisting stable
slots makes the sidebar order independent and can leave deliberate gaps.
Projects keep independent number spaces.

## Acceptance

Before and after migration, confirm each existing numeric shortcut selects and
sends to the same workspace. Then reorder, remove an earlier slot, restart,
switch projects, and disconnect a display. Confirm remaining numbers stay
stable. Verify configured slots, existing restored numbers, missing numbers,
and collision handling.

## Migration conflict found before implementation

In a project without configured persistent workspaces, the sidebar uses the
one-based position in the presented list. Numeric Go and Send use the automatic
display index, which may be a sparse restored number. For example, occupied
restored slots 1 and 5 can appear as Workspace 1 and Workspace 2 while target
5 selects the second workspace. Both legacy mappings cannot be preserved under
one stable number. Approved tie-break: preserve working numeric Go and Send
targets, then give unnumbered workspaces their displayed number when available,
or the lowest free number. The sidebar would show the authoritative target.



## Automatic collection

In projects without configured persistent workspaces, collecting an empty
automatic workspace compacts the surviving automatic numbers in their prior
numeric order. Reordering and display moves still preserve numbers. Projects
with configured fixed workspaces retain their slots during collection. An
unused draft without an assigned number cannot trigger renumbering.
