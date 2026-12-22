#!/usr/bin/env bash
# Builds self-contained single-file RouteSweep.exe for Windows 10/11 (x64 & arm64)
# from macOS, Linux, or Windows using .NET 8 SDK, runs all Core regression tests,
# and writes friend-ready zips into Distribution/.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
export DOTNET_CLI_TELEMETRY_OPTOUT=1

if command -v dotnet >/dev/null 2>&1; then
  DOTNET="dotnet"
elif [[ -x "$HOME/C3PO/Tools/dotnet/dotnet" ]]; then
  export DOTNET_ROOT="$HOME/C3PO/Tools/dotnet"
  DOTNET="$DOTNET_ROOT/dotnet"
else
  echo "RouteSweep Windows packaging requires .NET 8 SDK (dotnet)." >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/RouteSweep/Info.plist" 2>/dev/null \
  || python3 -c "import re; print(re.search(r'<Version>([^<]+)</Version>', open('$ROOT_DIR/windows/RouteSweep.Windows/RouteSweep.Windows.csproj').read()).group(1))")"
SHA="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo dev)"
DIST_DIR="$ROOT_DIR/Distribution"
STAGE_ROOT="$ROOT_DIR/.build/windows-release"

mkdir -p "$DIST_DIR" "$STAGE_ROOT"

echo "1/4 Running Harness & Drift Checks..."
python3 "$ROOT_DIR/script/check_harness.py"

echo "2/4 Running RouteSweep.Core Permanent Regression Tests..."
"$DOTNET" build "$ROOT_DIR/windows/RouteSweep.Core.Tests/RouteSweep.Core.Tests.csproj" -c Release -t:Rebuild -p:Deterministic=true -p:PathMap="$ROOT_DIR=." -v:q
"$DOTNET" run --project "$ROOT_DIR/windows/RouteSweep.Core.Tests/RouteSweep.Core.Tests.csproj" -c Release

build_arch() {
  local rid="$1" label="$2"
  local out="$STAGE_ROOT/RouteSweep-Windows-$label"
  rm -rf "$out"
  mkdir -p "$out"

  echo "3/4 Publishing Windows $label ($rid) single-file RouteSweep.exe..."
  "$DOTNET" clean "$ROOT_DIR/windows/RouteSweep.Windows/RouteSweep.Windows.csproj" -c Release -v:q >/dev/null 2>&1 || true
  "$DOTNET" publish "$ROOT_DIR/windows/RouteSweep.Windows/RouteSweep.Windows.csproj" \
    -c Release -r "$rid" --self-contained true \
    -p:EnableWindowsTargeting=true \
    -p:PublishSingleFile=true \
    -p:IncludeNativeLibrariesForSelfExtract=true \
    -p:EnableCompressionInSingleFile=true \
    -p:DebugType=none -p:DebugSymbols=false \
    -p:Deterministic=true -p:PathMap="$ROOT_DIR=." \
    -p:RouteSweepCommit="$SHA" \
    -o "$out"

  cat > "$out/README-Windows.txt" <<EOF
RouteSweep v${VERSION} for Windows (Made by Morad)
================================================

HOW TO USE (NO INSTALLER OR RUNTIME NEEDED):
1. Right-click this ZIP file and choose "Extract All..." to a folder (for example Desktop or Documents).
2. Double-click RouteSweep.exe.
   - If Windows Defender SmartScreen appears, click "More info" -> "Run anyway".
   - RouteSweep is open-source and does not require Administrator rights.
3. Follow the quick 30-second interactive Guide on first launch!
   - Surfshark Direct Check works right away even without Surfshark installed, and NEVER disconnects your active VPN.
   - Windscribe and ExpressVPN are detected automatically if installed and signed in.

ACCESSIBILITY:
- Press Ctrl+ / Ctrl- (or click A+ / A- in the top bar) to zoom text size anytime.
- Click the Sun/Moon icon to toggle Dark / Light theme.
- Click "Guide" in the top bar anytime to replay the interactive walkthrough.

Official GitHub & Updates: https://github.com/aghamorad/routesweep
EOF

  rm -f "$out"/*.pdb
  local zip="$DIST_DIR/RouteSweep-${VERSION}-Windows-${label}.zip"
  rm -f "$zip"
  ( cd "$out" && zip -q -r "$zip" . )
  echo "Packaged $zip ($(du -h "$zip" | awk '{print $1}'))"
}

build_arch "win-x64" "x64"
build_arch "win-arm64" "arm64"

echo "4/4 Refreshing SHA256SUMS.txt..."
( cd "$DIST_DIR" && shasum -a 256 RouteSweep-${VERSION}-*.zip > SHA256SUMS.txt && cat SHA256SUMS.txt )
