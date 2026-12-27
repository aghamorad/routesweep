#!/usr/bin/env bash
# Build the production planner/state with fake providers and isolated preferences/storage.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
out="$(mktemp -d "${TMPDIR:-/tmp}/routeplan.fixture.XXXXXXXX")"
trap 'rm -rf -- "$out"' EXIT
mkdir -p "$out/home/Library/Application Support" "$out/home/Library/Preferences" "$out/home/Documents"
src="$root/RouteSweep/Sources"
xcrun swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx13.0" \
    "$src/Models.swift" "$src/Core/AppPaths.swift" "$src/Core/ProcessRunner.swift" \
    "$src/Core/Probes.swift" "$src/Core/SweepLog.swift" "$src/Core/RunHistory.swift" "$src/Core/SweepEngine.swift" \
    "$src/Providers/"*.swift "$src/AppState.swift" "$root/Tests/LeanPlanChecks.swift" -o "$out/check"
HOME="$out/home" CFFIXED_USER_HOME="$out/home" ROUTESWEEP_FIXTURE_HOME="$out/home" /usr/bin/time -l "$out/check"
