# Route Sweep: catalog identity, refresh ordering and scoped cancellation

## Summary

Counting a cached location, seeing a signed command-line tool, and having a uniquely addressable, usable route are three different things. Eight deterministic tests now exercise that distinction and what happens when the user stops a sweep during a vendor command.

## Root Cause

- Cache enrichment and city grouping did not consistently preserve country identity. Vendor commands are sometimes addressed by name alone, so even distinct inventory rows need not be independently selectable.
- A failed capability refresh could overwrite persisted selections, and a slower refresh could overwrite the visible status from a newer one. A signed executable and a canned table were treated as live proof of protocol/port support; prose in help output could become protocol identifiers.
- Cancellation could occur before the run's first actor turn, or while a vendor command was still pending. Checking only at the end of teardown failed to detect a connection created after the stop returned. An unsuccessful disconnect could be reported as a successful cancellation.

## Detection & Prevention

| Case | Failed before | Required outcome |
|---|---|---|
| 1 | Two same-named locations in different countries collapsed to one record. | Keep independent country/city/node identities and correct cached attributes. |
| 2 | Offline refresh replaced a saved second protocol and port 8443 with the first protocol and 443. | Leave saved choices intact until a usable catalog is available. |
| 3 | Immediate stop still polled the provider and revived run activity. | An unstarted cancelled task must not contact the provider or change idle state. |
| 4 | An older refresh overwrote the new provider status. | Only the latest refresh can publish status and catalog changes. |
| 5 | The plan scheduled an ambiguous vendor command after a region filter hid its twin. | Check ambiguity against the entire catalog, omit unsendable targets, and report it. |
| 6 | A signed CLI with failing port probes claimed all fixed protocols; help prose became new protocols. | Schedule only positively verified capabilities, preserve honest unavailable entries. |
| 7 | A delayed connect settled after stop, leaving the synthetic tunnel connected. | Retire the pending command before final provider-specific disconnect; verify resulting state. |
| 8 | Sticky synthetic connections were reported as cancelled. | Report disconnect failure, never silently modify other tunnels; manual recovery remains separate. |

Normal quit follows the active engine's provider-scoped cleanup. Tunnel ownership is per process; this does not serialize different installed programs. Direct-endpoint tests do not acquire a managed tunnel lease.

## Evidence

Permanent synthetic fixtures: `Tests/RouteSweepTests.swift`, tests named “Portfolio 1” through “Portfolio 8”. Each failed against the pre-fix behavior and passed after the repair in both macOS copies. Fake providers, test defaults and a suspended connect reproduce the ordering deterministically. The tests do not sign in, reset network services, or connect a VPN. Run `ROUTES_QA_SYNTHETIC_ONLY=1 bash script/test.sh` for just these eight cases.

**Not verified here:** Native quit dialog behavior in a packaged app; real provider apps and subscriptions; Windows parity; simultaneous use of both applications against one system VPN. A catalog of advertised locations is not a promise that each account can connect to each location.
