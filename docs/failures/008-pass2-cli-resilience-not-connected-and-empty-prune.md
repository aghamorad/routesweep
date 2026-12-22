# Failure 008: Windows `"Not connected"` Substring Collision, Empty-Catalog Selection Wipe, and Weak Lifecycle/PID Gates

## Summary
During Pass 2 cross-platform fixture verification (`Tests/Fixtures/parity_fixture_v1.json`) and relaunch persistence testing:
1. Windows `TunnelStateParser.Parse("Not connected")` returned `TunnelState.Connected` because `"not connected"` contains `"connected"`, and the parser checked `"disconnect"` before `"connected"` without checking `"not connected"`.
2. `pruneSelectionKeys()` pruned `selectedKeys` against `rowsForSelection` even when `locations.isEmpty` (before initial catalog load on relaunch), wiping persisted selections if mode/granularity changed before `refreshAll()`.
3. Earlier test suites checked cancellation after 120 ms without testing natural completion of a delayed last target, and checked only `CancellationError` on `ProcessRunner` without capturing the spawned child PID and proving OS-level process death (`kill(pid, 0) == -1 && errno == ESRCH` + `ps -p`).

## Root Cause
- String containment checks (`s.Contains("connected")`) are vulnerable to negated phrases (`"not connected"`) unless explicit negation precedes the affirmative match.
- Selection pruning treated an unloaded catalog (`locations.isEmpty`) the same as a loaded catalog with removed servers.
- Persisted vendor CLI paths were not validated against trusted application roots, bundle identifiers, symlink escapes, or world-writable permissions before use.
- Tests lacked a single versioned cross-app/cross-platform fixture, positive natural-completion assertions, and OS-level child PID reap verification.

## Detection & Prevention
- Added `if (s.Contains("not connected") || s.Contains("disconnect")) return TunnelState.Disconnected;` in `windows/RouteSweep.Core/Models.cs` and guarded `pruneSelectionKeys()` with `guard !locations.isEmpty else { return }` in `AppState.swift`.
- Added fail-closed `VPNClientLocator.validateOfficialCLIPath(...)` and `resolveValidatedCLI(...)` with explicit `CLIResolutionState` (`.verified`, `.recoveredAfterMove`, `.stale`, `.missing`, `.incompatible`, `.untrustedPathRejected`) and explicit `CatalogLoadState` (`.loaded`, `.degradedFallback`, `.failed`) so catalog failure never mimics a 0-server success.
- Shared byte-identical `Tests/Fixtures/parity_fixture_v1.json` across RouteSweep macOS (`RS-15`..`RS-17`), Housekeeper macOS (`HK-13`..`HK-15`), and Windows `RouteSweep.Core.Tests` (`29/29`), plus `RS-05` delayed-last normal completion (`Completed` once), `RS-09` real `/bin/sleep` PID capture + `isProcessAlive == false` (`ESRCH`) + `/bin/ps -p`, and isolated packaged-app `--acceptance-fixture` verification (`primary` + real process `relaunch`).
