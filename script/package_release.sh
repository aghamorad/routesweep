#!/usr/bin/env bash
# Builds the shippable RouteSweep.app: universal (arm64 + x86_64), ad-hoc
# signed, zipped for handing to someone else.
#
#   script/package_release.sh
#
# Writes into Distribution/ inside the project tree. Refuses to overwrite an
# existing build, so a half-finished run never leaves you shipping one.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/Distribution"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "$ROOT_DIR/RouteSweep/Info.plist")"

if [[ -d "${XCODE_APP:-/Applications/Xcode.app}" ]]; then
  XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
elif [[ -d "/Applications/Xcode-beta.app" ]]; then
  XCODE_APP="/Applications/Xcode-beta.app"
else
  echo "RouteSweep packaging needs Xcode.app or Xcode-beta.app in /Applications." >&2
  exit 1
fi
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
MIN_MACOS="13.0"

if [[ ! -x "$SWIFTC" || ! -d "$SDK" ]]; then
  echo "No usable macOS SDK and Swift compiler in $XCODE_APP." >&2
  exit 1
fi

UNIVERSAL_APP="$DIST_DIR/RouteSweep.app"
ARM_APP="$DIST_DIR/RouteSweep-arm64.app"

for path in "$UNIVERSAL_APP" "$ARM_APP"; do
  if [[ -e "$path" ]]; then
    echo "$path already exists. Move it aside before packaging." >&2
    exit 1
  fi
done

WORK_ROOT="$(mktemp -d /private/tmp/routesweep-release.XXXXXX)"
cleanup() { rm -rf "$WORK_ROOT"; }
trap cleanup EXIT

SOURCES=(
  "$ROOT_DIR/RouteSweep/Sources/Models.swift"
  "$ROOT_DIR/RouteSweep/Sources/Theme.swift"
  "$ROOT_DIR/RouteSweep/Sources/AppState.swift"
  "$ROOT_DIR/RouteSweep/Sources/RouteSweepApp.swift"
  "$ROOT_DIR"/RouteSweep/Sources/Core/*.swift
  "$ROOT_DIR"/RouteSweep/Sources/Providers/*.swift
  "$ROOT_DIR"/RouteSweep/Sources/UI/*.swift
)

# Compile one architecture at a time, then fuse with lipo. swiftc cannot emit a
# universal binary in a single pass unless it is driving an Xcode project.
build_slice() {
  local arch="$1" out="$2"
  local phys_root
  phys_root="$(cd "$ROOT_DIR" && pwd -P)"
  echo "Compiling $arch..."
  "$SWIFTC" \
    -parse-as-library \
    -O \
    -file-prefix-map "$ROOT_DIR=." \
    -file-prefix-map "$phys_root=." \
    -sdk "$SDK" \
    -target "${arch}-apple-macosx${MIN_MACOS}" \
    -module-cache-path "$WORK_ROOT/ModuleCache-$arch" \
    -o "$out" \
    "${SOURCES[@]}"
}

stage_app() {
  local dest="$1" binary="$2"
  rm -rf "$dest"
  mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources"
  cp "$binary" "$dest/Contents/MacOS/RouteSweep"
  cp "$ROOT_DIR/RouteSweep/Info.plist" "$dest/Contents/Info.plist"
  cp "$ROOT_DIR/Resources/Icon.icns" "$dest/Contents/Resources/AppIcon.icns"
  cp "$ROOT_DIR/Resources/benign-monster-octopus.png" "$dest/Contents/Resources/benign-monster-octopus.png"
  cp "$ROOT_DIR/Resources/locations.json" "$dest/Contents/Resources/locations.json"
  cp "$ROOT_DIR/Resources/surfshark_clusters.json" "$dest/Contents/Resources/surfshark_clusters.json"
  local commit_sha
  commit_sha="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  /usr/libexec/PlistBuddy -c "Add :RouteSweepSourceCommit string $commit_sha" "$dest/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :RouteSweepSourceCommit $commit_sha" "$dest/Contents/Info.plist"
  chmod +x "$dest/Contents/MacOS/RouteSweep"
  codesign --force --deep --sign - "$dest" >/dev/null 2>&1 \
    || echo "warning: ad-hoc codesign failed for $dest" >&2
}

mkdir -p "$DIST_DIR"

build_slice arm64  "$WORK_ROOT/RouteSweep-arm64"
build_slice x86_64 "$WORK_ROOT/RouteSweep-x86_64"

echo "Fusing universal binary..."
lipo -create -output "$WORK_ROOT/RouteSweep-universal" \
  "$WORK_ROOT/RouteSweep-arm64" "$WORK_ROOT/RouteSweep-x86_64"
lipo -info "$WORK_ROOT/RouteSweep-universal"

stage_app "$UNIVERSAL_APP" "$WORK_ROOT/RouteSweep-universal"
stage_app "$ARM_APP"       "$WORK_ROOT/RouteSweep-arm64"

# ditto, not zip: it preserves the executable bit and the bundle's resource
# forks, which a plain zip of a .app does not.
( cd "$DIST_DIR" && ditto -c -k --sequesterRsrc --keepParent \
    "RouteSweep.app" "RouteSweep-${VERSION}-universal.zip" )
( cd "$DIST_DIR" && ditto -c -k --sequesterRsrc --keepParent \
    "RouteSweep-arm64.app" "RouteSweep-${VERSION}-arm64.zip" )

echo
echo "Packaged RouteSweep $VERSION:"
ls -lh "$DIST_DIR"
