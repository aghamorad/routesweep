# Windows: recording and repainting old results on every status update

## Summary

A large run could keep doing increasingly expensive work between measurements. The app retained all results correctly, but repeatedly searched their formatted IDs, serialized the whole history, rebuilt setup controls and replaced whole result lists. A delayed status request could also overlap the next one.

## Root Cause

Recording a new ID scanned the previous rows and rebuilt both target ID strings for every comparison. Accounting rescanned on each snapshot. A 450 ms interval sent an unqualified request and rerendered both catalog panels, protocols and results even if only an activity label changed.

## Detection & Prevention

* Index results by stable ID, count changed outcomes as they are recorded and release the old backing collections on Clear/new run. A normal snapshot and CSV still contain every row.
* A poll identifies its result generation and prefix length. Send only the suffix. Resets, out-of-range cursors and same-length replacements force a complete resynchronization.
* Poll only while running/stopping, not from an idle timer. Schedule the next poll after the response. A stale response must not overwrite a newer generation. Rebuild setup controls only on actual setup changes. Preserve existing DOM rows on appends; sort ties, winner, selection and the final idle state must match a fresh render.
* Run the offline regression suite and `node --test script/test_windows_planner.mjs`. For real DOM parity, provide `PLAYWRIGHT_MODULE` (local playwright) and `CHROMIUM_PATH` (Chrome executable) to `node script/test_windows_result_dom.cjs`. It uses a fresh offline profile, an intercepted in-memory document and no service/provider.
* To repeat the allocation/payload measurements: `dotnet restore Tests/WindowsLean --configfile Tests/WindowsLean/NuGet.Config`, then `dotnet run --project Tests/WindowsLean -c Release --no-restore`. To measure a frozen worktree, pass the same absolute `-p:RouteSweepCore=/…/windows/RouteSweep.Core/RouteSweep.Core.csproj` on both commands. For the isolated JS replay use `node Tests/WindowsLean/renderer.mjs /…/wwwroot/index.html`. Use a warm run; compare identical counts, not arbitrary timing thresholds.

## Evidence

Apple-silicon macOS, .NET 8 Release; 1,200 synthetic records, followed by 20 status polls without new results, versus frozen source `ae0e68a`. In a warmed iteration: recording allocated 174,617,056 vs 280,632 bytes on the measured thread. Aggregate status JSON was 22,376,540 vs 9,180 bytes. A Node VM test counted 80 vs zero markup replacements (including catalog panels), with all 1,200 table rows retained. An isolated headless Chrome run independently verified unchanged row and sort-control identities. Fresh real DOM vs incremental DOM were compared in both modes with new best, ties, failed fastest ping, null ping, row selection and completion. No routes, locations or results capped. These results do not measure app RSS, GUI responsiveness on a real Windows PC, memory pressure, thermal throttling or network throughput.
