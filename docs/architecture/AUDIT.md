# Architecture audit and hardening backlog

## Plain English overview

The implementing agent examined the reconstructed design critically. A separate agent did not perform this review. Findings distinguish demonstrated implementation properties from hypothetical failures. This documentation review did not establish a P0 or confirmed P1 defect. Priorities describe the value of investigation. A risk is not proof of a user-visible bug.

## Architectural rules

Existing: preserve working behavior and recovery data. Proposed: prioritize confirmed correctness defects before restructuring; every task SHOULD specify observable acceptance and regression coverage. Significant contract changes require the approval process in [governance](GOVERNANCE.md).

## Technical reference: findings

| ID / severity / confidence | Description and evidence | Impact, affected components and recommended action | Verification / complexity |
| --- | --- | --- | --- |
| AUD-001 / P2 / High | **Resolved by [ADR-004](DECISIONS/004-scrolling-offset-persistence.md):** the offset is now always saved. Original finding:  snapshot saves `scrollingOffset` only when Scrolling is current, although runtime retains Scrolling state while in another arrangement. [FrozenWorkspace](../../Sources/AppBundle/tree/frozen/closedWindowsCache.swift), [state](../../Sources/AppBundle/tree/ScrollingWorkspaceState.swift). | Potential loss of prior strip position after restart in another mode; workspace, snapshots and Scrolling. Confirm desired behavior with PM before changing persistence. This is a documented limitation, not a proven defect. | Test switch away, restart, return with multiple columns and compare offset; Medium. |
| AUD-002 / P2 / High | Observed: a 2026-11-23 native report found one of two identical remote-desktop windows moved to another workspace after install. ADR-006 added optional frame evidence; current matcher then pairs unresolved equal-count ties by sorted WindowServer ID. Missing metadata can still prevent a safe match. [matcher](../../Sources/AppBundle/tree/frozen/RestartWindowIdentity.swift), [decision and native report](DECISIONS/006-restart-frame-evidence.md). | Placement may not return or can be wrong when identical windows reopen in a different order and frame evidence cannot distinguish them. The current tie and frame tests are synthetic; no native post-fix regression run is recorded. | Use a disposable multi-window app to inspect actual AX identity, close/reopen it in a different order, and verify saved workspace placement. Keep ambiguous cases unmatched unless native evidence supports a safer discriminator; Medium. |
| AUD-003 / P2 / High | Observed: arrangement-specific state is separate but tree, commands, focus and transition logic cross modes. [transition](../../Sources/AppBundle/tree/MasterLayout.swift), [focus command](../../Sources/AppBundle/command/impl/FocusCommand.swift). | A change in one mode can affect another; workspace, layouts and commands. Pairwise coverage now exists ([ArrangementTransitionMatrixTest](../../Sources/AppBundleTests/tree/ArrangementTransitionMatrixTest.swift)), and one of 19 recent layout fixes was cross-layout (see below). No boundary change is recommended now; revisit if cross-layout fixes recur. | Assert live membership, group boundaries and focus in mixed-mode round trips; Medium. |
| AUD-004 / P2 / Medium | Observed: runtime model, native window state, focus hints and persisted snapshots are distinct representations; AX failure and asynchronous events can delay synchronization. [refresh](../../Sources/AppBundle/layout/refresh.swift), [reliability](../RELIABILITY.md). | Potential stale placement or focus; refresh, AX and recovery. Extend targeted failure/interleaving tests, preserving existing budgets. | Inject timeout, delayed destroy and explicit selection; assert later convergence and unrelated app progress; Medium. |
| AUD-005 / P2 / Medium | Observed: viewport keys use coordinates while connected/disconnected matching also records UUID. [identity](../../Sources/AppBundle/tree/WorkspaceIdentity.swift), [registry](../../Sources/AppBundle/tree/WinMuxWorkspaceState.swift). | Topology churn or absent/ambiguous UUID can complicate restoration; display and workspace state. Test realistic sequences and record unresolved cases. | Automated UUID/coordinate cases plus physical hotplug; Medium. |
| AUD-006 / P3 / High | Observed: private AX/WindowServer symbols and Dock event taps depend on platform behavior. [private header](../../Sources/PrivateApi/include/private.h), [border](../../Sources/PrivateApi/border.m), [Dock](../../Sources/AppBundle/mouse/DockWorkspaceSwipe.swift). | OS updates can affect window identification, borders or gesture input. Maintain capability diagnostics and fallback tests; do not claim private API guarantees. | Test unavailable symbols and gesture tap recovery; real macOS matrix; Medium. |
| AUD-007 / P3 / Medium | Observed: settled-model invariant checker is explicit and read-only, not a global enforcement gate. [checker](../../Sources/AppBundle/runtime/ModelInvariantChecker.swift). | Some corruption may be diagnosed late; model/diagnostics. Use it at selected test boundaries before considering runtime invocation. | Assert no violations after representative commands and restore, including special containers; Small. |

### Existing coverage and remaining gaps

