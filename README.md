![RouteSweep — Find a VPN route that works.](docs/routesweep-banner.png)

# RouteSweep: find the VPN route that survives

Available for **macOS** (Apple Silicon & Intel) and **Windows 10 / 11** (`x64` & `ARM64`).

I live in Iran, and the hard part of a VPN here is not picking a country. It is
that the same server behaves completely differently depending on which protocol
and which port you reach it on. A node that hangs forever on WireGuard will
often connect in two seconds on OpenVPN over TCP 443, and there is no way to
know which is which except by trying them.

RouteSweep automates that test in a calm, accessible desktop app with a **Simple**
mode (3 clear steps + interactive spotlight walkthrough on first launch) and an
**Advanced** mode (per-datacenter pinning, protocol/port matrix, sortable table,
CSV export, and optional Markdown log).

## Providers

| Provider | macOS & Windows Status | How RouteSweep Tests It |
| --- | --- | --- |
| **Surfshark** | Supported (Default) | Direct non-destructive cluster probe (IPv4 DNS + TCP `1443`/`443` + ICMP ping across 178 clusters). Works even without Surfshark installed and **never** disconnects your active VPN. |
| **Windscribe** | Supported | Drives `windscribe-cli` / `windscribe-cli.exe` across server × protocol × port (including TCP 443, Stealth, WStunnel, WireGuard, UDP, IKEv2). |
| **ExpressVPN** | Supported | Drives `expressvpnctl` / `expressvpnctl.exe` across server × protocol (Lightway UDP/TCP, OpenVPN UDP/TCP, WireGuard). |

## What it measures

| Column | What it means |
| --- | --- |
| Connect | Seconds from issuing connect (or TCP handshake for direct probes) to readiness. |
| Ping | Round-trip time in milliseconds, averaged over several packets. |
| Jitter | How much round-trip time varies. High jitter predicts choppy calls. |
| Loss | Share of probe packets that never came back. |
| Fetch | Seconds for a real TLS HTTP request through the tunnel. Empty means it failed. |
| Exit | The IP and country traffic actually left from, as seen by the far end. |
| Verdict | `Excellent` / `Good` / `Usable` / `Poor` / `Failed` from the numbers above. |

A failed fetch is always a `Failed` verdict regardless of how fast the ping looked.

## Download & Run (Windows 10 / 11 — No Setup Needed)

1. Download **`RouteSweep-0.4.0-Windows-x64.zip`** (standard Intel/AMD PCs) or **`RouteSweep-0.4.0-Windows-arm64.zip`** (ARM64 Windows PCs) from [GitHub Releases](https://github.com/aghamorad/routesweep/releases/latest).
2. Right-click the zip → **Extract All**.
3. Double-click **`RouteSweep.exe`**. No `.NET` runtime, Python, or installer required.
4. Follow the quick 30-second interactive **Guide** (with highlighted controls and arrows) — replayable anytime from the **Guide** button in the top bar.

## Building & Testing

### macOS

```bash
bash script/typecheck.sh
bash script/build.sh --no-run
bash script/package_release.sh # builds into a NEW Distribution/ (no install or replacement)
```

### Windows (.NET 8)

```powershell
dotnet run --project windows/RouteSweep.Core.Tests/RouteSweep.Core.Tests.csproj -c Release
dotnet publish windows/RouteSweep.Windows/RouteSweep.Windows.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o dist/RouteSweep-Windows-x64
```

### Harness & Drift Checks (macOS / Windows / Linux)

```bash
python3 script/check_harness.py
```

## Layout

```text
RouteSweep/
  RouteSweep/Sources/       macOS native SwiftUI app (Models, Theme, Core, Providers, UI)
  windows/
    RouteSweep.Core/        .NET 8 cross-platform engine, providers, probes, logs & updater
    RouteSweep.Windows/     Windows 10/11 desktop host (Tray + Loopback TCP server + Liquid Glass UI)
    RouteSweep.Core.Tests/  Permanent regression test suite (18 assertions)
  Resources/                Shared Surfshark & Windscribe server lists + macOS .icns & Windows .ico
  docs/                     PRODUCT.md, DESIGN.md, failures/, harness/
  script/                   Build, package, typecheck, and harness drift checks
```

## Credit

Made by Morad. MIT licensed.
