# ADR-013: Predictable workspace navigation in the sidebar

Status: Accepted by the Product Manager. Numeric target changes require a separate decision.

## Problem

A workspace click may offer to relocate the workspace, while a menu or shortcut
normally focuses it on its existing display. Numeric labels can also be hard to
distinguish from internal workspace names during troubleshooting or after reordering.

## Proposed decision

Make an ordinary sidebar click select the workspace on its owning display, using
the same operation as the menu and shortcuts. Keep Bring Workspace Here as an
explicit action with its existing ownership and force-assignment rules. Send and
Send and Follow move only the selected window.

Use one display label across workspace destinations and diagnostics. Before
changing automatic numbering, verify which cases change the label and show a
compatibility report for existing numeric shortcuts. Preserve internal identity
and existing persistent workspace names. Any migration of numeric targets will
need a separate decision if the current data cannot retain the same mappings.

## Numeric shortcut compatibility

Automatic numbers currently follow sidebar order and can compact when an
earlier automatic workspace disappears. Explicit persistent numeric names
reserve their slots. Since numeric commands resolve displayed numbers,
freezing automatic labels or changing what reorder means could alter current
shortcut targets. This change keeps that resolution intact.

## Alternatives and trade-offs

Keep the confirmation and rename the action to make relocation more apparent.
That retains a shortcut for users who regularly move workspaces, but still makes
ordinary sidebar selection differ from the keyboard and menu. Explicit relocation
takes one more action and makes the result predictable.

## Verification

On two displays, select an already visible or hidden workspace from the other
display. Check ownership, focus, and the existing display's workspace. Then run
Bring Workspace Here explicitly and confirm behavior for disconnected and
force-assigned displays. Check that no numeric shortcut is silently remapped.