[NormalizeContainersArrangedTest](../../Sources/AppBundleTests/tree/NormalizeContainersArrangedTest.swift) covers Dwindle round trips through Master, Tabbed and Scrolling. [WorkspaceTabbedArrangementTest](../../Sources/AppBundleTests/command/WorkspaceTabbedArrangementTest.swift) covers saved tab selection and a return to Dwindle. [RestartWorkspaceTest](../../Sources/AppBundleTests/tree/RestartWorkspaceTest.swift) covers ambiguous titles, reused IDs, delayed windows and later metadata. [MonitorWorkspaceNavigationTest](../../Sources/AppBundleTests/command/MonitorWorkspaceNavigationTest.swift) covers selection, explicit movement, assignment and model disconnect/reconnect. [OverlappingRuntimeEventsTest](../../Sources/AppBundleTests/runtime/OverlappingRuntimeEventsTest.swift) holds observations across workspace changes and display topology changes.

[ArrangementTransitionMatrixTest](../../Sources/AppBundleTests/tree/ArrangementTransitionMatrixTest.swift) switches a workspace with a nested Dwindle split, a tiles wrapper, a two-window tab group, a floating and a minimized window through all 12 ordered arrangement pairs and back. It asserts membership without duplicates, tab group order, focus, a clean model invariant scan, and unchanged Dwindle frames on return. These tests do not establish behavior under concurrent native events. [ScrollingReceiverLifecycleTest](../../Sources/AppBundleTests/ui/ScrollingReceiverLifecycleTest.swift) covers the horizontal receiver across arrangement and display-ownership changes. These tests do not establish physical disconnect or gesture delivery. Extend these fixtures for a specific missing case rather than repeat an existing scenario.

### Layout fix history (2026-09-20 to 2026-11-19)

The 19 commits matching "fix" or "regress" that touched `layout/` or Master, Tabbed or Scrolling tree files were classified by their diffs and messages.

| Kind | Count | Commits |
| --- | --- | --- |
| Cross-layout bug | 1 | `e3b22991` (Master read an old Dwindle tree as fewer groups) |
| Refresh, lifecycle or focus (layout-independent) | 11 | `0c88a5d9`, `53da5b6c`, `85307c37`, `84105dcc`, `5d92aa07`, `e28f7ad8`, `7711e6af`, `e8f2416c`, `c95dd9e3`, `823df14e`, `b9af157b` |
| Feature, removal or option retirement | 4 | `c0de6016`, `479d8474`, `7824b457`, `5dfea59f` |
| Warnings, deprecations or overlay fixes | 3 | `bb4573c2`, `a36ba0f8`, `0bf09066` |

Arrangement coupling has not been a recurring source of defects in this period.

## Backlog

All tasks are **Proposed** and unapproved. This baseline includes no production change.

| Phase / task | Plain English outcome; contracts and prerequisites | Measurable acceptance, complexity and regression risk |
| --- | --- | --- |
| A — Correctness: investigate reported failures | No confirmed critical defect was found. Triage real reproductions first; INV-001/002/004/007. Prerequisite: reproducible user case. | Reproduce on unchanged revision and add a failing regression test; size depends on defect. Risk: false positives from native timing. |
| B — Boundaries: transition matrix (AUD-003) — **done** | Make cross-layout effects visible without redesign; INV-005/006. Prerequisite: agree test fixtures and expected existing behavior. | Cover each pair of Dwindle/Tabbed/Scrolling/Master with nested groups, membership and focus assertions; Medium. Risk: tests accidentally encode unintended behavior. |
| C — Reliability: identity and restore (AUD-002/004) | Detect ambiguous restore safely and demonstrate later convergence; INV-004/007/010. Prerequisite: representative metadata and failure cases. | Matcher cases and delayed creation/timeout tests pass without wrong placement or unrelated-app starvation; Medium. Risk: overly eager matching moves the wrong window. |
| C — Reliability: display lifecycle (AUD-005) | Show workspaces remain reachable across topology changes; INV-002/003/008. Prerequisite: test fixtures and access to two displays for native validation. | Disconnect/reconnect and resolution sequences retain or expose each workspace, with separate physical results; Medium. Risk: policy change could unexpectedly move workspaces. |
| C — Reliability: Scrolling restart policy (AUD-001) — **done, [ADR-004](DECISIONS/004-scrolling-offset-persistence.md)** | Decide whether the old strip position should survive restart when another arrangement is active; INV-005/010. Prerequisite: PM decision and proposed schema ADR if changed. | Explicit behavior documented and covered by restart/transition test; Medium. Risk: stale offsets and compatibility with older snapshots. |
| D — Maintainability: diagnostics and platform fallbacks (AUD-006/007) | Make unresolved model/platform failures easier to identify; INV-001/007. Prerequisite: failure scenarios. | Tests exercise missing symbols and checker after representative settled operations; Small to Medium. Risk: excessive diagnostics or work on the main thread. |

## Failure modes

Prioritization can overstate hypothetical risk or hide an actual defect. Promote a finding only with reproduction and impact. Retain evidence. Do not “fix” data loss by deleting user state.

## Open questions

Unknown: independent reviewer availability, physical hotplug behavior and production frequency of ambiguous identities. No architecture-wide automated coverage percentage or performance baseline was measured.
