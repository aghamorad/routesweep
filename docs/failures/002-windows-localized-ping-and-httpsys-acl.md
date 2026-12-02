# 002 — Windows Localized ping.exe Output, http.sys ACLs & Single-File Assembly.Location

## Summary

Windows utilities ported naively from Unix/macOS commonly fail on real users' PCs across different Windows 10/11 editions and languages:
1. Parsing `ping.exe` stdout fails on Persian, German, Russian, French, or Turkish Windows locales where `Average` / `Lost` text is translated.
2. `System.Net.HttpListener` can throw `Access is denied` (error 5) on hardened or non-admin Windows machines due to `http.sys` URL ACL restrictions.
3. `Assembly.GetExecutingAssembly().Location` returns an empty string in `.NET 8` `PublishSingleFile=true` builds.

## Root Cause

Relying on English CLI stdout regexes, kernel-level `http.sys` registrations, and unpacked assembly paths that do not hold across heterogeneous Windows PCs.

## Detection & Prevention

- `windows/RouteSweep.Core/Probes.cs` uses native `System.Net.NetworkInformation.Ping` (`IcmpSendEcho`) for locale-independent RTT, jitter, and packet loss.
- `windows/RouteSweep.Windows/LoopbackHttpServer.cs` binds a pure `TcpListener(IPAddress.Loopback, 0)` HTTP/1.1 server — zero `http.sys`, zero UAC, zero Firewall prompts.
- `windows/RouteSweep.Windows/Program.cs` uses `Environment.ProcessPath` instead of `Assembly.Location`.
- Automated static drift check in `script/check_harness.py` fails CI if `HttpListener`, `ping.exe`, or `Assembly.Location` re-enters `windows/`.

## Evidence

- `windows/RouteSweep.Core/Probes.cs`, `windows/RouteSweep.Windows/LoopbackHttpServer.cs`, `script/check_harness.py`, and `TestPingSampleMath` in `windows/RouteSweep.Core.Tests/Program.cs`.
