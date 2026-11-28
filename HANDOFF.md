# RouteSweep — Agent Handoff

## Project Overview
- **Repo / Folder:** `/Volumes/HDD-C3PO/Projects/RouteSweep` (symlinked at `/Users/Morad/C3PO/RouteSweep`)
- **GitHub:** `https://github.com/aghamorad/routesweep`
- **Bundle ID:** `com.routesweep.app`
- **Role:** Standalone macOS VPN route benchmarker (Surfshark, Windscribe, ExpressVPN) with Simple & Advanced modes and optional Markdown log export (`~/Documents/RouteSweep/route-log.md`).
- **Hard Rule:** Never disconnect or tamper with Morad's active VPN during testing or Surfshark sweeps.

## Current State (2026-11-28) — `v0.2.0` (build `2`)
- **Non-Hanging Surfshark Support (`SurfsharkProvider.swift`, `AppPaths.swift`, `Resources/surfshark_clusters.json`):**
  - Added full Surfshark provider with `managesSystemTunnel = false`.
  - Loads live clusters from `/Applications/Surfshark.app/Contents/Resources/clusters.json` (falling back to bundled `surfshark_clusters.json` or live API refresh).
  - Probes each cluster directly using bounded-timeout IPv4 DNS (`getaddrinfo`), non-blocking POSIX TCP `1443`/`443` `poll()` handshakes, and fast ICMP `ping` — never calls `scutil --nc start/stop` and never touches the user's active VPN.
  - Default provider in `AppState` is now `.surfshark` so the app works immediately out of the box without flickering the active VPN.
- **Instant Subprocess Cancellation & Engine Hardening (`ProcessRunner.swift`, `SweepEngine.swift`):**
  - Added thread-safe `ProcessBox` cancellation in `onCancel` and bounded `group.wait(timeout: .now() + 0.5)` pipe drain so stopping any sweep or hitting a deadlocked child never hangs.
  - Added direct-probe engine branching (`!provider.managesSystemTunnel`), race-free `stop()`, and early bailout after 8 consecutive `.unknown` tunnel states.
- **macOS 26/27 Liquid Glass ("Golden Gate") UI Overhaul (`Theme.swift`, `ContentView.swift`, `SimpleMode.swift`, `ConfigPanel.swift`, `ResultsPanel.swift`, `Components.swift`):**
  - Translucent behind-window vibrancy (`RouteVibrancyBackground` — zero idle CPU), obsidian/alabaster window ground, floating `22pt` Liquid Glass control panel (no flat slab or harsh vertical divider), `18pt` continuous squircle cards, full `Capsule()` chips and action buttons (`RouteCapsuleButtonStyle` with `@available(macOS 26.0, *)` `.glassEffect` and `InsettableShape` macOS 13–15 fallback).
  - Added 1-click provider picker (`Surfshark` / `Windscribe` / `ExpressVPN`) directly in Simple Mode.
  - Preserved **"Made by Morad"** in the floating glass status bar and `Info.plist`.
- **Provenance:** Both `script/build.sh` and `script/package_release.sh` bundle `surfshark_clusters.json` and stamp `RouteSweepSourceCommit` into `Info.plist`.

## Next Steps / Notes
- Installed build lives at `/Applications/RouteSweep.app`.
- Release archives live in `Distribution/` (`RouteSweep-0.2.0-universal.zip` and `RouteSweep-0.2.0-arm64.zip`).
