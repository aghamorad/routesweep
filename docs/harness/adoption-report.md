# RouteSweep — Harness Engineering Adoption & Verification Report (`v0.4.0`)

Date: `2026-12-02`

## 1. Repository Inspection Findings (Before Edits)

- **Stack inspected:** Native macOS Swift 6 / SwiftUI app (`RouteSweep/Sources/`), built via `script/build.sh` and `script/package_release.sh` (universal `arm64` + `x86_64`), with bundled `Resources/surfshark_clusters.json` (178 clusters) and `Resources/locations.json` (75 country groups).
- **Gaps & bugs discovered during inspection & testing:**
  1. **Doc drift:** `README.md` still listed Surfshark as `"Not yet"`, contradicting `v0.2.0` and `v0.3.0`.
  2. **`TunnelState` substring collision bug (macOS + Windows):** `TunnelState.parse("Disconnecting")` returned `.connecting` because `"disconnecting"` contains `"connecting"` and was checked in the wrong order. Caught immediately by our new permanent regression test `TestTunnelStateParsing` (`17/18` → fixed → `18/18`) and fixed on **both** macOS and Windows.
  3. **HTML attribute quote break (Windows UI):** Visual inspection of headless Chrome screenshots caught `JSON.stringify` unescaped inside double-quoted `onclick="..."` breaking the Winner Card's **Copy instructions** button. Fixed by HTML-escaping `jsStr()` and locked in `script/check_harness.py`.
  4. **Windows flag glyph & narrow-screen wrap bugs:** Windows Segoe UI Emoji does not render country flag emojis; replaced with crisp 2-letter glass badges (`.cc-badge`). Fixed narrow-window header wrapping and single-line tabular metric columns (`white-space: nowrap`) verified by re-captured screenshots.
  5. **Windows OS portability traps prevented upfront:** Replaced `HttpListener` (which can fail with `http.sys` Access Denied on non-admin PCs) with pure `TcpListener` loopback HTTP/1.1 (`LoopbackHttpServer.cs`), replaced `ping.exe` stdout parsing (breaks on non-English Windows locales) with native `System.Net.NetworkInformation.Ping`, and avoided `Assembly.Location` in single-file builds.

## 2. Harness Artifacts Added / Updated

| Artifact | Purpose |
| --- | --- |
| `AGENTS.md` | Target-specific rules, architecture map, safety invariants, and exact verification commands |
| `script/check_harness.py` | Portable Python 3 stdlib drift & invariant checker (10 automated checks) |
| `windows/RouteSweep.Core.Tests/` | Zero-NuGet permanent regression test suite (18 tests covering past failures, parsers, verdicts, CSV/MD export, cancellation, safety) |
| `docs/failures/001`–`005` | Failure memory notes with Root Cause + Detection & Prevention |
| `script/package_windows.sh` | Reproducible cross-platform Windows `x64` + `arm64` single-file packager with `README-Windows.txt` + `SHA256SUMS.txt` |
| `docs/ci/ci-and-release.yml` | Ready-to-enable GitHub Actions `windows-latest` CI & release workflow (stored in `docs/ci/` until OAuth token adds `workflow` scope) |
| `README.md`, `CHANGELOG.md`, `docs/PRODUCT.md`, `docs/DESIGN.md` | Realigned with `v0.4.0` macOS + Windows + Surfshark + Guided Tour implementation |

## 3. Commands Executed & Observed Results

