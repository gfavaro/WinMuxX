#!/bin/bash
# Prints the manual-update checklist for a release build (no auto-updater yet).
# Usage: script/release-notes.sh <version> <build-number>
set -euo pipefail
version="${1:?usage: release-notes.sh <version> <build-number>}"
build="${2:?usage: release-notes.sh <version> <build-number>}"
asset="WinMuxX-${version}-${build}.zip"
cat <<EOF
WinMuxX ${version} (${build}) — manual update checklist

1. Download ${asset} and ${asset}.sha256 from the GitHub release.
2. Verify:  shasum -a 256 -c ${asset}.sha256
3. Quit WinMuxX, replace /Applications/WinMuxX.app with the new build, relaunch.
4. No automatic updater exists yet; your config (~/.config/winmuxx) and state
   (~/Library/Application Support/WinMux-GF) carry over untouched.
EOF
