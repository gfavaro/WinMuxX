# Shortcuts and launching

Launching apps, modifier sides, the window palette and example scripts.

## Launching apps

WinMux supports single-modifier keybindings, such as triggering an action when
you press `⌘`.

A shortcut that opens a new window helps you launch an app into the current
workspace instead of returning to a window on another workspace. These examples
use separate Chrome profiles and scripts for cmux and Finder:

```toml
[mode.main.binding-tap]
    left-alt = 'exec-and-forget /Applications/Google\ Chrome.app/Contents/MacOS/Google\ Chrome --profile-directory="Default"'
    right-cmd = 'exec-and-forget /Applications/Google\ Chrome.app/Contents/MacOS/Google\ Chrome --profile-directory="Profile 1"'

[mode.main.binding]
    # Disable the native "Hide App" shortcut.
    cmd-h = []

    cmd-d = 'exec-and-forget osascript ~/Documents/scripts/launchTerminalWindow.scpt'
    cmd-e = 'exec-and-forget osascript ~/Documents/scripts/launchFinderWindow.scpt'
```

## Shortcut modifier sides

Settings → Shortcuts → Modifier keys (collapsed by default) chooses Both,
Left or Right independently for Option, Command, Control and Shift; the
default is Both. The same choice in TOML:

```toml
[modifiers]
alt = 'left'
cmd = 'both'
ctrl = 'both'
shift = 'both'
```

Left Option then runs Option shortcuts; right Option remains available for typing.
Pressing both sides of a restricted modifier passes through too. Modifier-only tap
bindings keep their explicitly configured sides. Accessibility access is required.
When side-aware monitoring is unavailable, Settings marks each affected binding
in the active mode. Ordinary Carbon shortcuts also show their live registration
result per binding, including macOS registration errors and whether a shortcut is
inactive in the current mode. These statuses do not change the saved TOML binding.

Confirmed application minimum sizes persist across restarts. Settings → Windows
lists each app and its known width and height; unknown axes are shown explicitly.
Forget an app there, or use **Forget All…** to clear saved and current observations. When an explicit resize reaches a
confirmed app minimum, WinMuxX shows a brief nonactivating notice.

## Window search palette

The window search palette lists windows across workspaces and projects. Filter
the list by typing, then select a window to focus it. It is bound to `alt-o` by
default, available from the tray menu ("Search Windows…"), and can also be
bound to a tap-only shortcut:

```toml
[mode.main.binding]
    alt-o = 'palette'

[mode.main.binding-tap]
    right-cmd = 'palette'
```

The right Command tap opens the palette when it is closed and closes it when
it is open. Press `Escape` to close it. A modifier tap does not run when you
use that modifier as part of another shortcut.

Inside the palette, ⇧⌘R toggles Recent windows and ⇧⌘G toggles grouping —
the toolbar toggles are reachable without the pointer. Use
`winmuxx palette --group-by-workspace` (or bind
`palette --group-by-workspace`) to group matches under workspace headings.
The palette's **Group by workspace** button switches between grouped and flat
results for the current opening. Groups follow the sidebar (presentation) order.
Workspaces without a Go key use their number or label. Matches keep fuzzy ranking within each group.
Headings show workspace display labels and project names. Up/Down, Return and
⌘1–⌘9 count window rows only. Bare `palette` retains the flat list.
Search uses a native macOS search field, including its clear button and standard
text-editing commands. Input-method composition keeps priority over navigation
and quick-select shortcuts. Results use standard selectable rows and adaptive
system colors; glass follows system appearance, while opaque custom chrome
keeps its configured color with a contrasting light or dark appearance.

The **Recent windows** button orders results by accepted focus history for the
current session. Use `palette --recent` to open in this mode from a shortcut.
Typing still ranks matches by search relevance. The button resets on each open.
Each result shows what selection does, such as **Focus in Workspace 1**, **Go to Workspace B**,
**Restore on Workspace 5**, or **Show here**. **Go to** includes the display name when
the window is on another display. Search for `minimized` to find minimized windows.
Select a minimized result to restore it on its original workspace and focus it. Selecting a
stashed result reveals that specific window without advancing the scratchpad
queue. If another scratchpad window is already shown on the destination, it is
parked first.

## Example launch scripts

