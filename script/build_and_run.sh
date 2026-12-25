#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="CodexUsageHUD"
DISPLAY_NAME="Codex Usage HUD"
BUNDLE_ID="io.github.yaooop-tech.codexusagehud"
APP_BUILD="32"
MIN_SYSTEM_VERSION="14.0"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_VERSION="$(/usr/bin/awk -F'"' '/static let version =/ { print $2 }' "$ROOT_DIR/Sources/CodexUsageHUD/Support/AppMetadata.swift")"
[[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid app version" >&2; exit 1; }
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$DISPLAY_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
ICON_FILE="CodexUsageHUD.icns"
ICON_SOURCE="$ROOT_DIR/Resources/$ICON_FILE"

usage() {
  echo "usage: $0 [run|--debug|--logs|--telemetry|--verify|--no-run|--export <dir>|--package <dir>|--install]" >&2
}

kill_running() {
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
}

build_bundle() {
  cd "$ROOT_DIR"
  local BUILD_DIR BUILD_BINARY
  if /usr/bin/xcrun --find actool >/dev/null 2>&1; then
    swift build -c release
    BUILD_DIR="$(swift build -c release --show-bin-path)"
    BUILD_BINARY="$BUILD_DIR/$APP_NAME"
  else
    # Standalone Command Line Tools can have a mismatched PackageDescription
    # library. The single executable has no external dependencies.
    BUILD_DIR="$ROOT_DIR/.build/command-line"
    BUILD_BINARY="$BUILD_DIR/$APP_NAME"
    mkdir -p "$BUILD_DIR"
    local sources=()
    while IFS= read -r -d '' source; do
      sources+=("$source")
    done < <(/usr/bin/find "Sources/$APP_NAME" -type f -name '*.swift' -print0)
    /usr/bin/xcrun --sdk macosx swiftc -O -whole-module-optimization \
      -parse-as-library -swift-version 6 -module-name "$APP_NAME" \
      -target "$(/usr/bin/uname -m)-apple-macosx$MIN_SYSTEM_VERSION" \
      -o "$BUILD_BINARY" "${sources[@]}"
  fi

  rm -rf "$APP_BUNDLE"
  mkdir -p "$APP_MACOS" "$APP_RESOURCES"
  cp "$BUILD_BINARY" "$APP_BINARY"
  # SwiftPM can leave absolute object paths in Mach-O debugging symbols.
  # Keep local debug sessions symbolicated. Strip only the staged executable.
  case "$MODE" in
    --debug|debug) ;;
    *)
      if /usr/bin/codesign --display "$APP_BINARY" >/dev/null 2>&1; then
        /usr/bin/codesign --remove-signature "$APP_BINARY"
      fi
      /usr/bin/strip -S -x "$APP_BINARY"
      ;;
  esac
  chmod +x "$APP_BINARY"

  cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundleIconFile</key>
  <string>$ICON_FILE</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$APP_BUILD</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>LSUIElement</key>
  <true/>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

  # Icon Composer is available with full Xcode 26+. A command line tools
  # installation can build the same app using the checked-in multi-size icon.
  if /usr/bin/xcrun --find ictool >/dev/null 2>&1 && /usr/bin/xcrun --find actool >/dev/null 2>&1; then
    local icon_plist="$BUILD_DIR/HUDIcon.plist"
    /usr/bin/xcrun actool "$ROOT_DIR/Resources/$APP_NAME.icon" \
      --compile "$APP_RESOURCES" --platform macosx --target-device mac \
      --minimum-deployment-target "$MIN_SYSTEM_VERSION" --app-icon "$APP_NAME" \
      --output-partial-info-plist "$icon_plist" --output-format human-readable-text \
      --warnings --notices
    [[ -s "$APP_RESOURCES/Assets.car" && -s "$APP_RESOURCES/$ICON_FILE" ]]
    /usr/bin/plutil -insert CFBundleIconName -string "$APP_NAME" "$INFO_PLIST"
  else
    cp "$ICON_SOURCE" "$APP_RESOURCES/$ICON_FILE"
  fi
  /usr/bin/codesign --force --sign - "$APP_BUNDLE" >/dev/null
}

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run|--debug|debug|--logs|logs|--telemetry|telemetry|--verify|verify) kill_running ;;
esac
build_bundle

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 2
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  --no-run|no-run)
    echo "$APP_BUNDLE"
    ;;
  --export|export)
    EXPORT_DIR="${2:-}"
    if [[ -z "$EXPORT_DIR" ]]; then
      usage
      exit 2
    fi
    mkdir -p "$EXPORT_DIR"
    rm -rf "$EXPORT_DIR/$DISPLAY_NAME.app"
    cp -R "$APP_BUNDLE" "$EXPORT_DIR/"
    echo "$EXPORT_DIR/$DISPLAY_NAME.app"
    ;;
  --package|package)
    PACKAGE_DIR="${2:-}"
    if [[ -z "$PACKAGE_DIR" ]]; then
      usage
      exit 2
    fi
    mkdir -p "$PACKAGE_DIR"
    PACKAGE_DIR="$(cd "$PACKAGE_DIR" && pwd)"
    ARCH="$(/usr/bin/lipo -archs "$APP_BINARY")"
    case "$ARCH" in
      arm64|x86_64) ;;
      "arm64 x86_64"|"x86_64 arm64") ARCH="universal" ;;
      *) echo "Unexpected executable architecture: $ARCH" >&2; exit 1 ;;
    esac
    ARCHIVE="$PACKAGE_DIR/CodexUsageHUD-v${APP_VERSION}-macos-${ARCH}.zip"
    CHECKSUM_FILE="$ARCHIVE.sha256"
    ARCHIVE_NAME="$(basename "$ARCHIVE")"
    rm -f "$ARCHIVE" "$CHECKSUM_FILE"
    /usr/bin/xattr -cr "$APP_BUNDLE" 2>/dev/null || true
    /usr/bin/codesign --verify --strict --deep "$APP_BUNDLE"
    (
      cd "$DIST_DIR"
      /usr/bin/zip -q -r -X "$ARCHIVE" "$DISPLAY_NAME.app"
    )
    (
      cd "$PACKAGE_DIR"
      /usr/bin/shasum -a 256 "$ARCHIVE_NAME" | /usr/bin/tee "$(basename "$CHECKSUM_FILE")"
    )
    "$ROOT_DIR/script/verify_package.sh" "$ARCHIVE" "$APP_VERSION" "$APP_BUILD"
    ;;
  --install|install)
    INSTALL_PATH="/Applications/$DISPLAY_NAME.app"
    STAGE="$(mktemp -d "/Applications/.$APP_NAME.XXXXXXXX")"
    /usr/bin/ditto "$APP_BUNDLE" "$STAGE/new.app"
    /usr/bin/codesign --verify --deep --strict "$STAGE/new.app"
    kill_running
    if [[ -e "$INSTALL_PATH" ]]; then
      mv "$INSTALL_PATH" "$STAGE/previous.app"
    fi
    if ! mv "$STAGE/new.app" "$INSTALL_PATH"; then
      [[ ! -e "$STAGE/previous.app" ]] || mv "$STAGE/previous.app" "$INSTALL_PATH"
      exit 1
    fi
    rm -rf "$STAGE/previous.app"
    rmdir "$STAGE"
    echo "$INSTALL_PATH"
    ;;
  *)
    usage
    exit 2
    ;;
esac
