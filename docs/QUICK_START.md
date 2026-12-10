# Quick start

Five minutes from download to a tiled desktop. **Requires macOS 26 or later.**
WinMuxX is a personal fork opened to power users — see
[known issues](KNOWN_ISSUES.md) before reporting a bug.

## 1. Install

Download WinMuxX from the [releases page](https://github.com/gfavaro/WinMuxX/releases)
and move it to `/Applications`, or build it as described in
[HACKING.md](../HACKING.md#build-and-check).

Builds are not notarized yet, so Gatekeeper blocks the first launch. Either
right-click (or Control-click) the app and choose **Open**, then confirm, or
clear the quarantine flag once:

```sh
xattr -dr com.apple.quarantine /Applications/WinMuxX.app
```

Quit any other window manager (AeroSpace, yabai, Rectangle, Magnet, …) first —
two managers moving the same windows fight. The Setup Check (step 2) warns
about ones it detects.

## 2. Grant access

Open WinMuxX and allow **Accessibility** when macOS asks. WinMuxX uses it to read
and position app windows. It never asks for Screen Recording. If the prompt
never appears, enable WinMuxX manually under Privacy & Security ›
Accessibility. WinMuxX keeps running without the grant and explains the fix in
Settings → General → **Setup Check** and in its menu.

## 3. Try it

1. Open two ordinary windows. WinMuxX tiles them in the current workspace.
2. Hover the screen edge to reveal the sidebar; click a workspace or project to switch.
3. Drag a workspace header to reorder it; double-click a header to rename it.
4. Use the sidebar’s **Quick Settings** gear for layout, pause/resume, borders, automatic tiling, focus-follows-pointer, window animations, and Setup Check.
5. Open **Settings** from the WinMuxX menu for detailed configuration.

## 4. If a window won't tile

Some windows stay floating on purpose: dialogs, sheets, settings panes,
utility popovers, and windows whose apps refuse resizing are classified as
floating or ignored so WinMuxX never fights them with the app. See
[accessory windows](ACCESSORY_WINDOWS.md) for how classification works and
[known issues](KNOWN_ISSUES.md) for other limits.

## 5. If something looks wrong

- Settings → General → **Setup Check** looks for missing Accessibility access,
  other window managers and trackpad gestures that clash with WinMuxX (in native
  mode, Spaces settings instead). It opens once on first launch if something needs
  attention.
- `winmuxx doctor` prints the config path, permissions, displays and conflicting
  window managers.
- After an interrupted session, see [recovery](MENU_BAR.md#recovery) and
  [reliability](RELIABILITY.md).
- Check [known issues](KNOWN_ISSUES.md) before filing; include `winmuxx doctor`
  output and your config section. Never paste window titles or private paths
  from a real session if you can avoid it.

## 6. Uninstall

1. Quit WinMuxX (menu → Quit). Windows return to their original frames.
2. Remove the app and the optional CLI link:

   ```sh
   rm -rf /Applications/WinMuxX.app
   rm -f /opt/homebrew/bin/winmuxx   # only the symlink you created, if any
   ```

3. Remove your data (optional; keep it if you may reinstall):

   ```sh
   rm -rf ~/.config/winmuxx \
     "$HOME/Library/Application Support/WinMux-GF"
   ```

4. In Privacy & Security › Accessibility, remove WinMuxX from the list.
   Login-item registration is removed with the app; if you enabled
   “start at login”, double-check Login Items afterwards.

## Next

[Concepts](CONCEPTS.md), then [layouts](LAYOUTS.md) and [recipes](RECIPES.md).
Keep the [command guide](COMMANDS.md) and [configuration](CONFIGURATION.md) nearby.
