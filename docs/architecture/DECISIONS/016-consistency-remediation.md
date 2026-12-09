# ADR-016: Consistency remediation — fix drift now, stage structural unification

- Status: Accepted by the Product Manager on 2026-12-09 (Phase 2 accepted
  the same day; implemented in slices, progress below)
- Date: 2026-12-09

## Context

A whole-tree consistency audit (2026-12-09) found drift between documentation
and code, fork-branding leftovers in user-visible strings, dead upstream-era
scripting, and several parallel implementations of the same behavior. The
number 016 is used because 008–015 are reserved by in-flight work in the main
checkout; renumber on merge if those land first.

## Decision

Phase 1 (this change, no behavior or contract change): correct the stale
claims (Swift 6.4.2 pin, Settings-key mechanisms, fork-build build-info
linking, Scrolling persistence per ADR-004, README Settings pages), fix the
broken `winmux` CLI examples (the binary is `winmuxx`), rebrand user-visible
`"WinMux…"` strings to WinMuxX, delete the ungeneratable generated-file
headers' dead references, the vestigial `ShellParserGenerated/` skeleton, the
unreferenced `native-spaces-fixture.swift`, and the unreferenced 14 MB
`demo.mp4`; remove the native-Spaces branches from `script/smoke.sh` (the
doctor output they matched is never emitted; WinMuxX has one backend);
remove dead `script/setup.sh` shims and the broken/unused `install-dep.sh`
options (`--bundler` needs a Gemfile that does not exist; `--complgen`,
`--swiftlint`, `--swiftformat` have no configs or callers); wire Periphery
up as a manual `make periphery` target so the `periphery:ignore`
annotations are reviewed by something; enforce `--force-resolved-versions`
on the plain build paths, not only in `make check`; run CI on docs pushes
to main (the contributor-guidance checker is part of `make check`); pin
Python via `.python-version` in both workflows; detect an upstream WinMux
or duplicate WinMuxX process in `doctor`; replace the one production `try!`
(JSON string quoting in Settings) with a hand-written escaper; fix the
`MoveWorkpsace…` filename typo.

Phase 2 (accepted 2026-12-09; implemented in slices — see progress below):

- Unify the three Dwindle/Tile geometry stacks (`DwindleGeometry`,
  `DwindleLayoutGeometry`, `DwindleChildFrames`, legacy
  `layoutRecursive` paths) behind one pure geometry core shared by layout,
  preview and minimum-extent computation.
- Converge process-lifetime singletons and bare `Task {}` spawns onto the
  `WinMuxRuntime` owner and its `runtime.task`/`throwingTask`, with one
  shared generation-token type replacing the independent `UInt64` counters.
- Replace the abstract-by-`die` `Window` base class with the protocol-based
  design, and converge the three fatal idioms (`!`/`as!`/`try!`,
  `die`/`orDie`, `preconditionFailure`) on propagated errors.
- Deduplicate the eight tree-`visit` implementations, the three
  Dock-swipe protocol implementations, the search-field coordinators, and
  the per-view Settings persistence shims.

## Why this approach

Phase 1 removes every user-visible and documentation inconsistency without
touching layout contracts, persistence schemas, or public surfaces.
Structural unification is the highest-risk class of change in this codebase
(layout geometry and runtime ownership are load-bearing contracts); staging
it behind this ADR keeps each phase independently reviewable and testable.

## Alternatives considered

Fix everything in one sweep (rejected: geometry/runtime unification cannot
be verified responsibly in a single diff, and governance requires per-decision
approval for contract changes). Fix docs only (rejected: leaves broken CLI
examples, dead scripts, and the lockfile enforcement gap in place).

## Compatibility

Deliberately unchanged: the `WINMUX_*` public environment variables, the
`during-winmux-startup` TOML key, SketchyBar item names (`winmux.workspace`,
`winmux.mode`), `WinMux.*` debug-windows JSON keys, the `dev.winmux` drag
UTI, the config-migration chain, and the `WinMux-GF` support directory.
Each is a user-facing or persisted compat surface; renaming any of them
needs its own migration decision. The runtime-error attachment filenames
change from `winmux-runtime-error*.txt` to `winmuxx-runtime-error*.txt` to
match the dialog that names them; nothing reads those files back.

## Consequences

`make check` now also fires on docs pushes to main. `make build` and
`fork-build` reject a stale `Package.resolved` instead of silently
rewriting it. `doctor` warns about a running upstream WinMux or a second
WinMuxX instance. Phase 2 items remain open work, tracked here rather than
in prose scattered across guides.

## Risks

Phase 1 is mechanical; the main risks are a missed test asserting an old
brand string (mitigated by running the full gate) and Periphery's manual
target being untested in CI by design. Phase 2 risks are recorded per item
when each is proposed for acceptance.

## Phase 2 progress (2026-12-09)

Done, each verified by focused tests then the full gate:

- `TreeNode.visitNodesRecursive(_:)` is the one preorder walker; the plain
  traversals (leaf-window collection, Scrolling topology signature, public
  state containers, window-tab container collection) use it. Pruning and
  `nodeCases`-keyed walks (agent pane info/relations, tab-group walks) keep
  their own recursion by design.
- `TilingContainer.splitChildFrames(in:gaps:physical:asLayout:…)` is the one
  layout-to-child-frames dispatch for split layouts; `dwindleGeometry`,
  `materializeDwindle` and `adoptDwindleSpirals` all consume it (with the
  Master/tab-group full-rect fallback and explicit-layout override preserved
  per caller). The AX layout walk deliberately does not: it needs physical
  *and* virtual tile frames and frames recomputed per container between
  awaits, so it keeps using `tileChildFrames` directly.
