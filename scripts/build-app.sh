#!/bin/bash
# Build SnapReply.app (ad-hoc signed) into ./build
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
BIN="$(swift build -c release --show-bin-path)"
APP="build/SnapReply.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/SnapReply" "$APP/Contents/MacOS/SnapReply"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# App icon (regenerate with: swift scripts/make-icon.swift)
if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
else
  echo "NOTE: Resources/AppIcon.icns missing, the app will have the generic icon (run: swift scripts/make-icon.swift)"
fi

# Sign with a stable identity so macOS keeps the Screen Recording permission across rebuilds.
# Override with SIGN_IDENTITY="<name or hash>"; otherwise use the first valid "Apple Development" identity; else ad-hoc.
IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
fi
if [ -n "$IDENTITY" ]; then
  codesign --force --deep --identifier com.snapreply.app -s "$IDENTITY" "$APP"
  echo "Signed with stable identity ${IDENTITY:0:8}…"
else
  codesign --force --deep -s - "$APP"
  echo "WARNING: no signing identity found, used ad-hoc (Screen Recording permission resets on every rebuild)"
fi
# Make Finder / Spotlight / launchers notice a changed icon
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true
if [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
  echo "Icon: AppIcon.icns ($(wc -c < "$APP/Contents/Resources/AppIcon.icns" | tr -d ' ') bytes)"
fi
echo "Built $APP"
