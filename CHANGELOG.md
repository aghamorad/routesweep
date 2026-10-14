# Changelog

## 0.1.0

First build. Sweeps Windscribe and ExpressVPN routes and ranks them.

- Sweeps server × protocol × port for Windscribe, server × protocol for
  ExpressVPN. Ports are hidden for providers that do not offer them rather than
  shown and ignored.
- Measures connect time, ping, jitter, packet loss, and — the one that catches
  the rest — whether a real HTTP request through the tunnel actually returns
  data. Records the exit IP and country the far end saw.
- Verdicts from the measurements: Excellent, Good, Usable, Poor, Failed. A
  failed fetch is a failure no matter how good the latency looked.
- Sortable results table, a detail bar naming the exact route to hand the
  client, and CSV export to `~/Library/Application Support/RouteSweep`.
- Windscribe server list ships in the bundle, because `windscribe-cli
  locations` returns an empty payload on macOS.
- ExpressVPN background mode is surfaced as an advisory and never switched on
  automatically, since it changes daemon behaviour persistently.

### Not yet

- Surfshark, which publishes no macOS CLI.
