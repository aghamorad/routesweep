# RouteSweep: find the VPN route that survives

I live in Iran, and the hard part of a VPN here is not picking a country. It is
that the same server behaves completely differently depending on which protocol
and which port you reach it on. A node that hangs forever on WireGuard will
often connect in two seconds on OpenVPN over TCP 443, and there is no way to
know which is which except by trying them.

Doing that by hand means opening the client, picking a country, picking a
protocol, waiting for the timeout, pinging something, disconnecting, and
starting over — for every combination. It is an hour of clicking to answer a
question that a script should answer in five minutes.

RouteSweep is that script with a window on it. It takes a provider, a set of
servers, a set of protocols and ports, and then works through every
combination, measuring how long the tunnel took to come up, what the round-trip
time is through it, whether packets are getting dropped, and — the one that
matters most — whether traffic actually flows once the tunnel is nominally up.
Then it ranks them and tells you the exact route name to hand the client.

That last measurement is the reason this exists. A route can complete a
handshake, answer a ping, and still carry nothing, because the tunnel is up but
the traffic inside it is being filtered. Measuring connect time and ping alone
gives you a confident wrong answer. RouteSweep opens a real HTTP request
through the tunnel and checks that data came back.

## What it measures

| Column | What it means |
| --- | --- |
| Connect | Seconds from asking for the tunnel to the client reporting it up. |
| Ping | Round-trip time to a host through the tunnel, averaged over several packets. |
| Jitter | How much that round-trip time varies. High jitter predicts a bad call. |
| Loss | Share of probe packets that never came back. |
| Fetch | Seconds for a real HTTP request through the tunnel. Empty means it failed. |
| Exit | The IP and country traffic actually left from, as the far end saw it. |
| Verdict | Excellent / Good / Usable / Poor / Failed, from the numbers above. |

A failed fetch is a failure regardless of how good the other numbers look, and
it is reported as such.

## Providers

| Provider | Status | Notes |
| --- | --- | --- |
| Windscribe | Supported | The only one of the three with a port axis. Sweeps server × protocol × port. |
| ExpressVPN | Supported | Sweeps server × protocol. ExpressVPN exposes no port choice. |
| Surfshark | Not yet | Surfshark ships no macOS CLI; `surfshark-vpn` is Linux-only. |

Adding a third is one type conforming to `VPNProvider` plus one line in the
registry — the sweep engine, the UI and the CSV export do not change.

## Before you run it

RouteSweep drives the provider's own command-line client. It does not implement
a VPN itself and it holds no credentials.

- **Windscribe** — expects `windscribe-cli` from the Windscribe app, and a
  logged-in account. The server list ships inside the app, because
  `windscribe-cli locations` returns an empty payload on macOS.
- **ExpressVPN** — expects `expressvpnctl`. It refuses to work unless the
  ExpressVPN app is running or background mode has been switched on. RouteSweep
  will tell you this rather than switching it on for you: background mode
  changes the daemon's behaviour persistently, so it stays your decision.

## Building

Needs Xcode in `/Applications`. No package manager, no project file — a plain
`swiftc` build, so there is nothing to resolve and nothing to check in.

```bash
script/build.sh
```

That compiles for this Mac and leaves a runnable `RouteSweep.app` in
`.build/dev/`. Add `--no-run` to build without launching.

```bash
script/package_release.sh
```

That builds universal (arm64 + x86_64), ad-hoc signs, and writes zipped bundles
into `Distribution/`. It refuses to overwrite an existing build.

## Layout

```
RouteSweep/
  Sources/
    Models.swift            the data vocabulary: locations, targets, results, verdicts
    AppState.swift          what the window is currently set to
    Theme.swift             colours and metrics
    Core/                   process running, probes, the sweep loop, CSV history
    Providers/              one file per provider, behind one protocol
    UI/                     the config column, the results table, shared bits
  Resources/                the icon and the shipped server list
script/                     build, package, typecheck, icon generation
```

## Credit

Made by Morad. MIT licensed.
