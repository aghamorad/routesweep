# RouteSweep — Agent Instructions & Harness Rules

See `HANDOFF.md` for current session state and `docs/PRODUCT.md` / `docs/DESIGN.md` for product and UI contracts.

## Architecture & Ownership

- **macOS App (`RouteSweep/Sources/`):** Native Swift 6 / SwiftUI app compiled via `script/build.sh` and `script/package_release.sh` (universal `arm64` + `x86_64`, macOS 13–26+ Hovering Two-Sheet Liquid Glass).
- **Windows App (`windows/`):** Self-contained .NET 8 single-file desktop app (`RouteSweep.Core` pure `net8.0` library, `RouteSweep.Windows` WinForms tray + pure loopback `TcpListener` HTTP/1.1 host + isolated Edge/Chrome App Mode UI in `wwwroot/index.html`, `RouteSweep.Core.Tests` zero-NuGet regression suite).
- **Shared Bundled Data (`Resources/`):** `surfshark_clusters.json`, `locations.json`, `Icon.icns`, `Icon.ico`. Both macOS and Windows embed the exact same server lists — never fork them.

## Mandatory Safety & Quality Invariants

1. **Never disconnect or alter the user's active VPN during Surfshark checks or automated testing.** `SurfsharkProvider` must always keep `managesSystemTunnel == false` / `ManagesSystemTunnel => false`.
2. **Never use `HttpListener` or `ping.exe` stdout parsing on Windows.** Use `LoopbackHttpServer` (`TcpListener` on `127.0.0.1` — zero UAC/ACL risk) and `System.Net.NetworkInformation.Ping` (locale-independent across all Windows OS languages).
3. **Never use `Assembly.Location` in .NET single-file code.** Use `Environment.ProcessPath` or `AppContext.BaseDirectory`.
4. **IPv4 only (no IPv6 probes).**
5. **Attribution & Privacy:** Keep `"Made by Morad"` visible in both macOS and Windows UIs. Keep `"More Apps by Morad"` strictly limited to public repos (never link `RANT`).
6. **Zero idle drain:** No polling timers or background daemons while idle.

6. **Advanced mode shows datacenters.** Opening Advanced must select `.datacenter` granularity and keep one representative per picked city (`RouteSelectionPolicy`); never clear or silently expand picks. Datacenter rows must show the real node name. Never nest the location list in a collapsing inner scroll view, and never let header buttons clip their labels — adapt to icon-only capsules (see `docs/failures/006-route-sweep-advanced-list-and-responsive.md`).

## Verification Commands (Run Before Finishing)

```bash
# 1. Cross-platform harness & drift check (versions, resources, invariants, failure memory)
python3 script/check_harness.py

# 2. Anti-slop UI scan (must report 0 BAN, 0 WARN)
python3 "$HOME/Skills/anti-slop-design/scripts/scan_ui_slop.py" windows/RouteSweep.Windows/wwwroot/index.html
python3 "$HOME/Skills/anti-slop-design/scripts/scan_ui_slop.py" RouteSweep/Sources

# 3. macOS Swift type-check & release packaging
bash script/typecheck.sh
bash script/test.sh  # isolated synthetic suite; real vendor signature checks held
bash script/test_app_path_isolation.sh
bash script/test_lean_plan.sh
bash script/test_native_shell_idle.sh
bash script/test_native_result_perf.sh . proof 384 1 0.25
# Default package output must be a NEW Distribution/ directory.
bash script/package_release.sh

# 4. Windows Core regression tests & builds (runs locally if dotnet 8 is installed, and in CI on windows-latest)
dotnet run --project windows/RouteSweep.Core.Tests/RouteSweep.Core.Tests.csproj -c Release
dotnet publish windows/RouteSweep.Windows/RouteSweep.Windows.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true
```

## Recording New Failures

Any user-visible or recurring bug must be recorded under `docs/failures/NNN-short-slug.md` with `## Summary`, `## Root Cause`, `## Detection & Prevention`, and `## Evidence`, plus a corresponding regression test or `script/check_harness.py` rule.

## Native runtime isolation

For the performance pass, `ROUTESWEEP_QA_ROOT` must be a new existing `/private/tmp/routesweep-qa-*` directory. The offline runner provides both fresh preferences/home and explicit support/log backing; real vendor signature checks are outside the default synthetic gate. Do not mount ordinary installed VPN apps or use real endpoint probes for tests. `test_native_shell_idle.sh` uses fake providers for every vendor and no activation, not the actual packaged device. The result benchmark compares the same fixture, including scrolling the entire result list; small first viewport is not worst-case memory. Keep the whole ordered result set while rendering lazily, and separate process CPU, physical footprint, allocations and wire bytes.
