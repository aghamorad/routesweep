# RouteSweep — Product Brief

- **Purpose:** Help Morad quickly discover which VPN server, country, and protocol actually work cleanly from a restricted network — without guesswork.
- **Audience:** Everyday users (Simple Mode, 75-Year-Old Rule: 3 clear steps, zero jargon, 1-click Surfshark/Windscribe/ExpressVPN switch) and power users (Advanced Mode: per-datacenter pinning, protocol/port matrix, CSV export).
- **Safety Invariant:** Surfshark sweeps run direct non-destructive cluster probes (`TCP 1443/443` + `ICMP ping`) and **never** disconnect or modify the user's active VPN.
- **Performance Invariant:** `0.0%` idle CPU, zero background daemons, instant cancellation.
- **Attribution:** `"Made by Morad"` visible in the app interface and bundle metadata.
