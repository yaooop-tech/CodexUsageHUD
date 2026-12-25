#!/usr/bin/env bash
# Verify a freshly built local archive before offering it to another Mac.
set -euo pipefail

archive="${1:?provide a release ZIP}"
version="${2:?provide the expected version}"
build="${3:?provide the expected build}"
name="$(basename "$archive")"
(
  cd "$(dirname "$archive")"
  /usr/bin/shasum -a 256 -c "$name.sha256"
)

staging="$(/usr/bin/mktemp -d)"
trap 'rm -rf "$staging"' EXIT
/usr/bin/ditto -x -k "$archive" "$staging"
bundle="$staging/Codex Usage HUD.app"
plist="$bundle/Contents/Info.plist"
executable="$bundle/Contents/MacOS/CodexUsageHUD"
/usr/bin/plutil -lint "$plist"
/usr/bin/codesign --verify --strict --deep "$bundle"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$plist")" = io.github.yaooop-tech.codexusagehud ]]
[[ "$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$plist")" = "$version" ]]
[[ "$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$plist")" = "$build" ]]
[[ "$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$plist")" = CodexUsageHUD && -x "$executable" ]]
[[ "$(/usr/bin/plutil -extract CFBundleIconFile raw -o - "$plist")" = CodexUsageHUD.icns ]]
resources="$bundle/Contents/Resources"
[[ -s "$resources/CodexUsageHUD.icns" ]]
files=("$executable" "$resources/CodexUsageHUD.icns")
iconName="$(/usr/bin/plutil -extract CFBundleIconName raw -o - "$plist" 2>/dev/null || true)"
if [[ -f "$resources/Assets.car" ]]; then
  [[ "$iconName" = CodexUsageHUD && -s "$resources/Assets.car" ]]
  files+=("$resources/Assets.car")
else
  ! /usr/bin/plutil -extract CFBundleIconName raw -o - "$plist" >/dev/null 2>&1 || exit 1
fi
if LC_ALL=C /usr/bin/grep -aFq -e '/Users/' -e '/private/var/folders/' -e '/.build/' "${files[@]}"; then
  echo "The app contains development paths" >&2
  exit 1
fi
arch="$(/usr/bin/lipo -archs "$executable")"
if [[ "$arch" = "x86_64 arm64" || "$arch" = "arm64 x86_64" ]]; then arch=universal; fi
[[ "$name" = "CodexUsageHUD-v$version-macos-$arch.zip" ]]
# Keep user data, development files and obsolete helpers out of the archive.
(
  cd "$staging"
  /usr/bin/find . -type f ! -path './Codex Usage HUD.app/Contents/Resources/Assets.car' -print | LC_ALL=C /usr/bin/sort
  [[ -z "$(/usr/bin/find . -type l -print -quit)" ]]
) | /usr/bin/diff -u - <(cat <<'FILES'
./Codex Usage HUD.app/Contents/Info.plist
./Codex Usage HUD.app/Contents/MacOS/CodexUsageHUD
./Codex Usage HUD.app/Contents/Resources/CodexUsageHUD.icns
./Codex Usage HUD.app/Contents/_CodeSignature/CodeResources
FILES
)
echo "Verified Codex Usage HUD $version ($build), $arch"
