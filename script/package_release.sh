#!/usr/bin/env bash
# Build both reviewed macOS variants and publish the complete private output set.
# Default: a NEW Distribution/ directory. Never installs or replaces prior output.
set -euo pipefail
umask 077
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
if [[ $# -eq 0 ]]; then
  DEST="$ROOT_DIR/Distribution"
elif [[ $# -eq 2 && "$1" == --out-dir ]]; then
  DEST="$2"
else
  echo "Usage: script/package_release.sh [--out-dir NEW_DIRECTORY]" >&2; exit 64
fi
PARENT="$(cd "$(dirname "$DEST")" && pwd -P)"
DEST="$PARENT/$(basename "$DEST")"
case "$DEST/" in /Applications/*|/System/*|"$HOME"/Applications/*) echo 'Choose a private package directory.' >&2; exit 1 ;; esac
[[ ! -e "$DEST" && ! -L "$DEST" ]] || { echo "Already exists: $DEST; nothing replaced." >&2; exit 1; }
COMMIT="$(git -C "$ROOT_DIR" rev-parse --verify HEAD^{commit})"
if [[ -n "$(git -C "$ROOT_DIR" status --porcelain --untracked-files=all -- RouteSweep Resources script/package_release.sh)" ]]; then
  echo 'Commit reviewed source, resources and build script first.' >&2; exit 1
fi
if [[ -d "${XCODE_APP:-/Applications/Xcode.app}" ]]; then
  XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
elif [[ -d /Applications/Xcode-beta.app ]]; then
  XCODE_APP=/Applications/Xcode-beta.app
else
  echo 'RouteSweep packaging needs Xcode.' >&2; exit 1
fi
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
[[ -x "$SWIFTC" && -d "$SDK" ]] || { echo 'No usable compiler/SDK.' >&2; exit 1; }
WORK_ROOT="$(mktemp -d "$PARENT/.routesweep-stage.XXXXXXXX")"
trap 'rm -rf -- "$WORK_ROOT"' EXIT
src="$WORK_ROOT/source"; out="$WORK_ROOT/output"
mkdir "$src" "$out"
git -C "$ROOT_DIR" archive "$COMMIT" -- RouteSweep Resources | tar -xf - -C "$src"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$src/RouteSweep/Info.plist")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid version stamp.' >&2; exit 1; }
for arch in arm64 x86_64; do
  echo "Compiling $arch..."
  "$SWIFTC" -parse-as-library -O -warnings-as-errors -file-prefix-map "$src=." -sdk "$SDK" \
    -target "${arch}-apple-macosx13.0" -module-cache-path "$WORK_ROOT/ModuleCache-$arch" \
    -o "$WORK_ROOT/RouteSweep-$arch" "$src/RouteSweep/Sources/"*.swift \
    "$src/RouteSweep/Sources/"{Core,Providers,UI}/*.swift
done
lipo -create -output "$WORK_ROOT/RouteSweep-universal" "$WORK_ROOT/RouteSweep-arm64" "$WORK_ROOT/RouteSweep-x86_64"
case "$(lipo -archs "$WORK_ROOT/RouteSweep-universal")" in 'arm64 x86_64'|'x86_64 arm64') ;; *) exit 1;; esac
[[ "$(lipo -archs "$WORK_ROOT/RouteSweep-arm64")" == arm64 ]]
stage_app() {
  local dest="$1" binary="$2"
  mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources"
  cp "$binary" "$dest/Contents/MacOS/RouteSweep"
  chmod +x "$dest/Contents/MacOS/RouteSweep"
  cp "$src/RouteSweep/Info.plist" "$dest/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Add :RouteSweepSourceCommit string $COMMIT" "$dest/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :RouteSweepSourceCommit $COMMIT" "$dest/Contents/Info.plist"
  for name in Icon.icns benign-monster-octopus.png locations.json surfshark_clusters.json; do
    local target="$name"; [[ "$name" != Icon.icns ]] || target=AppIcon.icns
    [[ -s "$src/Resources/$name" && ! -L "$src/Resources/$name" ]]
    cp "$src/Resources/$name" "$dest/Contents/Resources/$target"
    cmp -s "$src/Resources/$name" "$dest/Contents/Resources/$target"
  done
  plutil -lint "$dest/Contents/Info.plist"
  codesign --force --deep --sign - "$dest"
  codesign --verify --deep --strict "$dest"
}
stage_app "$out/RouteSweep.app" "$WORK_ROOT/RouteSweep-universal"
stage_app "$out/RouteSweep-arm64.app" "$WORK_ROOT/RouteSweep-arm64"
(cd "$out"; ditto -c -k --sequesterRsrc --keepParent RouteSweep.app "RouteSweep-${VERSION}-universal.zip"; ditto -c -k --sequesterRsrc --keepParent RouteSweep-arm64.app "RouteSweep-${VERSION}-arm64.zip")
# A single same-volume exclusive rename publishes both complete bundles and zips.
python3 - "$out" "$DEST" <<'PY'
import ctypes, os, sys
lib = ctypes.CDLL(None,use_errno=True); rename = lib.renamex_np
rename.argtypes = [ctypes.c_char_p,ctypes.c_char_p,ctypes.c_uint]; rename.restype = ctypes.c_int
if rename(os.fsencode(sys.argv[1]),os.fsencode(sys.argv[2]),4):
    n=ctypes.get_errno(); raise OSError(n,os.strerror(n),sys.argv[2])
PY
echo "Packaged RouteSweep $VERSION ($COMMIT) without installation in $DEST"
