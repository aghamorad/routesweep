# 005 — TunnelState "Disconnecting" Substring Collision

## Summary

`TunnelState.parse("Disconnecting")` (macOS) and `TunnelStateParser.Parse("Disconnecting")` (Windows) returned `Connecting` instead of `Disconnecting`.

## Root Cause

The word `"disconnecting"` contains `"connecting"` as a substring. Because the parser checked `contains("connecting")` before checking `contains("disconnecting")`, any CLI reporting `"Disconnecting"` was misclassified as `"Connecting"`.

## Detection & Prevention

- Both `RouteSweep/Sources/Models.swift` and `windows/RouteSweep.Core/Models.cs` now check `disconnecting` first, then `disconnect`, then `connecting`/`reconnect`, then `connected`.
- Permanent regression test: `TestTunnelStateParsing` in `windows/RouteSweep.Core.Tests/Program.cs` explicitly asserts `"Disconnecting" -> TunnelState.Disconnecting`.

## Evidence

- Caught by `RouteSweep.Core.Tests` on first execution (`Passed: 17, Failed: 1` → fixed → `Passed: 18, Failed: 0`).
- Fixed in `RouteSweep/Sources/Models.swift` and `windows/RouteSweep.Core/Models.cs`.
