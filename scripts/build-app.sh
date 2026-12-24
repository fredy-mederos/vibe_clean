#!/usr/bin/env bash
# Builds "Vibe Clean.app" into dist/. Pass --install to copy it to ~/Applications and launch it. The executable inside
# keeps the code's name, KeepMyMacClean.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
APP="dist/Vibe Clean.app"
# ARCHS="arm64 x86_64" builds a universal app (the release build in .fredylabs.json does); by default, for this Mac.
BUILD_ARGS=(-c "$CONFIG")
for arch in ${ARCHS:-}; do BUILD_ARGS+=(--arch "$arch"); done

swift build "${BUILD_ARGS[@]}" --product KeepMyMacClean
swift build "${BUILD_ARGS[@]}" --product VibeCleanMeasure
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/KeepMyMacClean" "$APP/Contents/MacOS/KeepMyMacClean"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # regenerate with: swift scripts/make-icon.swift

# Stamp the build: build number = commit count, plus the commit ("+" when built with uncommitted changes) and
# build date (shown in Settings → About).
PLIST="$APP/Contents/Info.plist"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 0)"
COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then COMMIT="$COMMIT+"; fi
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :KMMCGitCommit string $COMMIT" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :KMMCBuildDate string $(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PLIST"

# Vibe Clean Measure, the helper given Full Disk Access, in Contents/Helpers. Its sandbox lets it read the whole disk
# and write nowhere, so it's signed on its own with Resources/Measure.entitlements, before the app, and always with
# the Developer ID (SIGN_IDENTITY, else the first one in the keychain): macOS ties both the permission and the
# sandbox's container to the signature, and an ad hoc one changes with every build (the helper then hangs at launch
# waiting for macOS to ask about its container). Without a Developer ID the app is built without the helper and
# measures in-process what macOS lets it.
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
if [[ -n "$SIGN_IDENTITY" ]]; then
  HELPER="$APP/Contents/Helpers/Vibe Clean Measure.app"
  mkdir -p "$HELPER/Contents/MacOS" "$HELPER/Contents/Resources"
  cp "$BIN_DIR/VibeCleanMeasure" "$HELPER/Contents/MacOS/VibeCleanMeasure"
  cp Resources/MeasureInfo.plist "$HELPER/Contents/Info.plist"
  cp Resources/AppIcon.icns "$HELPER/Contents/Resources/AppIcon.icns"
  VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$HELPER/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$HELPER/Contents/Info.plist"
  codesign --force --options runtime --timestamp --entitlements Resources/Measure.entitlements --sign "$SIGN_IDENTITY" "$HELPER"
else
  echo "No Developer ID in the keychain: built without Vibe Clean Measure"
fi

# Ad-hoc signature: enough to run locally, use notifications and register as a login item. Not --deep: the helper
# keeps its own signature and entitlements.
codesign --force --sign - "$APP"
echo "Built $APP (build $BUILD_NUMBER, $COMMIT)"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x KeepMyMacClean 2>/dev/null || true
  # Wait for it to quit (up to 5 s): reopening too soon fails with error -600.
  for _ in $(seq 25); do pgrep -x KeepMyMacClean >/dev/null || break; sleep 0.2; done
  # A copy from before the rename (KeepMyMacClean.app) is replaced too.
  rm -rf "$HOME/Applications/Vibe Clean.app" "$HOME/Applications/KeepMyMacClean.app"
  mkdir -p "$HOME/Applications"
  cp -R "$APP" "$HOME/Applications/"
  open "$HOME/Applications/Vibe Clean.app"
  echo "Installed to ~/Applications and launched"
fi
