#!/bin/bash
# Optional argument 1: a different source tree (e.g. a frozen baseline worktree).
# Optional args 2–5: simple|advanced|failed|all|proof|scroll-simple, rows, cycles, idle seconds.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
src="${1:-$here}/RouteSweep/Sources"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/fixture-disk-root" "$tmp/home"
cat "$src/Core/SweepEngine.swift" "$here/Tests/NativeResultPerf/Seed.swift.inc" > "$tmp/SweepEngine.swift"
files=()
for f in "$src"/Core/*.swift; do case "$f" in */AppPaths.swift|*/SweepEngine.swift) continue;; esac; files+=("$f"); done
xcrun swiftc -O -j 3 -parse-as-library "$src"/{Models,Theme,AppState}.swift "${files[@]}" "$src"/{Providers,UI}/*.swift "$tmp/SweepEngine.swift" "$here"/Tests/NativeResultPerf/*.swift -o "$tmp/probe"
cat > "$tmp/offline.sb" <<'PROFILE'
(version 1)
(allow default)
(deny network-outbound (remote ip "*:*"))
(deny file-read* file-write* (subpath (param "LIVE_SUPPORT")) (subpath (param "LIVE_LOG")) (literal (param "LIVE_PREFS")))
PROFILE
modes=("${2:-all}")
if [[ ${modes[0]} == all ]]; then modes=(simple failed advanced); fi
if [[ ${modes[0]} == proof ]]; then modes=(proof-simple proof-failed proof-advanced); fi
for mode in "${modes[@]}"; do
  env HOME="$tmp/home" CFFIXED_USER_HOME="$tmp/home" ROUTESWEEP_FIXTURE_ROOT="$tmp/fixture-disk-root" \
    /usr/bin/sandbox-exec -D "LIVE_SUPPORT=$HOME/Library/Application Support/RouteSweep" \
    -D "LIVE_LOG=$HOME/Documents/RouteSweep" -D "LIVE_PREFS=$HOME/Library/Preferences/com.routesweep.app.plist" \
    -f "$tmp/offline.sb" "$tmp/probe" "$mode" "${3:-384}" "${4:-4}" "${5:-1}"
done
if [[ -n $(ls -A "$tmp/fixture-disk-root") ]]; then
  echo "Unexpected application disk write during result presentation" >&2
  exit 1
fi
