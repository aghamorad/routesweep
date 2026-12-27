## 0.4.5

- **Lean Runtime & Result Presentation (macOS & Windows):** Ranked Simple Mode results once and lazily materialized visible rows, reused immutable indexed sweep plans across unchanged settings (collapsing multi-country saves into one write), indexed Windows results with ordered delta polling, and removed broad window drag recomputation (`isMovableByWindowBackground`) in favor of explicit titlebar ownership.
- **Adversarial Safety & Teardown Hardening:** Enforced strict provider-scoped sweep teardown and explicit cancellation before result publication, isolated native QA support/log paths, hardened atomic no-replace release packaging with source commit provenance, and verified update feed & atomic rollback swap safety.

## 0.4.4

- **Catalog & Protocol Honesty (macOS & Windows):** Separated Surfshark standard vs static IP clusters (fixing Luxembourg `lu-ste` and Stockholm `se-sto` false-static classification on Windows), stopped probing unsupported/UDP Surfshark protocols over TCP `443/1443` (recording honest `.skipped` results instead), preserved raw ExpressVPN CLI slugs in `connectIdentifier` with expanded ISO aliases, and prioritized live Windscribe CLI locations with US/Canada normalization.
- **Fail-Closed Vendor CLI Trust & Resilience (macOS):** Added `Security.framework` Developer ID Team ID + enclosing bundle and executable allowlist validation (`Contents/MacOS`, `Contents/Helpers`, `Contents/Resources/bin`), automatic relocation/update recovery, honest CLI blocked/incompatible/stale status banners, and selection preservation across catalog failures and relaunches.
- **Deterministic Cancellation, Parser Hardening & UI Polish:** Fixed `TunnelState.parse("Not connected")`, rejected CLI error/warning/timestamp prose in catalog and port parsers with `exitCode == 0` checks and `1...65535` port validation, unified skipped-route progress and baseline stop isolation, verified child process reaping on timeout/cancel, replaced clipped region filter scrolling with `FlowRow`, improved dark-mode disabled protocol contrast, replaced raw `"DAUSOS"` jargon in Simple Mode with plain instructions, and hardened `NSWindow` teardown (`isReleasedWhenClosed = false`).

## 0.4.3

- **10-Minute Lazy Mode (`Lazy 10m`):** One-click automatic worldwide sweep that chooses smart high-value servers and protocols on its own within a 600-second wall-clock cap and strictly excludes Israel (`IL` / Tel Aviv / Jerusalem), locked by permanent regression tests on both macOS and Windows.
- **Surfshark Dausos Protocol (macOS & Windows):** Added Surfshark's post-quantum `Dausos` protocol (`dausos`, probing the TLS 1.3 TCP port `443` control channel plus live ping/jitter without touching your active VPN).
- **Raycast/Apple-inspired Color-Coded UI & 1-Click Quick Start (macOS):** Balanced 3-up segmented client bar (`Surfshark` · `Windscribe` · `ExpressVPN`), inline color-coded protocol chips (`Dausos` mint sparkles, `WireGuard` sky bolt, `TCP` violet lock-shield, `UDP` warm-orange wind), quick region filters (`All`, `Nearby`, `Europe`, `US`, `Asia`), tinted toolbar actions, borderless typographic stats, and 1-click Quick Start cards replacing the empty results void.

## 0.4.2

- **Advanced opens on individual datacenters (macOS & Windows):** switching from Simple to Advanced now shows every server separately and keeps the exact one-server-per-city picks instead of dropping them. Manual City / Every datacenter toggles translate the selection (city→all members, datacenter→cities) rather than clearing it.
- **Real node names on datacenter rows (macOS):** the row subtitle now shows the actual machine hostname (e.g. `de-fra-st003.prod.surfshark.com`) instead of the literal word "node", with a full-label tooltip, hover feedback and 36pt hit height.
- **Responsive layout (macOS & Windows):** macOS adapts the control panel (300–354pt) and header below 1000pt (Guide becomes an icon capsule, window minimum 900×700); selection actions wrap with FlowRow and gain "First per country" / "Only picked" / "Clear picks". Windows adds a 1120px compact sidebar breakpoint.
- **Regression guards:** `docs/failures/006-route-sweep-advanced-list-and-responsive.md` and new `script/check_harness.py` invariants.

