#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/routesweep-qa-XXXXXXXX)
trap 'rm -rf -- "$root"' EXIT
src="${1:-$(pwd -P)}"
# The reviewed AppPaths override is always included, also for the old source comparison.
cores=(); for f in "$src"/RouteSweep/Sources/Core/*.swift; do [[ "$(basename "$f")" == AppPaths.swift ]] || cores+=("$f"); done
xcrun swiftc -j 3 -O -warnings-as-errors -parse-as-library "$src"/RouteSweep/Sources/{Models,Theme,AppState}.swift RouteSweep/Sources/Core/AppPaths.swift "${cores[@]}" "$src"/RouteSweep/Sources/{Providers,UI}/*.swift Tests/NativeShellIdleTests.swift -o "$root/test"
cat > "$root/offline.sb" <<PROFILE
(version 1)
(allow default)
(deny network-outbound (remote ip))
(deny process-exec)
(allow process-exec (literal "$root/test"))
(deny file-read* (subpath "$HOME/Library/Application Support/RouteSweep") (subpath "$HOME/Documents/RouteSweep") (subpath "/Applications/Windscribe.app") (subpath "/Applications/ExpressVPN.app") (subpath "/Applications/Surfshark.app"))
(deny file-write* (subpath "$HOME") (subpath "/Volumes/SANDISK-MO"))
PROFILE
HOME="$root" CFFIXED_USER_HOME="$root" ROUTESWEEP_QA_ROOT="$root" /usr/bin/sandbox-exec -f "$root/offline.sb" "$root/test"
