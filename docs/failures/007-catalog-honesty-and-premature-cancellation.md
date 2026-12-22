# Failure 007 — Catalog Corruption, Dishonest Direct Checks & Premature Sweep Cancellation

**Date:** 2026-12-22
**Severity:** High (wrong server counts, broken ExpressVPN connections, false-positive UDP claims, premature run aborts & stop/resume races)

## Summary

Independent auditing of RouteSweep (macOS + Windows C# core) against installed VPN clients (`Surfshark 4.31.1`, `Windscribe 2.25.8`, `ExpressVPN 14.3.1`) uncovered three linked defect classes:

1. **Server loading, parsing & counting defects:**
   - **ExpressVPN:** `ExpressVPNProvider.describe(region:)` left `node` empty and `city` empty on 120 country-only slugs (`armenia`, `algeria`, `turkey`, etc.), causing `connectID == ""` and colliding all 120 countries onto `expressvpn||<proto>`. City slugs got display text (`"Frankfurt #1"`) as `connectID` instead of the required CLI slug (`"germany-frankfurt-1"`), and 9 slugs (`turkey`, `czech-republic`, `bosnia-and-herzegovina`, `trinidad-and-tobago`, `saint-lucia`, `china`, `macau`, `myanmar`, `gaming-europe`) failed ISO matching under `Locale("en_US")`.
   - **Windscribe:** `loadLocations()` checked cached/bundled `locations.json` before live `windscribe-cli locations` (making live 201-POP CLI output dead code), and `locations.json` left `"US East"` / `"Canada East"` un-normalized so `"United States"` / `"Canada"` presets matched zero servers.
   - **Surfshark:** ASCII `'-'` (45) sorted before `'.'` (46), so static IP clusters (`de-fra-st001.prod.surfshark.com`) hijacked City representatives ahead of standard clusters (`de-fra.prod.surfshark.com`). Cached bundled 178-cluster files shadowed the newer installed `Surfshark 4.31.1` 177-cluster file.
   - **Direct reachability honesty:** Surfshark faked `wireguard` (UDP 51820) and `openvpnudp` (UDP 1194) via TCP 443/1443 + ICMP, set `fetchSucceeded = true` and `fetchSeconds = tcpSeconds`, and told users `"Loaded a page"` / `"Your traffic left from"`.
   - **Duplicate IDs & ghost selection counts:** Un-deduplicated catalogs risked `Dictionary(uniqueKeysWithValues:)` crashes; `ConfigPanel` `"Select all shown"` ignored local region filters; `protocolsSection` and `optionsSection` were dead code unreachable in Advanced mode.

2. **Premature cancellation & engine races:**
   - Standalone `AppState` lacked an `engine.objectWillChange` subscription (`engineSink`), leaving the UI stale while sweeps ran.
   - `waitForSettled(.connected)` aborted after 0.5s (`confirmStillDisconnected`) if the VPN daemon had not yet transitioned out of `.disconnected`.
   - `stop()` cleared `isRunning = false` immediately while spawning an untracked detached `disconnect()` task that raced and killed any immediately resumed run.
   - `ProcessRunner` started pipe readers before `process.run()`, returned `exitCode: -15` instead of `CancellationError` on cancellation, and Surfshark's DNS/TCP probes ignored `Task` cancellation.
   - `probeDirectRoute` returning `nil` silently dropped the target and broke `completedCount` vs `results.count`; terminal auth/daemon errors kept looping through remaining targets; `⌘R` and Quick Start rows bypassed live-tunnel consent.

3. **UI layout & clarity defects:**
   - `"Servers"` and `"10 picked"` wrapped mid-word at `900×700`; header subtitle and Lazy Mode copy truncated; Advanced mode hid Ports, Sweep Options, and Refresh List.

## Root Cause

- Display labels (`city`/`node`) were overloaded as provider CLI connection identifiers instead of keeping an explicit `connectIdentifier`.
- Standard vs static IP clusters and direct reachability vs authenticated live tunnels lacked explicit first-class model enums (`serverType`, `ProtocolAvailability`, `VerificationMode`, `RouteOutcome`, `SweepStopReason`).
- Engine lifecycle had no run-generation token (`activeRunID`), no tracked teardown task (`isStopping` + `waitForIdle()`), and no startup grace window before declaring a connect attempt prematurely disconnected.

## Detection & Prevention

- **Single source of truth & explicit types:** `VPNLocation.connectIdentifier`, `serverType`, `VPNLocation.normalizeCatalog`, `RoutePlanBuilder`, `ProtocolAvailability` (`.directReachable` / `.liveTunnel` / `.requiresTunnel`), `VerificationMode`, `SweepAccounting`, `SweepStopReason` mirrored across macOS Swift and Windows C# (`RouteSweep.Core`).
- **Explicit live-tunnel consent:** All start entry points (`Find my best route`, `Start Sweep`, `Lazy 10m`, Quick Start, `⌘R`) route through `requestStartSweep()` / `requestStartLazySweep()` + `pendingConsentAction`.
- **Deterministic regression suites:**
  - macOS: `bash script/test.sh` (`Tests/RouteSweepTests.swift`, 14 cases `RS-01`–`RS-14`).
  - Windows core: `dotnet run --project windows/RouteSweep.Core.Tests/RouteSweep.Core.Tests.csproj -c Release` (27 cases).
  - Harness static drift checks in `script/check_harness.py` guard `engineSink`, `connectIdentifier`, `ProtocolAvailability`, `requestStartSweep`, and `SweepAccounting`.

## Evidence

- Pre-fix deterministic reproducer confirmed all 7 failure modes (`REPRO-01`–`REPRO-07`) on HEAD `a926d1b`.
- Post-fix verification: `script/check_harness.py` PASS, `script/typecheck.sh` PASS, `script/test.sh` 14/14 PASS, Windows `RouteSweep.Core.Tests` 27/27 PASS, native BEFORE/AFTER screenshots visually verified at `900×700` and `1180×780` (Light + Dark).
