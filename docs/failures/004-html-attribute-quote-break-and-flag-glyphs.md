# 004 — HTML Double-Quoted Event Attribute Corruption & Windows Flag Emoji Glyphs

## Summary

During live visual inspection of the Windows UI before release, two defects were caught:
1. Embedding unescaped `JSON.stringify(...)` inside double-quoted HTML `onclick="copyText(...)"` attributes truncated the attribute at the first double quote and leaked raw JavaScript text into the visible "Copy instructions" button.
2. Windows 10/11 Segoe UI Emoji does not render Unicode regional-indicator country flags, displaying broken two-letter text glyphs instead.

## Root Cause

`jsStr()` returned raw double quotes without HTML-attribute escaping (`&quot;`), and regional-indicator flag glyphs assume macOS Apple Color Emoji.

## Detection & Prevention

- `jsStr(s)` in `windows/RouteSweep.Windows/wwwroot/index.html` always wraps `JSON.stringify` with `esc(...)` so quotes become `&quot;` before attribute interpolation.
- Windows UI uses styled 2-letter rounded glass country-code badges (`.cc-badge`) instead of Unicode flag emojis.
- Automated check in `script/check_harness.py` verifies `jsStr` escapes HTML entities and fails if raw `JSON.stringify` is returned unescaped.
- Visual regression screenshots captured in headless Chrome across dark, light, winner, advanced, and narrow viewports.

## Evidence

- `windows/RouteSweep.Windows/wwwroot/index.html`, `script/check_harness.py`, and visual inspection screenshots in the `v0.4.0` verification report.