| Command | Result |
| --- | --- |
| `python3 script/check_harness.py` | **PASS** — `10 passed, 0 failed` |
| `dotnet run --project windows/RouteSweep.Core.Tests/RouteSweep.Core.Tests.csproj -c Release` | **PASS** — `Passed: 18, Failed: 0` (`TreatWarningsAsErrors=true`, 0 warnings) |
| `dotnet publish windows/RouteSweep.Windows/RouteSweep.Windows.csproj -c Release -r win-x64 --self-contained true -p:EnableWindowsTargeting=true -p:PublishSingleFile=true` | **PASS** — `PE32+ executable (GUI) x86-64, for MS Windows` (`69 MB`) |
| `dotnet publish windows/RouteSweep.Windows/RouteSweep.Windows.csproj -c Release -r win-arm64 --self-contained true -p:EnableWindowsTargeting=true -p:PublishSingleFile=true` | **PASS** — `PE32+ executable (GUI) Aarch64, for MS Windows` (`65 MB`) |
| `bash script/typecheck.sh` | **PASS** — `RouteSweep type-check passed` |
| `bash script/package_release.sh` | **PASS** — Universal `x86_64 + arm64` `.app` + zips packaged & installed to `/Applications/RouteSweep.app` |
| `python3 /Users/Morad/Skills/anti-slop-design/scripts/scan_ui_slop.py windows/RouteSweep.Windows/wwwroot/index.html` | **PASS** — `0 BAN, 0 WARN, 0 INFO` |
| `python3 /Users/Morad/Skills/anti-slop-design/scripts/scan_ui_slop.py RouteSweep/Sources` | **PASS** — `0 BAN, 0 WARN` |
| Headless Chrome visual verification (`win_tour_step1/4/5`, `win_winner_dark_v2`, `win_advanced_light_v2`, `win_narrow_mobile_v2`) | **PASS** — All 6 views visually inspected; quote-break and wrapping bugs fixed & re-verified |

## 4. Assumptions, Limits & Unresolved / Manual Follow-Up

1. **Physical Windows 10/11 Hardware Smoke Test (Manual Follow-Up):** Because this release was built and verified on macOS (`.NET 8` native cross-compilation + 18 Core tests + Chromium UI verification), the compiled `RouteSweep.exe` (`win-x64` / `win-arm64`) has **not** yet been double-clicked on a physical Windows 10 or Windows 11 PC with live Windows Windscribe/ExpressVPN CLIs installed. Before sending widely, do a 2-minute smoke test on one Windows PC (double-click `RouteSweep.exe`, verify SmartScreen bypass, step through the 5-step Guide, run one Surfshark Direct Check, and close the window cleanly).
2. **GitHub Actions Auto-CI Activation (Optional):** The current `gh` OAuth token has scopes `repo, gist, read:org` (without `workflow`), so GitHub blocks pushes directly to `.github/workflows/`. The complete workflow is saved at `docs/ci/ci-and-release.yml`; to activate automated `windows-latest` CI runs on GitHub, run `gh auth refresh -h github.com -s workflow`, copy `docs/ci/ci-and-release.yml` to `.github/workflows/ci-and-release.yml`, and push.
3. **Windows Authenticode Code Signing:** `RouteSweep.exe` is unsigned (no commercial EV code-signing certificate). First-time Windows users will see Windows Defender SmartScreen once and click **More info → Run anyway** (clearly documented in `README-Windows.txt` inside every zip).


## 5. 2026-12-18 — v0.4.2 Route Sweep Advanced & Responsive Verification

| Command | Result |
| --- | --- |
| `python3 script/check_harness.py` | **PASS** — `15 passed, 0 failed` (incl. new Advanced/node-name/FlowRow/responsive/Windows-transition checks) |
| `bash script/typecheck.sh` | **PASS** — `RouteSweep type-check passed` |
| `bash script/package_release.sh` | **PASS** — universal `RouteSweep-0.4.2-universal.zip` + arm64 zip built |
| `bash script/package_windows.sh` | **PASS** — Core tests `20 passed, 0 failed`; `RouteSweep-0.4.2-Windows-x64.zip` + `arm64.zip`; SHA256SUMS refreshed |
| `scan_ui_slop.py` on macOS sources and Windows HTML | **PASS** — `0 BAN, 0 WARN` |
| Live screenshot verification | **PASS** — macOS 0.4.2 at 1100×828 and 949×768: Advanced opens on 177 individual datacenters with real node hostnames, header adapts (Guide icon capsule), client cards and action chips wrap without clipped labels |

**Still manual:** physical Windows 10/11 smoke test of the 0.4.2 exe (cross-built on macOS); no live sweep was run on the user's active VPN.
