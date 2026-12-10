# Settings necessity audit

Status: review complete; follow-ups (a) clock-detail picker and
(b) `menu-bar-background`/`enable-focus` to TOML-only implemented.
(c) legacy aliases remain scheduled for the next major.
(placement) is in [SETTINGS_TIERING.md](SETTINGS_TIERING.md); this audit
answers the prior question — does each item deserve to exist at all?

## Method

Every GUI control (73 registered `SettingsControl` cases plus grouped
editors) and every TOML-only key family (from the 21 reference sections)
was judged on: (1) does it observably change behavior — spot-checked by
tracing config keys to consumers outside Settings; (2) is it reachable
another way (macOS setting, CLI, TOML); (3) is the default already right
for almost everyone; (4) maintenance cost (GUI binding + persist +
reference text). No telemetry exists by design, so “usage” arguments are
structural, not measured.

Spot-checks (all consumed, none dead): `noop-beep` (HotkeyBinding),
shake-to-tile (WindowMouseInteractionShake), `fullscreen-height`
(SingleWindowGeometry), `menu-bar-background` (panel controller),
border order (WindowBorderController), dimming (InactiveWindowDimmer),
`start-workspaces-on-main-monitor` (initAppBundle), hover-bar hold
(WindowHoverBar), clock fields and focus filter (snapshot builders).

## Verdict summary

| Verdict | Count |
| --- | --- |
| Keep (Tier A/B placement as of the tiering work) | 66 of 73 registered |
| Already TOML-only (Tier C, implemented) | 7 registered + mode options + hex fields + per-display width row |
| Remove from GUI, keep TOML (new candidates) | 2 (`menu-bar-background`, `enable-focus`) |
| Merge GUI controls | 1 group (clock detail: seconds/date/weekday → one picker; keys stay) |
| Remove key entirely (scheduled) | 3 legacy sidebar aliases (see below) |

## Registered controls (73)

Tier column refers to SETTINGS_TIERING.md placement after Steps 1–2.

### General
| Key | Tier | Verdict | Evidence |
| --- | --- | --- | --- |
| `start-at-login` | A | Keep | First-run essentials; consumed at launch registration. |
| `auto-reload-config` | A | Keep | Behavior-critical (external edits applying silently). |
| `start-workspaces-on-main-monitor` | B | Keep | Consumed in initAppBundle; startup-only, multi-display niche. |
| `noop-beep` | B | Keep | Consumed in HotkeyBinding; one bool, real feedback value. |

### Appearance
| Key | Tier | Verdict | Evidence |
| --- | --- | --- | --- |
| `appearance` | A | Keep | Theme affects every surface. |
| `workspace-sidebar.chrome-style` | A | Keep | Selects glass vs solid everywhere. |
| `accent-color` | A | Keep | Personalization anchor for borders/tabs/indicators. |
| `menu-bar.indicator` | B | Keep | Defines what the status item shows. |
| `menu-bar.icon-appearance` | B | Keep | Only meaningful with icon indicator; correctly conditional. |
| `animations.enabled` | B | Keep | Motion on/off; Reduce Motion also respected. Quick Settings mirror (swapped in for workspace swipe). |
| `animations.duration-ms` | B | Keep | One knob, obvious effect. |
| `borders.enabled` | A | Keep | Mirrored in Quick Settings. |
| `borders.width` | B | Keep | Previewed live. |
| `borders.active-color` / `borders.inactive-color` | B | Keep | Picker-only now (hex duplicates removed). |
| `borders.order` | B | Keep | Consumed by WindowBorderController; behind/above is a real look difference. |
| `borders.exclude-apps` | C | Keep TOML | Comma list; reference example added. |
| `dimming.inactive-windows` | B | Keep | Consumed by InactiveWindowDimmer; 0% = off is discoverable. |

### Sidebar
| Key | Tier | Verdict | Evidence |
| --- | --- | --- | --- |
| `workspace-sidebar.enabled` | A | Keep | The surface itself. |
| `workspace-sidebar.display-mode` | B | Keep | Compact/auto-hide/expanded is the core rail choice. |
| `workspace-sidebar.position` | B | Keep | Left/right edge; odd to offer, cheap to keep. |
| `workspace-sidebar.menu-bar-background` | B | **Remove from GUI** | Only affects collapsed glass; expanded always frosted. TOML-only candidate missed in Step 2. |
| `workspace-sidebar.enable-focus` | B | **Remove from GUI** | Niche filter toggle; most users never enable it. TOML-only candidate. |
| `workspace-sidebar.width` / `collapsed-width` / `height-mode` | B | Keep | Sizing with sane presets + Custom escape. |
| `workspace-sidebar.show-clock` | B | Keep | Content toggle. |
| `show-seconds` / `show-date` / `show-weekday` | B | **Merge GUI** | Three booleans for one text line → one “Clock detail” picker (None/Seconds/Date/Weekday/Date+weekday); keys stay in TOML. |