```applescript
# ~/Documents/scripts/launchTerminalWindow.scpt
tell application "cmux"
    if it is running
        tell application "System Events" to tell process "cmux"
            click menu item "New Window" of menu "File" of menu bar 1
        end tell
    else
        activate
    end if
end tell

# ~/Documents/scripts/launchFinderWindow.scpt
tell application "Finder"
    if it is running
        tell application "System Events" to tell process "Finder"
            click menu item "New Finder Window" of menu "File" of menu bar 1
        end tell
    else
        activate
    end if
end tell

```

## Your own shortcuts in Settings

You can also record a workspace's Go shortcut right in the sidebar: open its
rename editor (double-click the header, or right-click → Set Shortcut…) and
use the **Go shortcut** recorder. It creates the same personal binding
described here, aimed at that workspace by internal name.

Settings → Shortcuts ends with **Your shortcuts**: every binding in
`[mode.main.binding]` and `[mode.main.binding-tap]` that is not a curated
action, plus an **Add your own** row. Chord rows rebind with a recorder;
tap rows edit the modifier side as notation (`right-cmd`, `left-alt`, …).
The command is a text field, so any command line works — app launchers,
scripts, shell-style chains with `; ` between commands. Press Return in a
command field to save. Deleting removes the TOML entry. Multi-step
sequences remain TOML-only.

## Modes and the leader layer

WinMuxX supports named modes with their own binding tables. Entering a mode
(e.g. with a leader key such as `alt-space`-style chord, or a mode binding
that runs `mode leader`) swaps the active table until you exit. Modes are
useful for modal workflows: a short prefix key followed by single-key
commands, without holding modifiers.

```toml
[mode.main.binding]
    alt-cmd-space = 'mode leader'

[mode.leader]
timeout-ms = 1500          # inactivity exit; 0 disables expiry (range 0–60000)
exit-on-unbound-key = false # true exits to main and passes unassigned keys to the app
show-indicator = true      # tint the menu-bar indicator while the mode is active
indicator-color = '#5E9EFF' # optional; defaults to the system accent

[mode.leader.binding]
    esc = 'mode main'
    h = ['focus left', 'mode main']
    q = 'close'
```

Settings → Shortcuts → **Modes** browses every non-main mode: its timeout and
indicator summary, plus chord and tap bindings you can record, edit, add, and
delete in place (sequences are listed read-only). Mode bindings are also
findable from the global Settings search. Mode *options* (timeout, indicator,
exit-on-unbound-key) remain TOML-only.

### Layers: multi-key sequences

Inside a mode, dash-joined bindings form LeaderKey-style layers of any
depth — each step takes you one level in, and the HUD presents one layer
at a time: the root list shows direct keys plus one entry row per group
key (`W` → "Window ›") and nothing below it — a group's items appear only
after pressing its key to enter that layer — and pressing a group key narrows
the panel to that layer under a breadcrumb header (`leader › G — Go to
workspace`, then `leader › G › W — Window`):

```toml
[mode.leader.binding]
    g-1 = 'workspace 1'      # leader, g, 1
    g-w-1 = 'workspace 1'    # leader, g, w, 1  (deeper layer)
    g-w-2 = 'workspace 2'
    w-t = 'layout floating tiling'
    esc-h = 'focus left'     # the classic two-key form still works
```

- Each step must follow the previous within 300 ms; a stall drops the
  sequence (the mode stays active — only the partial sequence is forgotten).
- **Backspace steps back one layer** while a sequence is in progress
  (consumed, and preserved from `exit-on-unbound-key`); at the first key it
  cancels the sequence. Backspace is therefore reserved mid-sequence — don't
  bind it as a sequence step.
- If a path is both a complete binding and a prefix of a longer one
  (`g-w` and `g-w-1`), the complete binding wins when its last key lands.
  Prefer group keys that are not themselves bound, exactly as in Leader Key.
- The panel-level Esc-to-cancel during rename editing is unrelated; inside a
  leader mode Esc still follows your bindings (`esc = 'mode main'`).

### Calling WinMuxX from Leader Key, Tuna, Alfred, or scripts

WinMuxX registers the `winmuxx://` URL scheme. It is an **allowlist**, not a
command pipe: each route is rebuilt into one fixed command shape, so a
crafted URL cannot run `exec-and-forget`, edit config, or inject extra flags.
Unknown routes and unsafe targets are silently ignored.

```
winmuxx://workspace/2            → workspace 2   (also: next, prev, or a name)
winmuxx://move-window/3          → move current window to workspace 3
winmuxx://mode/leader            → enter a configured mode (must exist)
winmuxx://focus/left             → focus left|right|up|down
winmuxx://layout/scrolling       → workspace-layout dwindle|master|tabbed|scrolling
winmuxx://palette                → palette (?recent=1, ?group=1)
winmuxx://open-sidebar           → open-sidebar
winmuxx://check-for-updates      → Sparkle update check
```

