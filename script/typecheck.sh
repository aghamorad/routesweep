#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/typecheck"

if [[ -d "${XCODE_APP:-/Applications/Xcode.app}" ]]; then
  XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
elif [[ -d "/Applications/Xcode-beta.app" ]]; then
  XCODE_APP="/Applications/Xcode-beta.app"
else
  echo "RouteSweep type-checking requires Xcode.app or Xcode-beta.app in /Applications." >&2
  exit 1
fi
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

if [[ ! -x "$SWIFTC" || ! -d "$SDK" ]]; then
  echo "RouteSweep type-checking could not find a usable macOS SDK and Swift compiler in $XCODE_APP." >&2
  exit 1
fi

mkdir -p "$BUILD_DIR/ModuleCache"

"$SWIFTC" \
  -typecheck \
  -parse-as-library \
  -sdk "$SDK" \
  -target arm64-apple-macosx13.0 \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  "$ROOT_DIR/RouteSweep/Sources/Models.swift" \
  "$ROOT_DIR/RouteSweep/Sources/Theme.swift" \
  "$ROOT_DIR/RouteSweep/Sources/AppState.swift" \
  "$ROOT_DIR/RouteSweep/Sources/RouteSweepApp.swift" \
  "$ROOT_DIR"/RouteSweep/Sources/Core/*.swift \
  "$ROOT_DIR"/RouteSweep/Sources/Providers/*.swift \
  "$ROOT_DIR"/RouteSweep/Sources/UI/*.swift

echo "RouteSweep type-check passed"
