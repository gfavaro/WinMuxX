# Settings tiering audit

Status: Steps 1–2 implemented (Tier B collapses, then Tier C removals
with search repointed to Config & Reference). Step 3 (optional page
merge) not done.

## Why

WinMuxX exposes **9 Settings pages, 33 sections, 73 registered controls**
(`SettingsControl` in `SettingsSearch.swift`), plus grouped editors (window
rules, app map, workspace list, shortcut recorder, mode options) — and the
same knobs are reachable again through the raw TOML editor and the
21-section configuration reference. The problem is not the count itself
(power users chose this app for configurability); it is that everything
presents at equal prominence, and each control carries triple maintenance:
GUI binding, autosave persist call, and reference/defaults text.

## Criteria

- **Tier A — prominent.** Everyday state, first-run choices, safety-relevant
  behavior. Evidence: already duplicated in Quick Settings’ “Everyday”
  section, or part of setup/first-run.
- **Tier B — GUI, collapsed.** Set-once fine-tuning with bounded widgets
  (toggles, pickers, ranged steppers). Keep in the GUI, but inside a
  per-page Advanced disclosure (search already expands disclosures, e.g.
  border exclusions).
- **Tier C — TOML-only candidates.** List-shaped values (comma lists,
  preset lists), selector/override chains, free-form hex duplicates of a
  picker, and expert options whose own feature layer is already
  TOML-first. The Editor + Reference already serve these; removal from
  the GUI must be paired with keeping the `SettingsControl` search entry
  pointing at the reference section instead of a missing control.

## Inventory by page (registry controls)

| Page | Controls | A | B | C |
| --- | --- | --- | --- | --- |
| General | 4 | 2 | 2 | 0 |
| Appearance | 15 | 4 | 9 | 2 |
| Sidebar | 12 | 1 | 11 | 0 |
| Windows & Layout | 27 | 4 | 21 | 2 |
| Workspaces | 1 (+ editors) | – | 1 | 0 |
| Shortcuts | 5 (+ recorder, modes) | 1 | 4 | 0 |
| Automation | 6 (+ rules/map editors) | 0 | 6 | 0 |
| Displays | 0 (+ grouped editors) | action | 1 group | 1 group |
| Config & Reference | editor + reference | 2 | – | – |
| **Total registered** | **73** | **12** | **58** | **3** |

Non-registry grouped editors classified with their page: workspace
availability/order/layouts (A/B), shortcut bindings (A), mode options
(C group), display move/assignments (A/B), per-display lone-window width
(C group), window-rules editor (B), app map (B), rule preview tools (B).

## Tier A — keep prominent (12 registered)

`start-at-login`, `auto-reload-config` (behavior-critical),
`appearance` + `workspace-sidebar.chrome-style` + `accent-color`
(first-run personalization), `borders.enabled`,
`workspace-sidebar.enabled`, `automatically-tile-new-windows`,
`focus-follows-mouse`, `workspace-swipe.enabled`,
`default-root-container-layout`, `shortcuts-preset`.
Evidence: the first five everyday toggles/layout are already mirrored in
Quick Settings’ “Everyday” section — the app itself has voted on what is
everyday.

## Tier C — TOML-only candidates (the actionable list)

| Control | Shape | Why C |
| --- | --- | --- |
| `modifiers.alt/cmd/ctrl/shift` (×4) | expert pickers | Set-once, deep; reference example exists. **Restored as Tier B (collapsed) at user direction**: nerd customization in the GUI outweighed the set-once argument, and the section now lives under Shortcuts → Keyboard → Modifier keys. |
| Mode options group (timeout, indicator, indicator hex, exit-on-unbound) | mixed | The mode/leader layer is already documented opt-in TOML-only; GUI options contradict that parking. |
| `follow-app-activation.exclude-apps` | comma list | Text list fights the GUI; TOML array reads better. |
| `scrolling.width-presets` | text list | Same list-shape argument. |
| `borders.exclude-apps` | comma list | Same; already hidden in a disclosure. |
| Border hex sub-fields (×2) | duplicate input | A second editor for the same value as the color picker beside it. Keep the picker. |
| Per-display lone-window width override | selector chain | The reference documents a selector/precedence chain the GUI row only partially expresses. |

Not C, despite being niche: the six gap sliders (bounded, previewed,
set-once) — Tier B collapsed instead. Event-hook text areas (Automation)
stay Tier B: a multi-line command editor is the right widget there.

## Tier B — GUI, collapsed by default (highlights)

Modifier-key sides (Shortcuts → Keyboard), clock sub-toggles (`show-seconds/date/weekday`, already dimmed without
clock), border width/colors/order, glide duration, dimming, tab height,
scrolling-layout and master-layout groups, normalization toggles,
per-display assignments. Most already live in named sections; the change
is disclosure-default only — no persistence or search-ID changes.

## Proposed implementation order (if approved)

1. **Tier B collapses** — lowest risk; no keys, IDs, or search results
   change; search-to-control already expands target disclosures.
2. **Tier C removals** — one control group at a time; each removal must
   verify Reference coverage and repoint its `SettingsControl` search
   entry to the reference/Editor destination before deleting the widget.
3. **Optional page merge** — Displays into General (9 → 8 pages) only if
   desired; `settings.selectedPage` raw values are restored through
   `SettingsSidebarItem.restored` with a General fallback, so a merge
   must keep old raw values resolving or migrate the defaults key.

Explicitly out of scope: removing TOML keys, changing defaults, or
touching persistence schemas. Tiering is presentation only.