Test any route from Terminal: `open "winmuxx://workspace/2"`.

**From Tuna** (Leader Key's successor; Combo Mode is its built-in leader):
add a Combo binding whose destination is an external URL — Tuna rejects
`tuna://` URLs there, but `winmuxx://` is a plain external scheme:

```toml
[comboMode]

[[comboMode.bindings]]
key = "g"
label = "Go to workspace"

[comboMode.bindings.destination]
type = "group"

[[comboMode.bindings.destination.bindings]]
key = "1"
label = "Workspace 1"

[comboMode.bindings.destination.bindings.destination]
type = "url"
url = "winmuxx://workspace/1"
```

Then `tuna config reload` (or `open "tuna://config/reload"`). Prefer making
the change in Tuna's Combo Mode editor and copying the generated shape for
further entries — authoring IDs/references by hand is the fragile part.

**From Leader Key**: add URL actions (`"type": "url"`, `"value"` is any URL)
under a group in `~/Library/Application Support/Leader Key/config.json`:

```json
{
  "type": "group",
  "actions": [
    {
      "key": "g",
      "type": "group",
      "label": "Go to workspace",
      "actions": [
        { "key": "1", "type": "url", "label": "Workspace 1", "value": "winmuxx://workspace/1" },
        { "key": "2", "type": "url", "label": "Workspace 2", "value": "winmuxx://workspace/2" }
      ]
    },
    { "key": "p", "type": "url", "label": "Palette", "value": "winmuxx://palette" }
  ]
}
```

**Division of labor when both apps run.** Two leaders on the same trigger
key fight: give each its own trigger (e.g. WinMuxX leader on right-⌘ tap,
Tuna Combo on its hotkey), or keep WinMuxX's leader for window/workspace
control and let Tuna/Leader Key own app launching via `winmuxx://` for the
window side. WinMuxX can also call back out the same way — bind
`exec-and-forget /usr/bin/open tuna://combo` (or `leaderkey://activate`) in a
mode to hand off to the other tool's leader.

Honest limits, so you can decide whether this fits your workflow:

- **Hint HUD needs the indicator.** With `show-indicator = true`, entering a
  mode shows a bottom-center hint panel listing its bindings until you exit;
  pressing a sequence prefix key (e.g. `esc` in `esc-h`) narrows it to that
  prefix's continuations. Without it, the tray initial is the only sign a
  mode is active (the browser above remains the reference).
- Exit is by inactivity timeout, an explicit `mode main` binding, or (with
  `exit-on-unbound-key`) any unassigned key.
- **Conflict visibility is limited.** Leader, tap, and sequence bindings from
  all modes are parsed together; Settings shows per-binding registration
  status in the active mode, but cross-mode key conflicts are not annotated
  in the browser.
- This is deliberately **opt-in**: no leader mode is bound by default in the
  bundled config. Power users who want a full which-key experience should
  treat WinMuxX's layer as a thin prefix mechanism and/or pair it with a
  dedicated leader tool.

## Hold to show window actions

In Settings → Windows → Window actions, choose Option + Shift, Control + Shift,
or Command + Shift. Hold the chord to show actions for the window under the
pointer, or for the focused window when there is no eligible window under it.
The setting defaults to Off. The top-edge hover trigger is also available.

## Workspace shortcuts

Settings → Shortcuts pairs Go to workspace and Send window for each workspace
in the current project. The labels match the Go to Workspace menu, which groups
its destinations by display. Open Customize workspace shortcuts to edit the
modifier patterns or set an override.

An explicit workspace label takes priority on screen. Otherwise, a direct Go
shortcut on a letter or digit supplies the displayed key. For example, Option+B
shows **B**. The Send shortcut does not supply the label. Workspace activation
diagnostics include the displayed label, Go shortcut, project and display.

From **Send Window To → Search Workspaces…**, search destinations in the focused
window's project by workspace number, Go key, label, or display. Press Return to
send the original window to the selected workspace.

From **Go to Workspace → Search Workspaces…**, find a workspace in the current
project by number, Go key, label, or display. The results show the owning display
and the configured Go shortcut. Press Return to focus the selected workspace on
its display.


Explicit one-letter workspace names such as `B` keep their letter independently
of numbered workspaces. Bind an available key to `workspace B` to go there, or
to `move-node-to-workspace B` to send a window there. Numeric compaction leaves
letter workspaces alone.
