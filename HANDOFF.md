# RouteSweep — Agent Handoff

## Project Overview
- **Repo / Folder:** `/Volumes/SANDISK-MO/AI Work/Projects/RouteSweep` (symlinked at `/Users/Morad/C3PO/RouteSweep`)
- **GitHub:** `https://github.com/aghamorad/routesweep`
- **Bundle ID (macOS):** `com.routesweep.app`
- **Role:** Standalone macOS + Windows 10/11 VPN route benchmarker (Surfshark, Windscribe, ExpressVPN) with Simple & Advanced modes, first-launch interactive spotlight & curved-arrow guided tutorial, quiet self-update checker, and optional Markdown log export (`~/Documents/RouteSweep/route-log.md` / `%USERPROFILE%\Documents\RouteSweep\route-log.md`).
- **Hard Rule:** Never disconnect or tamper with Morad's active VPN during testing or Surfshark sweeps.

## Current State (2026-12-20) — Color-Coded RouteSweep UX

- **UX & semantic color coding (`RouteSweep/Sources/Theme.swift`, `UI/SimpleMode.swift`, `UI/ConfigPanel.swift`, `script/check_harness.py`):**
  - Added shared semantic colors (`Theme.directSafe`, `Theme.liveTunnel`, `Theme.danger`) and `RoutePresetChip` pill component matching Housekeeper's Route Sweep.
  - Provider cards clearly badge `Safe · Direct` (emerald) for Surfshark vs `Live Tunnel` (amber) for Windscribe/ExpressVPN.
  - Simple mode presets simplified to one clean color-coded row (`Nearby`, `Europe & US`, `Clear`) with a color-coded `Find my best route` button (green for Safe Direct Check, amber for Live Tunnel).
  - Advanced mode selection bar replaced with one clean color-coded row (`All`, `1 / Country`, `Picked`, `Clear`) + `Pick by country…` menu.
  - Verified: `script/check_harness.py` `15/15`, `script/typecheck.sh` PASS (after clearing stale `ModuleCache`), `scan_ui_slop.py` `0 BAN / 0 WARN`.

## Previous State (2026-12-18) — `v0.4.2` (build `5`)

- **Route Sweep Advanced list & responsive layout (macOS + Windows):**
  - Opening Advanced switches to individual datacenters and keeps exactly one representative per picked city (`RouteSelectionPolicy`); manual City/Every datacenter toggles translate the selection instead of clearing it.
  - macOS `LocationRowView` now shows the real node hostname (was literally "node"), with hover feedback, 36pt hit height and full-label help.
  - macOS `ContentView` adapts the control panel (300–354pt), header (Guide collapses to an icon capsule below 1000pt) and window minimum (900×700); `DetectedClientsPicker` wraps in an adaptive grid; selection actions use FlowRow ("Select all shown", "First per country", "Only picked", "Clear picks").
  - Windows `index.html`: `enterAdvancedMode()` + selection-preserving `setGranularity()`, 1120px sidebar breakpoint.
  - Verified: `script/check_harness.py` 15/15, `script/typecheck.sh` PASS, `RouteSweep.Core.Tests` 20/20, macOS universal `.app` rebuilt & installed (`/Applications/RouteSweep.app` 0.4.2), Windows x64/arm64 zips rebuilt in `Distribution/`, anti-slop scans 0 BAN/0 WARN, live screenshots inspected at 1100×828, 949×768 (Advanced datacenter list with node hostnames and adaptive header).
  - Failure memory: `docs/failures/006-route-sweep-advanced-list-and-responsive.md`.

## Previous State (2026-12-02) — `v0.4.0` (build `4`)
- **RouteSweep for Windows (`windows/` — self-contained single-file `win-x64` & `win-arm64`):**
  - `RouteSweep.Core` (`net8.0`, zero NuGet packages): cross-platform engine, Surfshark direct cluster probe (`ManagesSystemTunnel => false`), Windscribe (`2.25.8+` schema-tolerant CLI), ExpressVPN (`14.3.1+` schema-tolerant CLI + ISO country matcher), locale-independent native `System.Net.NetworkInformation.Ping`, IPv4-only DNS + non-blocking TCP `1443`/`443` probes, `HttpClient` TLS fetch probe, RFC 4180 CSV exporter, Markdown `SweepLog`, and quiet GitHub `UpdateChecker`.
  - `RouteSweep.Windows` (`net8.0-windows`, WinForms + `LoopbackHttpServer` pure `TcpListener` on `127.0.0.1` — zero `http.sys` ACL or Admin UAC risk): single-instance Mutex + named-pipe wake-up, System Tray with custom multi-resolution `Resources/Icon.ico`, isolated Edge/Chrome/Brave App Mode shell with default-browser fallback, Hovering Two-Sheet Liquid Glass UI (`wwwroot/index.html`) with Dark/Light mode, `Ctrl+`/`Ctrl-` + `A-`/`A`/`A+` zoom, 2-letter glass country badges (avoiding broken Windows flag emojis), Active-VPN guard modal, Update Available pop-up, "More Apps by Morad" (no `RANT`), and **"Made by Morad"**.
- **Interactive Spotlight + Curved-Arrow Speech-Bubble Guided Tutorial (macOS & Windows):**
  - First-launch 5-step walkthrough highlighting each live control with a dimmed spotlight mask, glowing jewel-teal halo, curved dashed arrow, and Liquid Glass speech bubble with custom geometric Guide Bot emblem — replayable anytime via the **Guide** pill.
  - Added to macOS (`RouteSweep/Sources/UI/GuidedTourOverlay.swift`, `RouteSweep/Sources/Core/UpdateChecker.swift`, `ContentView.swift`, `SimpleMode.swift`) alongside quiet self-update pop-up and "More Apps".
- **Harness Engineering & Bug Fixes (`AGENTS.md`, `docs/failures/001–005`, `script/check_harness.py`, `windows/RouteSweep.Core.Tests`, `docs/harness/adoption-report.md`):**
  - Caught and fixed `TunnelState.parse("Disconnecting")` substring collision bug on **both** macOS (`Models.swift`) and Windows (`Models.cs`) via permanent regression test `TestTunnelStateParsing`.
  - Caught and fixed HTML double-quoted `onclick` attribute quote-break in `index.html` via headless Chrome visual verification across 6 views.
  - Verified: `10/10` `script/check_harness.py`, `18/18` `RouteSweep.Core.Tests`, `0 BAN / 0 WARN` anti-slop scan on both macOS and Windows UIs, Swift universal build (`x86_64 + arm64`) installed at `/Applications/RouteSweep.app`, and Windows `win-x64` (`69 MB` exe) + `win-arm64` (`65 MB` exe) zips packaged in `Distribution/` and published on GitHub Release `v0.4.0`.

## Build & Verification Commands
- Portable `.NET 8` SDK installed at `/Users/morad/C3PO/Tools/dotnet/dotnet`.
- `python3 script/check_harness.py`
- `bash script/typecheck.sh && bash script/package_release.sh`
- `bash script/package_windows.sh`

## Open Manual Follow-Up
- Perform a quick 2-minute live smoke test of `RouteSweep-0.4.0-Windows-x64.zip` on a physical Windows 10/11 PC (double-click `RouteSweep.exe`, SmartScreen "More info -> Run anyway", step through the Guide, run a Surfshark Direct Check).
- Optional: run `gh auth refresh -h github.com -s workflow`, copy `docs/ci/ci-and-release.yml` to `.github/workflows/ci-and-release.yml`, and push to activate automated GitHub Actions Windows CI.
