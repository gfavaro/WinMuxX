# Architecture decision records

These records document observed implementation. They do not claim that a particular meeting approved every detail. New changes use Proposed until the Product Manager explicitly accepts them. Use a stable numbered filename. Describe context, decision, rationale, alternatives, consequences, risks, evidence and date. Superseded records link their replacements.

- [ADR-001: Virtual workspaces and display ownership](001-virtual-workspaces.md)
- [ADR-002: Conservative restart identity](002-restart-identity.md)
- [ADR-003: Workspace arrangement state](003-arrangement-state.md)
- [ADR-004: Remember the Scrolling position across restarts](004-scrolling-offset-persistence.md)
- [ADR-005: Refresh scheduling rules live in RefreshCoordinator](005-refresh-scheduling-owner.md)
- [ADR-006: Use the last window frame to tell identical windows apart on restore](006-restart-frame-evidence.md)
- [ADR-007: Keep a workspace's display while that display is away](007-remember-absent-display.md)
- [ADR-008: Avoid full refreshes on ordinary clicks inside managed windows](008-avoid-refreshing-on-window-clicks.md) (Accepted)
- [ADR-009: Scratchpad window residency](009-scratchpad-residency.md) (Accepted)
- [ADR-010: Expose per-binding hotkey registration status](010-per-binding-hotkey-registration-status.md) (Accepted)
- [ADR-011: Automatically restore verified orphaned parked windows](011-automatic-orphan-window-recovery.md) (Accepted)
- [ADR-012: Multiwindow scratchpad](012-multiwindow-scratchpad.md) (Accepted)
- [ADR-013: Predictable workspace navigation in the sidebar](013-sidebar-navigation-and-workspace-labels.md) (Accepted)
- [ADR-014: Keep numbered workspace targets stable](014-stable-numbered-workspaces.md) (Superseded by ADR-015 and ADR-017)
- [ADR-015: Number workspaces in sidebar order](015-workspace-order-numbering.md) (Accepted; numbering mechanism superseded by ADR-017)
- [ADR-016: Consistency remediation — fix drift now, stage structural unification](016-consistency-remediation.md) (Accepted)
- [ADR-017: Positional workspace numbering (upstream model)](017-positional-workspace-numbering.md) (Accepted)
