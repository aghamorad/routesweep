# RouteSweep — Product Brief

- **Purpose:** Help Morad and his friends quickly discover which VPN server, country, protocol, and port actually carry real traffic from a restricted network — without guesswork.
- **Platforms:** Native macOS (`RouteSweep.app`, universal `arm64` + `x86_64`) and self-contained Windows 10/11 (`RouteSweep.exe`, `win-x64` & `win-arm64`, zero external dependencies).
- **Audience:** Everyday users (Simple Mode, 75-Year-Old Rule: 3 clear steps, zero jargon, 1-click Surfshark/Windscribe/ExpressVPN switch, first-launch interactive spotlight & curved-arrow guided tutorial, `A-`/`A`/`A+` text zoom, Dark/Light mode) and power users (Advanced Mode: per-datacenter pinning, protocol/port matrix, sortable table, CSV export, Markdown log).
- **Safety Invariant:** Surfshark sweeps run direct non-destructive cluster probes (IPv4 DNS + TCP `1443`/`443` + native ICMP ping) and **never** disconnect or modify the user's active VPN. Live tunnel sweeps (Windscribe/ExpressVPN) detect any active VPN first and ask explicit confirmation.
- **Performance Invariant:** `0.0%` idle CPU, zero background daemons, instant process-tree cancellation.
- **Attribution & Updates:** `"Made by Morad"` visible in the app interface and metadata, quiet background self-update check with plain-English pop-up, and subtle `"More Apps by Morad"` links (public apps only).
