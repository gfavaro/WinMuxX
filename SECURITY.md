# Security and privacy

WinMuxX is a personal fork, maintained by one person. This page is the exact
data model — what the app touches, persists, and sends — so you can decide
whether to trust it.

## Permissions

- **Accessibility only.** WinMuxX uses standard macOS Accessibility APIs to
  observe, focus, move, and resize windows. System Integrity Protection stays
  on; no private entitlement is required for core tiling.
- **Never Screen Recording.** The app does not capture the screen and does not
  request that permission.

## Network

- **None.** There is no telemetry, analytics, crash reporting, or update
  check. Builds make no network requests; automatic updates are disabled in
  code and in the app plist, with no upstream feed or Sparkle key bundled.
- The local CLI talks to the running app over a **private per-user Unix
  socket** in `$TMPDIR` (`com.gfavaro.winmuxx-gf.sock`, mode `0700`, with an
  ownership check). Socket-originated commands cannot execute shell commands.

## Persisted data (local only)

- **Config**: `~/.config/winmuxx/winmux.toml` (your settings, rules, labels).
- **State and recovery**: `~/Library/Application Support/WinMux-GF/` —
  saved layout, window frames for restoration, and the recovery journal
  (mode `0600`). Window titles are used in memory for matching and
  diagnostics; treat state files as private.
- **Diagnostics**: `winmuxx doctor` output is generated locally. Redact
  window titles and paths before pasting it into an issue.

## Reporting a vulnerability

Open a private report via GitHub Security Advisories on this repository
(**Security → Report a vulnerability**) rather than a public issue, especially
for anything in the socket surface, config parsing, or state restoration.
Include the version (`winmuxx doctor` header), steps to reproduce, and the
impact you observed. There is no bounty program; expect best-effort response
times from a single maintainer.
