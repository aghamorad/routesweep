# 003 — Surfshark Tunnel Teardown & Subprocess Pipe Deadlock

## Summary

Early Surfshark implementations that drove macOS `scutil --nc` or waited synchronously on child processes risked hanging indefinitely when child stdout exceeded the 64 KB pipe buffer or disconnecting the user's active VPN tunnel.

## Root Cause

Surfshark ships no CLI for switching server hostnames on macOS/Windows; driving OS VPN controls blindly tears down the active tunnel, and blocking on `waitUntilExit()` before draining pipes deadlocks on verbose output.

## Detection & Prevention

- `SurfsharkProvider` strictly enforces `managesSystemTunnel == false` / `ManagesSystemTunnel => false` and probes cluster hostnames directly via IPv4 DNS + non-blocking TCP `1443`/`443` + ICMP ping.
- Both `ProcessRunner.swift` and `ProcessRunner.cs` read stdout/stderr concurrently with bounded drain timeouts and kill the entire process tree on cancellation.
- Permanent regression tests: `TestSurfsharkSafetyInvariant` and `TestSweepEngineCancellation` in `windows/RouteSweep.Core.Tests/Program.cs`, plus static invariant check in `script/check_harness.py`.

## Evidence

- `RouteSweep/Sources/Providers/SurfsharkProvider.swift`, `windows/RouteSweep.Core/SurfsharkProvider.cs`, `windows/RouteSweep.Core/ProcessRunner.cs`, `script/check_harness.py`.
