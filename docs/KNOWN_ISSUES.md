# Known issues and limits

WinMuxX is a personal fork opened to power users. This page lists what is
known to be rough, untested, or deliberately not handled yet — check here
before filing an issue, and include `winmuxx doctor` output when you do.

## Platform

- **macOS 26 or later is required.** The app uses macOS 27 SDK APIs and has no
  fallback for older systems.
- **Not notarized.** Gatekeeper blocks first launch; use the right-click →
  Open path or `xattr -dr com.apple.quarantine` (see
  [Quick start](QUICK_START.md)).
- **No automatic updates.** Download new releases manually. There is no update
  feed bundled, and the app makes no network requests.

## Validation gaps (honest status)

- **Multi-display behavior is test-covered but not visually validated** on a
  multi-display machine by the maintainer (single-display development setup).
  Split-pane project headers and the cross-project search jump are likewise
  unit-tested only.
- **VoiceOver actions** (sidebar Move Up/Down, Move-to-Workspace, Rename;
  tab-strip Move Left/Right) are implemented and unit-tested but have not had
  a full manual VoiceOver pass.
- **Clean-machine first launch** is covered by the Setup Check flow, but a
  fresh-account run-through is part of the productization roadmap, not done.

## Behavior limits

- **One window manager at a time.** Running WinMuxX alongside AeroSpace,
  yabai, Rectangle or similar makes them fight over the same windows. Quit the
  others first; the Setup Check and `winmuxx doctor` name detected conflicts.
- **Floating/ignored windows are by design.** Dialogs, sheets, settings
  panes, utility popovers, and apps that refuse resizing are classified and
  left alone — see [accessory windows](ACCESSORY_WINDOWS.md).
- **Modal dialogs and sheets** are parked/managed like other windows; WinMuxX
  surfaces the owner workspace and lets macOS place sheets natively rather
  than fighting it.
- **Quit-time writes are synchronous.** Config/state saves on quit and save
  paths are deliberate: async writes would risk data loss at exit. Modal
  confirmation alerts are likewise deliberate.
- **Double-click rename reliability** is unit-tested and was observed flaky
  under synthetic-event testing; if a real double-click on a sidebar header
  only focuses, please report it with what focus change preceded it.

## Reporting

File issues at
<https://github.com/gfavaro/WinMuxX/issues> with:

- `winmuxx doctor` output,
- macOS version and number of displays,
- the smallest steps to reproduce,
- your relevant config section (redact paths and window titles).

See [security](../SECURITY.md) for what never to paste.
