# 001 — Windscribe CLI Schema Rename & JSON Log Prefix

## Summary

Windscribe `2.25.8` renamed its CLI status output keys from `Login state:` / `Connect state:` to `Login:` / `Connection:` / `IP:` and prepends per-line JSON log records to stdout. Earlier versions of RouteSweep misread logged-in Windscribe clients as signed out and failed to detect active tunnels.

## Root Cause

Exact string matching against a single Windscribe CLI schema (`login state`, `connect state`) broke silently on a vendor client update.

## Detection & Prevention

- `CLIOutput.stripLogLines` / `CliOutput.StripLogLines` removes leading JSON log records while preserving pure JSON payloads.
- `WindscribeProvider` checks multiple schema aliases (`login`, `login state`, `account`, `auth`; `connection`, `connect state`, `status`, `state`; `ip`, `public ip`, `vpn ip`, `external ip`) and falls back from `connect -n` to `connect` when flags differ.
- Permanent regression test: `TestWindscribe2258SchemaRegression` and `TestWindscribeLegacyAndJsonLogs` in `windows/RouteSweep.Core.Tests/Program.cs`.

## Evidence

- Fixed in commit `f5094ad` (macOS) and ported with regression tests in `windows/RouteSweep.Core/WindscribeProvider.cs` and `windows/RouteSweep.Core.Tests/Program.cs`.
