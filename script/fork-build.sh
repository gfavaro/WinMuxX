#!/bin/bash
# Build a personal app without the upstream identity, update feed, or signing team.
set -euo pipefail
cd "$(dirname "$0")/.."
source ./script/setup.sh
if /usr/bin/which swiftly &>/dev/null; then
  fork_swift_compiler="$(swiftly run /usr/bin/which swiftc)"
else
  fork_swift_compiler="$(/usr/bin/xcrun --find swiftc)"
fi
./script/check-swift-version.sh "$("$fork_swift_compiler" --version)"
fork_version="${VERSION:-$(tr -d '[:space:]' < VERSION)}"
fork_build_number="${BUILD_NUMBER:-1}"
fork_signing_identity="${CODESIGN_IDENTITY:-}"
if [[ -z "$fork_signing_identity" ]]; then
  fork_identity_config="${XDG_CONFIG_HOME:-$HOME/.config}/winmuxx/signing-identity"
  if [[ ! -f "$fork_identity_config" ]]; then
    fork_identity_config="${XDG_CONFIG_HOME:-$HOME/.config}/winmux-gf/signing-identity"
  fi
  if [[ -f "$fork_identity_config" ]]; then
    IFS= read -r fork_signing_identity < "$fork_identity_config" || true
  fi
fi
fork_signing_identity="${fork_signing_identity:--}"
[[ "$fork_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'VERSION must be numeric major.minor.patch' >&2; exit 1; }
[[ "$fork_build_number" =~ ^[1-9][0-9]*$ ]] || { echo 'BUILD_NUMBER must be a positive integer' >&2; exit 1; }
make xcodeproj VERSION="$fork_version" BUILD_NUMBER="$fork_build_number" CODESIGN_IDENTITY="$fork_signing_identity" DEVELOPMENT_TEAM=
mkdir -p .release
fork_stage="$(mktemp -d "$PWD/.release/fork-build.XXXXXX")"
trap 'echo "Build intermediates retained at: $fork_stage"' EXIT
# Linked into both binaries and read by Sources/Common/buildInfo.swift.
fork_build_info="$fork_stage/build-info.txt"
fork_git_hash="$(git rev-parse HEAD)"
printf '%s\n%s\n%s\n' "$fork_version" "$fork_git_hash" "$(git rev-parse --short HEAD)" > "$fork_build_info"
xcodebuild -project WinMux.xcodeproj -scheme WinMux -configuration Release \
  -derivedDataPath "$PWD/.release/fork-derived" CODE_SIGNING_ALLOWED=NO \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= SWIFT_EXEC="$fork_swift_compiler" \
  WINMUX_BUILD_INFO_LDFLAGS="-sectcreate __TEXT __winmux_build $fork_build_info" build > "$fork_stage/xcodebuild.log" 2>&1 || {
    tail -80 "$fork_stage/xcodebuild.log" >&2; exit 1;
  }
fork_app="$PWD/.release/fork-derived/Build/Products/Release/WinMuxX.app"
test -d "$fork_app"
fork_build_info_flags=(-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __winmux_build -Xlinker "$fork_build_info")
swift build -c release --force-resolved-versions --product winmuxx "${fork_build_info_flags[@]}"
fork_bin="$(swift build -c release --show-bin-path "${fork_build_info_flags[@]}" | tail -n 1)"
test -d "$fork_bin"
# macOS normally uses case-insensitive volumes: winmuxx would overwrite WinMuxX.
fork_cli="$fork_app/Contents/MacOS/winmuxx-cli"
ditto "$fork_bin/winmuxx" "$fork_cli"
# SwiftPM records the toolchain's library path, which exists only on the building Mac
# (https://github.com/swiftlang/swift-package-manager/issues/10760).
/usr/bin/xcrun objdump --macho --rpaths --no-leading-headers "$fork_cli" | { grep -E '^/(Users|Applications)/' || true; } | sort -u |
  while IFS= read -r fork_rpath; do install_name_tool -delete_rpath "$fork_rpath" "$fork_cli"; done
for fork_binary in "$fork_app/Contents/MacOS/WinMuxX" "$fork_cli"; do
  if /usr/bin/xcrun objdump --macho --rpaths --no-leading-headers "$fork_binary" | grep -E '^/(Users|Applications)/'; then
    echo "$fork_binary keeps a path that exists only on this Mac" >&2; exit 1
  fi
  grep -q --fixed-strings "$fork_git_hash" "$fork_binary" || { echo "$fork_binary lacks build info for $fork_git_hash" >&2; exit 1; }
done
mkdir -p "$fork_app/Contents/Helpers"
ln -sfn ../MacOS/winmuxx-cli "$fork_app/Contents/Helpers/winmuxx"
# Sparkle feed injection (fork-owned appcast only): present only when a
# public Ed25519 key is configured (env or ~/.config/winmuxx/sparkle-public-key).
# Source plist intentionally carries neither key; injection happens here so
# inert local builds stay feed-free.
fork_sparkle_public_key="${SPARKLE_PUBLIC_ED_KEY:-}"
if [[ -z "$fork_sparkle_public_key" && -f "${XDG_CONFIG_HOME:-$HOME/.config}/winmuxx/sparkle-public-key" ]]; then
  IFS= read -r fork_sparkle_public_key < "${XDG_CONFIG_HOME:-$HOME/.config}/winmuxx/sparkle-public-key" || true
fi
fork_feed_url="${SU_FEED_URL:-https://gfavaro.github.io/WinMuxX/appcast.xml}"
fork_plist="$fork_app/Contents/Info.plist"
if [[ -n "$fork_sparkle_public_key" ]]; then
  /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $fork_sparkle_public_key" "$fork_plist"
  /usr/libexec/PlistBuddy -c "Add :SUFeedURL string $fork_feed_url" "$fork_plist"
  /usr/libexec/PlistBuddy -c "Set :SUEnableAutomaticChecks true" "$fork_plist"
fi
codesign --force --deep --sign "$fork_signing_identity" "$fork_app"
codesign --verify --deep --strict "$fork_app"
"$fork_app/Contents/MacOS/WinMuxX" --help | grep -q -- '--config-path'
fork_plist="$fork_app/Contents/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$fork_plist")" = com.gfavaro.winmuxx
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$fork_plist")" = "$fork_build_number"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$fork_plist")" = "$fork_version"
# xcodegen rewrites the source plist from project.yml properties: any key not
# declared there (here CFBundleURLTypes) silently vanishes from the bundle.
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleURLTypes:0:CFBundleURLSchemes:0' "$fork_plist")" = winmuxx
if /usr/libexec/PlistBuddy -c 'Print SUFeedURL' "$fork_plist" >/dev/null 2>&1; then
  # A feed without our public key would let an unsigned feed direct updates.
  test "$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$fork_plist")" = "$fork_sparkle_public_key"
  test -n "$fork_sparkle_public_key"
fi
# ditto merges into an existing bundle: a resource removed since the last build would
# stay behind, unsealed, and the copy would fail signature verification.
rm -rf .release/WinMuxX.app
ditto "$fork_app" .release/WinMuxX.app
codesign --verify --deep --strict .release/WinMuxX.app
ditto -c -k --sequesterRsrc --keepParent "$fork_app" ".release/WinMuxX-$fork_version-$fork_build_number.zip"
echo "Built .release/WinMuxX.app (identity: $fork_signing_identity; not notarized)."
