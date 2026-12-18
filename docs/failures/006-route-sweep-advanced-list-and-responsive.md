# Route Sweep: Advanced hid datacenters, rows lost node names, layout squeezed

## Summary

Route Sweep is the tool Morad relies on to pick a VPN server that actually
carries traffic. In Advanced mode it showed one row per city, and a city's
individual servers were hard to reach or indistinguishable (the macOS row
subtitle literally read "Country · node" for every datacenter). Resizing the
window squeezed header buttons and clipped the results text instead of
adapting. In Housekeeper the same list could collapse to zero height at the
app's own minimum window size.

## Root Cause

1. Advanced kept the Simple preset's `.city` granularity, so the list never
   showed datacenters until the tiny `One per city / Every datacenter` switch
   was found. `granularity` changes also cleared the selection, losing picks.
2. macOS `LocationRowView.subtitle` printed the word "node" instead of
   `row.representative.node`, so every server in a city looked identical.
3. Fixed panel widths (`Theme.panelWidth = 354`, `minWidth: 1020`) and fixed
   HStack button rows gave text no room to adapt; Housekeeper's nested list
   ScrollView collapsed to 0pt height.
4. The Windows web shell only had a breakpoint at 880px and did not switch
   Advanced to individual datacenters when the mode changed.

## Detection & Prevention

- macOS + Windows now call `enterAdvancedMode()` when Advanced opens: switch
  to datacenter granularity and keep exactly one representative per picked
  city (no silent expansion, no lost picks).
- Manual granularity toggles translate the selection (city→all members,
  datacenter→cities) instead of clearing it.
- macOS `LocationRowView` shows the real node name and a full-label help
  tooltip; rows have hover feedback and 36pt hit height.
- macOS uses a `GeometryReader` (panel 300–354pt, compact header below
  1000pt, window min 900×700) and FlowRow for action chips; Windows adds a
  1120px breakpoint and smaller capsule padding.
- `script/check_harness.py` asserts the policy, node subtitle, FlowRow
  actions, responsive header, and Windows transition.
- Windows `RouteSweep.Core.Tests` still covers the core model/sweep safety;
  macOS typecheck treats warnings as errors.

## Evidence

- `RouteSweep/Sources/AppState.swift` (`RouteSelectionPolicy`, `enterAdvancedMode`)
- `RouteSweep/Sources/UI/ConfigPanel.swift`, `Components.swift`, `ContentView.swift`
- `windows/RouteSweep.Windows/wwwroot/index.html` (`enterAdvancedMode`, `setGranularity`, `@media (max-width: 1120px)`)
- Rebuilt universal macOS app and re-checked rendered windows at 1020×740
  and 900×700.
