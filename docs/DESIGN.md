# RouteSweep — Design System

- **Aesthetic Direction:** Native macOS 26/27 Liquid Glass ("Golden Gate") utility — calm obsidian-glass dark ground (`#131418`), clean alabaster light ground (`#F4F5F8`), behind-window vibrancy, and floating `22pt` continuous-squircle glass chrome.
- **Accent Palette:** Jewel teal-emerald (`#1FB8A3`) paired with cobalt blue (`#2975DB`) for primary actions and identity; crisp semantic verdict hues (`Excellent` emerald, `Good` sky, `Usable` amber, `Poor` orange, `Failed` ruby).
- **Geometry:** Floating `22pt` control panel and results stage separated by `12pt` negative space (no harsh full-height split dividers), `18pt` continuous-squircle content cards, `14pt` inner list containers, and `Capsule()` chips/buttons/status pills.
- **Typography:** System rounded headers, fixed-width tabular `.monospacedDigit()` metrics (`Theme.metric`) for latency/connect/fetch comparison, zero eyebrow kickers or nested cards.
- **Backward Compatibility:** All `.glassEffect` / `GlassEffectContainer` surfaces are gated behind `@available(macOS 26.0, *)` with `InsettableShape`-constrained `.ultraThinMaterial` fallbacks for macOS 13–15.
