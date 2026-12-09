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

Settings → Shortcuts → Modifier keys chooses Both, Left or Right independently
for Option, Command, Control and Shift. The default is Both. For example:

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

Use `winmuxx palette --group-by-workspace` (or bind
`palette --group-by-workspace`) to group matches under workspace headings.
The palette's **Group by workspace** button switches between grouped and flat
results for the current opening. Groups follow the workspace Go keys, with numbers first and letters alphabetically.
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
