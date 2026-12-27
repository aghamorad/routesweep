#!/usr/bin/env bash
# Compiles and runs RouteSweep's deterministic macOS regression & parity suite.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
BUILD_DIR="$ROOT/.build/tests"
mkdir -p "$BUILD_DIR/ModuleCache"

if [[ -d "${XCODE_APP:-/Applications/Xcode.app}" ]]; then
    XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
elif [[ -d "/Applications/Xcode-beta.app" ]]; then
    XCODE_APP="/Applications/Xcode-beta.app"
else
    XCODE_APP=""
fi

if [[ -n "$XCODE_APP" ]]; then
    SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
    SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
else
    SWIFTC="$(xcrun --find swiftc)"
    SDK="$(xcrun --show-sdk-path)"
fi

"$SWIFTC" \
    -parse-as-library \
    -sdk "$SDK" \
    -target "$(uname -m)-apple-macosx13.0" \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    "$ROOT/RouteSweep/Sources/Models.swift" \
    "$ROOT/RouteSweep/Sources/Core/AppPaths.swift" \
    "$ROOT/RouteSweep/Sources/Core/ProcessRunner.swift" \
    "$ROOT/RouteSweep/Sources/Core/Probes.swift" \
    "$ROOT/RouteSweep/Sources/Core/SweepLog.swift" \
    "$ROOT/RouteSweep/Sources/Core/RunHistory.swift" \
    "$ROOT/RouteSweep/Sources/Core/SweepEngine.swift" \
    "$ROOT/RouteSweep/Sources/Providers/VPNProvider.swift" \
    "$ROOT/RouteSweep/Sources/Providers/SurfsharkProvider.swift" \
    "$ROOT/RouteSweep/Sources/Providers/WindscribeProvider.swift" \
    "$ROOT/RouteSweep/Sources/Providers/ExpressVPNProvider.swift" \
    "$ROOT/RouteSweep/Sources/AppState.swift" \
    "$ROOT/Tests/RouteSweepTests.swift" \
    -o "$BUILD_DIR/RouteSweepTests"

python3 "$ROOT/script/run_offline_tests.py" "$BUILD_DIR/RouteSweepTests"

# Offline updater feed and disposable old/new bundle transaction regressions.
bash "$ROOT/script/test_update_feed.sh"
python3 "$ROOT/script/test_update_swap.py"
python3 "$ROOT/script/test_export_literals.py"
