# RouteSweep — Design System

- **Aesthetic Direction:** Hovering Two-Sheet Liquid Glass ("Golden Gate") utility — calm obsidian-glass dark ground (`#0D1017` / `#131418`), clean alabaster light ground (`#E5EBF3` / `#F4F5F8`), subtle teal/cobalt atmospheric depth, and two separated floating `26–28px/pt` continuous rounded frosted glass sheets separated by a `14px/pt` open gap.
- **Accent Palette:** Jewel teal-emerald (`#1FB8A3`) paired with cobalt blue (`#2975DB`) for primary actions and identity; crisp semantic verdict hues (`Excellent` emerald, `Good` sky, `Usable` amber, `Poor` orange, `Failed` ruby).
- **Geometry:** Floating separated control sheet and results stage (no harsh split dividers or outer grey frame), `18–20px` content panels, `Capsule` (`999px`) chips/buttons/status pills, and custom geometric SVG icons (zero emoji UI icons). On Windows, render styled 2-letter rounded glass country-code badges (`.cc-badge`) instead of Unicode flag emojis (which Windows Segoe UI Emoji does not render as flags).
- **Interactive Guided Tutorial:** Dimmed spotlight cutout around the live target control, glowing jewel-teal halo ring, dynamically routed curved dashed arrow pointing from a frosted Liquid Glass speech-bubble callout box (featuring the custom geometric Guide Bot emblem) directly to the control. Replayable anytime via the **Guide** pill.
- **Typography & Accessibility:** System rounded/Segoe UI Variable headers, fixed-width tabular numerals (`tabular-nums` / `.monospacedDigit()`) for latency/connect/fetch comparison, `>= 44px` primary buttons, `Ctrl+`/`Ctrl-` + `A-`/`A`/`A+` zoom on Windows, Dark/Light switch, and `prefers-reduced-motion` support.
- **Backward Compatibility:** macOS `.glassEffect` / `GlassEffectContainer` gated behind `@available(macOS 26.0, *)` with `.ultraThinMaterial` macOS 13–15 fallbacks. Windows runs cleanly on Windows 10 and Windows 11 via Edge/Chrome/Brave App Mode or default browser fallback over pure loopback TCP.

- **2026-12-18 — Learnable Advanced mode.** Opening Advanced always switches to
  individual datacenters and keeps one representative per picked city (never
  silently drops or expands picks). Datacenter rows show the real node
  hostname, never the word "node". Below 1000pt the panel narrows and the
  header drops the Guide label to an icon capsule; action rows wrap instead of
  squeezing their text. See `docs/failures/006-route-sweep-advanced-list-and-responsive.md`.
