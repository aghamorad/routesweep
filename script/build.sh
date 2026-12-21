#!/usr/bin/env bash
# Dev loop: compile for this Mac and leave a runnable RouteSweep.app in
# .build/dev/. Output stays inside the project tree; script/package_release.sh
# is what produces a universal build for handing to anyone else.
#
#   script/build.sh          build and launch
#   script/build.sh --no-run build only
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/dev"
APP="$BUILD_DIR/RouteSweep.app"
ARCH="$(uname -m)"

if [[ -d "${XCODE_APP:-/Applications/Xcode.app}" ]]; then
  XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
elif [[ -d "/Applications/Xcode-beta.app" ]]; then
  XCODE_APP="/Applications/Xcode-beta.app"
else
  echo "RouteSweep needs Xcode.app or Xcode-beta.app in /Applications." >&2
  exit 1
fi
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
MIN_MACOS="13.0"

if [[ ! -x "$SWIFTC" || ! -d "$SDK" ]]; then
  echo "No usable macOS SDK and Swift compiler in $XCODE_APP." >&2
  exit 1
fi

# Listed explicitly rather than globbed into one variable, so a new file that
# was never added here fails loudly instead of silently not compiling in.
SOURCES=(
  "$ROOT_DIR/RouteSweep/Sources/Models.swift"
  "$ROOT_DIR/RouteSweep/Sources/Theme.swift"
  "$ROOT_DIR/RouteSweep/Sources/AppState.swift"
  "$ROOT_DIR/RouteSweep/Sources/RouteSweepApp.swift"
  "$ROOT_DIR"/RouteSweep/Sources/Core/*.swift
  "$ROOT_DIR"/RouteSweep/Sources/Providers/*.swift
  "$ROOT_DIR"/RouteSweep/Sources/UI/*.swift
)

mkdir -p "$BUILD_DIR/ModuleCache"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Building RouteSweep for $ARCH..."
"$SWIFTC" \
  -parse-as-library \
  -O \
  -sdk "$SDK" \
  -target "${ARCH}-apple-macosx${MIN_MACOS}" \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  -o "$APP/Contents/MacOS/RouteSweep" \
  "${SOURCES[@]}"

cp "$ROOT_DIR/RouteSweep/Info.plist" "$APP/Contents/Info.plist"
# Named AppIcon.icns to match CFBundleIconFile in the plist.
cp "$ROOT_DIR/Resources/Icon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/benign-monster-octopus.png" "$APP/Contents/Resources/benign-monster-octopus.png"
# Windscribe's own `locations` command answers with an empty payload on macOS,
# so the shipped list is the primary source, not a fallback.
cp "$ROOT_DIR/Resources/locations.json" "$APP/Contents/Resources/locations.json"
cp "$ROOT_DIR/Resources/surfshark_clusters.json" "$APP/Contents/Resources/surfshark_clusters.json"
COMMIT_SHA="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
/usr/libexec/PlistBuddy -c "Add :RouteSweepSourceCommit string $COMMIT_SHA" "$APP/Contents/Info.plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :RouteSweepSourceCommit $COMMIT_SHA" "$APP/Contents/Info.plist"

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 \
  || echo "warning: ad-hoc codesign failed; the app will still run locally." >&2

echo "Built $APP"

if [[ "${1:-}" != "--no-run" ]]; then
  open "$APP"
fi