- `TreeNode.minimumLayoutExtent` now reduces over `LayoutMinimumSnapshot`
  (the same core Dwindle placement measures with) instead of re-implementing
  tile/tab-group aggregation in `layoutRecursive.swift`; the root-Dwindle
  delegation and the no-rectangle fallback are preserved exactly.

- `Generation`/`GenerationCounter` (Common) are the shared generation-token
  types. `RefreshCoordinator`'s three counters migrated first: scheduling
  decisions (`Admission.start`, `finishScheduled`, `beginLight`,
  `owedAfterLight`) and `RefreshActivationContext` carry `Generation` tokens,
  compared via `isCurrent`; the `UInt64` accessors remain as the raw-value
  facade for event records and tests. Other owners' `UInt64` counters
  (palette, windows, reveal/…) migrate opportunistically onto the same types.

- Stored-task owners schedule through `runtime.task`, binding the task to the
  owning runtime at creation instead of inheriting whatever context the
  callback happened to run in: public-state publication (replacing a manual
  weak-owner + `withValue` dance), `FrameRecovery` settle tasks,
  `HiddenWorkspaceWindowRecovery` batches, and `WindowMotion` deadline tasks
  (whose counter also migrated to `GenerationCounter`). `SecureInputPanel.shared`
  is now a `let`, like every other singleton. Remaining bare `Task` sites are
  mostly UI/event-callback spawns whose bodies already resolve `runtime`
  at execution; they migrate only where a stored task can outlive its
  originating binding.

- Fatal-idiom inventory argued to a policy rather than a sweep: `die`/`dieT`
  stays the diagnostic crash for unreachable internal invariants (tree
  mutation contracts, parser invariants, uninitialized task-local state) —
  continuing silently there would corrupt the tree, and the dump is the
  bug-report artifact. `try!` is zero in production. Converted where failure
  was actually reachable: `TreeNode` user-data reads now cast conditionally
  (`as?`), the debug-dump `prettyValue` walk now type-ID-guards its element
  cast (previously the one unguarded `as!`), and the `Window` base-class
  stubs name their method in the `die` message, with the abstract-by-`die`
  pattern and the default-`false` state queries documented on the class.
  All other AX `as!` casts sit directly behind `CFGetTypeID` checks (Swift
  rejects conditional casts to CoreFoundation types outright), and the
  remaining `orDie()` sites are invariant- or parser-guarded.

- The AX layout walk now consumes the same `splitChildFrames` dispatch
  (extended with each tile's virtual frame), still recomputing frames per
  container between awaits as before.
- Contained `UInt64` counters migrated to `GenerationCounter`:
  SwitcherPalette presentation, NoticePanel, scrolling minimap, monitor
  configuration observer, SettingsDraft saved-values, SideFilteredHotkeys
  recovery, `MacWindow` frame requests, `Window` native-state observations
  (token API now returns `Generation`; event records use `.raw`), and
  `TreeNode` binding generation (read-only `UInt64` facade kept for frozen
  snapshots). Persisted counters (`PersistedAppMinimums`) and exported
  session/wallpaper generations keep their `UInt64` shapes.
- `FrameRecovery` and `WindowMotion` are runtime-owned (`runtime.frameRecovery`,
  `runtime.windowMotion`) instead of process singletons, so test fixtures get
  fresh budgets/jobs per runtime; their display-link clocks already retained
  the instance directly. The remaining process-lifetime UI singletons
  (`TrayMenuModel`, sidebar/palette controllers) stay shared by design —
  they own AppKit surfaces that outlive any one runtime binding.
- `SearchFieldCoordinatorBase<Command>` carries the shared search-field
  delegate plumbing (text-change routing, marked-text policy hook,
  selector-to-command template); the palette, sidebar and Settings fields
  keep their genuinely different focus scheduling and command mapping as
  overrides. Settings panes conform to `SettingsPersisting`, which supplies
  the formerly per-view `persist`/`persistRootBool`/`persistRootString`/
  `persistConfig` one-liners from one extension; Mode options keeps its own
  document-edit save, which is a different mechanism.

Post-audit hardening (same day, from the dialog/loop/blocking review):
modal dialogs are their own classification (`.modalDialog`) bound floating
instead of to the popup container; the classification is stored on the
window (`axClassification`) and dialogs/modals are exempt from
tab/fullscreen parking (`parkHiddenLayoutWindow`, `revealsWithWorkspace`),
modals additionally never park with a hidden workspace; popup rechecks now
run at 1/3/10/30s; a failed park write no longer leaves the window logically
hidden; the side-filtered hotkey tap stands down while Secure Event Input
is on. Observer callbacks take the windowId from their subscription context
instead of a synchronous AX round-trip; refresh follow-up chains are spaced
50ms apart after 100 consecutive handoffs. Bounded waits elsewhere: fatal
cleanup gets the signal path's 10s deadline, the one-shot CLI read times out
at 120s, server connections cap at 1000 requests, the `.git` ancestor walk
stops at the filesystem root, and the AX dump aborts on the first unanswered
read under a 10s budget with 1s element timeouts. Deliberately unchanged:
synchronous config/state writes on quit/save paths (by design — async would
risk data loss at exit) and modal confirmation alerts.

Assessed and deferred with reasons (each is its own later slice, not done
silently here):

- Merging the AX layout *traversal* with the pure geometry walk into one
  traversal: outputs and side effects still differ (AX application with
  per-container frame recomputation between awaits vs pure frame maps);
  frame computation is unified above, and a single traversal would need the
  AX walk to tolerate precomputed frames across awaits — a behavior
  decision of its own.

## Evidence

Audit findings with file:line references were reproduced against the clean
tree at implementation time; `make check` is the verification gate.