### Windows & Layout
| Key | Tier | Verdict | Evidence |
| --- | --- | --- | --- |
| `automatically-tile-new-windows` | A | Keep | Quick Settings mirror; core behavior. |
| `default-root-container-layout` | A | Keep | Quick Settings mirror; pictogram picker earns its place. |
| `focus-follows-mouse` | A | Keep | Quick Settings mirror. |
| `auto-add-new-windows-to-tab-group` | B | Keep | Stacking behavior, one toggle. |
| `automatically-unhide-macos-hidden-apps` | B | Keep | Fixes a real macOS annoyance. |
| `default-root-container-orientation` | B | Keep | Consumed in splits; collapsed now. |
| `fullscreen-width` / `fullscreen-height` | B | Keep | Consumed in SingleWindowGeometry; presets exist but exact shares are legit fine-tuning. |
| `window-actions-hold` | B | Keep | Consumed by WindowHoverBar; collapsed now. |
| `follow-app-activation.enabled` | B | Keep | Focus-follows-apps is a headline behavior. |
| `follow-app-activation.exclude-apps` | C | Keep TOML | Comma list; reference example added. |
| `window-tabs.enabled` / `height` / `double-sided-windows` | B | Keep | Feature-defining; height gated on enabled. |
| `enable-shake-to-toggle-tiling` | B | Keep | Opt-in gesture, consumed, default-off discovery is via gesture list. Borderline, but one bool. |
| `enable-normalization-flatten-containers` | B | Keep | Layout-fit behavior; already in a disclosure. |
| `enable-normalization-opposite-orientation-for-nested-containers` | B | Keep | Same. |
| `scrolling.column-width` / `edge-preview` / `center-focused-column` / `minimap-enabled` | B | Keep | Scrolling layout is a first-class mode; each consumed. |
| `scrolling.width-presets` | C | Keep TOML | Text list; reference example added. |
| `master.size` / `master.side` | B | Keep | Master layout’s two real parameters. |
| `gaps.inner.*` / `gaps.outer.*` (×6) | B | Keep | Previewed sliders; per-display lists stay TOML (reference `gaps`). |

### Workspaces / Shortcuts / Automation
| Key | Tier | Verdict | Evidence |
| --- | --- | --- | --- |
| `workspace-swipe.enabled` (+ axis picker) | A | Keep | Settings Workspaces page (gesture section); axis is one picker. |
| `persistent-workspaces` | B | Keep | Core setup task; GUI list field is adequate. |
| `shortcuts-preset` | A | Keep | First-run choice (Custom/Rectangle). |
| `modifiers.alt/cmd/ctrl/shift` | C | Keep TOML | Implemented Step 2. |
| `after-startup-command`, `exec-on-workspace-change`, `on-focus-changed`, `on-focused-monitor-changed`, `on-display-changed`, `on-mode-changed` | B | Keep | Commands are text by nature; GUI text areas fit. |

## Grouped GUI editors

| Editor | Verdict | Evidence |
| --- | --- | --- |
| Setup Check + Diagnostics buttons | Keep | First-run recovery; the page’s purpose. |
| Shortcut recorder + bindings grid + search | Keep | The Shortcuts page itself. |
| Workspace availability/order + gesture settings | Keep | Core tasks. |
| Customize workspace shortcuts / overrides | Keep | Per-workspace bindings; already disclosure-collapsed. |
| Displays: move-workspace action | Keep | Action, not a setting; correctly disabled until choices made. |
| Displays: configured assignments | Keep (collapsed) | Selector semantics are TOML’s strength, but picker-based assignment is the discoverable path. |
| Displays: per-display lone-width row | Removed (Step 2) | Override chain belonged in TOML. |
| Windows: learned minimums + fit diagnostics | Keep | Self-repair surface; already disclosure-collapsed. |
| Windows: spacing preview + uniform picker | Keep | Preview makes the sliders honest. |
| Automation: rules table/editor | Keep | Table+form fits rule conditionals. |
| Automation: app map cards | Keep | Visual assignment is the GUI’s best case. |
| Automation: advanced tools (rule preview) | Keep | Diagnostic that prevents config-superstition. |
| Config Editor actions (Reload/Validate/Save) | Keep | Save correctly disabled when clean. |
| Quick Settings (sidebar) | Keep | Intentional 5-control mirror of everyday toggles; single persist path per key, no divergence risk found. |

## TOML-only key families (no GUI, by design or Step 2)

| Family | Verdict | Evidence |
| --- | --- | --- |
| `[mode.*]` bindings, timeout, indicator, exit-on-unbound | Keep TOML | Mode layer is opt-in/deep by design (see SHORTCUTS.md). |
| `[key-mapping]` custom key names | Keep TOML | Free-form notation; recorder already covers common cases. |
| `[[on-window-detected]]` conditions/`run`/`check-further-callbacks` | Keep TOML + rules GUI | Regex conditions exceed form widgets. |
| `[workspace.<name>]` layouts + `display.<selector>` tables | Keep TOML | Selector/precedence chains; GUI covers the common single-workspace case. |
| `[workspace-to-monitor-force-assignment]` selectors | Keep TOML | UUID/pattern selectors need text. |
| `[gaps]` per-display override lists | Keep TOML | GUI edits the constant default only, by design. |
| `display.<selector>.fullscreen-width` tables | Keep TOML | Precedence chain (reference `window-width`). |
| `[exec]` / `[exec.env-vars]` | Keep TOML | Infrastructure; PATH interpolation has no widget form. |
| `workspace-sidebar.monitor` | Keep TOML | Display filtering by selector list. |
| Legacy aliases: sidebar `appearance`, `background`, `frosted-tint` | **Remove at next major** | Superseded by chrome-style/appearance; still read via LegacyConfigurationMigration. Precedent: `minimum-workspace-count` already removed at launch. |

## Bottom line

Almost everything earns its place — the audit found **zero dead
controls** and only three legacy keys that should eventually die. The
real excess was presentation (fixed by tiering) and a handful of
GUI-shape misfits (fixed in Step 2). Remaining optional cleanups, in
order: (a) clock-detail picker merge, (b) `menu-bar-background` +
`enable-focus` to TOML-only, (c) legacy alias removal at next major.
