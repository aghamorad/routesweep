# Windows: catalog fidelity, plan counts, refresh ordering and shutdown

## Summary

A Windows screen could offer the wrong city, mark unverified ports as live, or show an older provider's server list under the newly selected provider. A stop could report success even when the vendor remained connected.

## Root Cause

1. Windscribe CLI metadata was matched by city and node without checking the country. The Windows planner treated a unique row ID as proof that the vendor command was unique.
2. CLI presence was treated as a successful probe for every default protocol. Even “protocol options are not available” was parsed as a list of working protocols.
3. The web view computed its count independently without excluding unavailable protocols or conflicting vendor commands. Overlapping provider requests had no ordering guard, and a failed refresh ran the simple default selection logic on an empty list.
4. The engine ignored unsuccessful disconnect verification in several paths. Native shutdown asked the engine to stop but did not wait for vendor cleanup.
5. The old “embedded” tests called the general catalog loader, which can read the user's cache or invoke the installed CLI instead of inspecting the packaged assets.

## Detection & Prevention

- Use the country (or fallback country label), city, and node when matching records. Test ambiguous CLI commands against all locations, not just selected ones. Keep catalog rows visible but skip commands that cannot select the advertised location unambiguously.
- Only a successful, valid, per-protocol port result makes a Windscribe protocol usable. Known but unconfirmed choices are explicit; error prose and unknown unverified protocols are never scheduled. The view and planner both filter capabilities and duplicate commands when calculating runnable targets.
- Ignore stale refreshes after a newer request, invalidate confirmation after a provider change, and preserve choices if a refresh brings back no usable route.
- Wait for in-flight work before issuing the final provider-specific disconnect. Verify the resulting state, stop the plan and surface uncertainty instead of reporting success. On quit, wait for the engine before the process disappears.
- Read bundled test resources directly from the compiled assembly. Tests must not query an installed VPN client just to assert that a file is packaged.

## Evidence

Four Windows Core fixtures failed before the repair: two same-named locations collapsed to one; an ambiguous command was scheduled; help prose and canned ports appeared live; and a mock tunnel remained connected after a reported successful stop. All four passed after repair. Three headless tests execute the shipped UI logic with mocked host/browser functions: group/port/route-count parity, a late provider response, and an empty capability refresh. They likewise failed against the original view and passed against the fixed one.

Run the .NET 8 Core suite and `node --test script/test_windows_planner.mjs` from the repository root. The full Core suite was run on macOS with IP networking and new child processes blocked, using an isolated home and the cached SDK. The Windows x64 desktop project also cross-compiled. **Not verified by these checks:** actual Windows UI input, installer/upgrade behavior, live vendor connectivity or real account entitlements. Do not equate cross-compilation with a Windows device test.