# Changelog

## 0.4.1

True 1-click in-app self-updater on both Windows and macOS (zero GitHub browser trip).

- **In-App Self-Update (Windows & macOS):** Clicking **Update Now** downloads the exact matching platform archive (`Windows-x64`, `Windows-arm64`, `universal`, or `arm64`), verifies its SHA-256 hash against `SHA256SUMS.txt`, atomically swaps the running binary with automatic rollback on failure, and relaunches RouteSweep cleanly without opening GitHub in a browser.

## 0.4.0

Windows release (`win-x64` & `win-arm64`), interactive spotlight guided tutorial on both macOS and Windows, quiet self-update checker, and full repository harness engineering.

- **RouteSweep for Windows (`windows/`):** Self-contained single-file `RouteSweep.exe` for Windows 10 and Windows 11 (`win-x64` and `win-arm64`) with zero external runtimes, pure loopback `TcpListener` server (zero `http.sys` ACL or Admin UAC prompts), locale-independent native .NET ICMP `Ping` (works on every Windows language), isolated Edge/Chrome/Brave App Mode window with default-browser fallback, single-instance wake-up, System Tray menu with custom RouteSweep `.ico`, Dark/Light toggle, `Ctrl+`/`Ctrl-` text zoom, and full support for Surfshark (Direct Check), Windscribe, and ExpressVPN.
- **Interactive Spotlight & Curved-Arrow Guided Tutorial (macOS & Windows):** First-launch 5-step visual walkthrough highlighting each live control with a glowing jewel-teal spotlight cutout, a curved dashed arrow, and a Liquid Glass speech-bubble Guide Bot callout — replayable anytime via the **Guide** pill in the header.
- **Quiet Self-Updater & More Apps by Morad:** Background GitHub release check on launch with a plain-English "Update Available" pop-up (`Update Now` / `Later`), plus a subtle "More Apps" drawer/popover.
- **Harness Engineering & Permanent Regression Tests:** Added `AGENTS.md`, `docs/failures/001–004`, portable `script/check_harness.py` drift checker, 18 automated `RouteSweep.Core.Tests` regression tests, and GitHub Actions `windows-latest` CI & release asset automation.

## 0.3.0

Update-resilient multi-VPN discovery, active-VPN protection guard, and Hovering Two-Sheet Liquid Glass shell on macOS.

- Added `VPNClientLocator` (LaunchServices + bundle traversal + app version readout) and fixed Windscribe `2.25.8` CLI schema rename (`Login:` / `Connection:` / `IP:`).
- Hardened ExpressVPN `14.3.1+` status parsing and Surfshark `clusters.json` discovery.
- Added concurrent 3-client live detection strip and Active-VPN protection confirmation dialog.
- Upgraded macOS shell to Hovering Two-Sheet Liquid Glass (`28pt` separated sheets, zero grey titlebar strip, preserved native Full Screen).

## 0.2.0

Non-hanging Surfshark direct cluster probing, instant subprocess cancellation, and Liquid Glass UI overhaul on macOS.

- Added `SurfsharkProvider` (`managesSystemTunnel = false`, IPv4 DNS + non-blocking POSIX TCP `1443`/`443` + ICMP ping) so Surfshark sweeps never disconnect or disturb an active VPN.
- Hardened `ProcessRunner` with thread-safe `ProcessBox` cancellation and bounded pipe draining.

## 0.1.0

First build. Sweeps Windscribe and ExpressVPN routes and ranks them on macOS.

- Sweeps server × protocol × port for Windscribe, server × protocol for ExpressVPN.
- Measures connect time, ping, jitter, packet loss, and a real TLS HTTP fetch through the tunnel.
- Verdicts: Excellent, Good, Usable, Poor, Failed. A failed fetch is always a failure.
- Sortable results table, detail bar, CSV export, and Markdown log support.
