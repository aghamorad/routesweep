#!/usr/bin/env python3
"""
RouteSweep Harness & Drift Checker (stdlib-only, runs on macOS, Windows, and Linux CI).

Verifies:
1. Version alignment across macOS Info.plist, Windows csproj/BuildInfo/index.html, and CHANGELOG.md.
2. Shared bundled resources exist and are valid JSON / valid ICO.
3. Safety & portability invariants (Surfshark never manages system tunnel; Windows never uses
   HttpListener, Assembly.Location, or localized ping.exe parsing; no RANT references;
   'Made by Morad' present on both platforms; HTML onclick jsStr escaping preserved).
4. Failure memory notes in docs/failures/*.md contain required sections.
5. README.md does not contradict shipped provider support.
"""

from __future__ import annotations

import json
import pathlib
import re
import struct
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
ERRORS: list[str] = []
CHECKS: list[str] = []


def ok(msg: str) -> None:
    CHECKS.append(f"[PASS] {msg}")


def fail(msg: str) -> None:
    ERRORS.append(f"[FAIL] {msg}")


def read_text(rel: str) -> str:
    p = ROOT / rel
    if not p.exists():
        fail(f"Missing required file: {rel}")
        return ""
    return p.read_text(encoding="utf-8")


def check_versions() -> None:
    plist = read_text("RouteSweep/Info.plist")
    m_plist = re.search(r"<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>", plist)
    plist_ver = m_plist.group(1).strip() if m_plist else ""

    core_csproj = read_text("windows/RouteSweep.Core/RouteSweep.Core.csproj")
    m_core = re.search(r"<Version>([^<]+)</Version>", core_csproj)
    core_ver = m_core.group(1).strip() if m_core else ""

    win_csproj = read_text("windows/RouteSweep.Windows/RouteSweep.Windows.csproj")
    m_win = re.search(r"<Version>([^<]+)</Version>", win_csproj)
    win_ver = m_win.group(1).strip() if m_win else ""

    models_cs = read_text("windows/RouteSweep.Core/Models.cs")
    m_models = re.search(r'CurrentVersion\s*=\s*"([^"]+)"', models_cs)
    models_ver = m_models.group(1).strip() if m_models else ""

    changelog = read_text("CHANGELOG.md")
    versions = {
        "Info.plist": plist_ver,
        "RouteSweep.Core.csproj": core_ver,
        "RouteSweep.Windows.csproj": win_ver,
        "Models.cs": models_ver,
    }
    unique = set(versions.values())
    if "" in unique or len(unique) != 1:
        fail(f"Version mismatch across manifests: {versions}")
    else:
        ver = next(iter(unique))
        if f"## {ver}" not in changelog and f"## v{ver}" not in changelog:
            fail(f"CHANGELOG.md missing heading for version {ver}")
        else:
            ok(f"Version {ver} aligned across macOS, Windows, and CHANGELOG.md")


def check_resources() -> None:
    ss_path = ROOT / "Resources/surfshark_clusters.json"
    try:
        data = json.loads(ss_path.read_text(encoding="utf-8"))
        if isinstance(data, list) and len(data) >= 100:
            ok(f"Resources/surfshark_clusters.json valid ({len(data)} clusters)")
        else:
            fail(f"Resources/surfshark_clusters.json unexpected shape/size: {type(data)}")
    except Exception as exc:
        fail(f"Resources/surfshark_clusters.json invalid JSON: {exc}")

    ws_path = ROOT / "Resources/locations.json"
    try:
        data = json.loads(ws_path.read_text(encoding="utf-8"))
        locs = data.get("data", {}).get("locations", {})
        if isinstance(locs, dict) and len(locs) >= 20:
            ok(f"Resources/locations.json valid ({len(locs)} country groups)")
        else:
            fail("Resources/locations.json missing data.locations entries")
    except Exception as exc:
        fail(f"Resources/locations.json invalid JSON: {exc}")

    ico_path = ROOT / "Resources/Icon.ico"
    if not ico_path.exists():
        fail("Resources/Icon.ico missing")
    else:
        raw = ico_path.read_bytes()
        if len(raw) >= 6:
            reserved, img_type, count = struct.unpack("<HHH", raw[:6])
            if reserved == 0 and img_type == 1 and count >= 4:
                ok(f"Resources/Icon.ico valid ({count} icon sizes, {len(raw)} bytes)")
            else:
                fail(f"Resources/Icon.ico invalid header: {(reserved, img_type, count)}")
        else:
            fail("Resources/Icon.ico truncated")


def check_invariants() -> None:
    ss_swift = read_text("RouteSweep/Sources/Providers/SurfsharkProvider.swift")
    ss_cs = read_text("windows/RouteSweep.Core/SurfsharkProvider.cs")
    if "let managesSystemTunnel = false" not in ss_swift:
        fail("macOS SurfsharkProvider must keep managesSystemTunnel = false")
    elif "public bool ManagesSystemTunnel => false;" not in ss_cs:
        fail("Windows SurfsharkProvider must keep ManagesSystemTunnel => false")
    else:
        ok("Surfshark non-destructive direct-probe safety invariant enforced on macOS & Windows")

    win_cs_files = list((ROOT / "windows").rglob("*.cs"))
    banned_patterns = [
        (r"\bHttpListener\b", "Windows must use LoopbackHttpServer (TcpListener), not HttpListener (http.sys ACL risk)"),
        (r"\bAssembly\.GetExecutingAssembly\(\)\.Location\b", "Do not use Assembly.Location in single-file .NET builds"),
        (r'"ping\.exe"', "Do not spawn localized ping.exe; use System.Net.NetworkInformation.Ping"),
    ]
    bad_hits = []
    for f in win_cs_files:
        if "RouteSweep.Core.Tests" in str(f):
            continue
        text = f.read_text(encoding="utf-8")
        for pat, reason in banned_patterns:
            if re.search(pat, text):
                bad_hits.append(f"{f.relative_to(ROOT)}: {reason}")
    if bad_hits:
        for h in bad_hits:
            fail(h)
    else:
        ok(f"Windows portability static checks clean across {len(win_cs_files)} C# files")

    html = read_text("windows/RouteSweep.Windows/wwwroot/index.html")
    if "Made by Morad" not in html:
        fail("Windows UI missing 'Made by Morad' attribution")
    elif "function jsStr(s) { return esc(JSON.stringify(" not in html:
        fail("Windows UI jsStr() must HTML-escape JSON.stringify for onclick attributes")
    elif "rant-game" in html.lower() or ">rant<" in html.lower():
        fail("Windows UI must never link private RANT project")
    else:
        ok("Windows UI attribution, onclick escaping, and RANT privacy invariants verified")

    mac_content = read_text("RouteSweep/Sources/UI/ContentView.swift")
    if "Made by Morad" not in mac_content:
        fail("macOS ContentView missing 'Made by Morad' attribution")
    elif "rant-game" in mac_content.lower():
        fail("macOS ContentView must never link private RANT project")
    else:
        ok("macOS UI attribution and RANT privacy invariants verified")

    # Route Sweep Advanced-mode & narrow-window regressions (failure 006):
    # Advanced used to stay grouped by city, the datacenter rows all said
    # "node" instead of the machine name, and the header squeezed or clipped.
    mac_state = read_text("RouteSweep/Sources/AppState.swift")
    mac_components = read_text("RouteSweep/Sources/UI/Components.swift")
    mac_config = read_text("RouteSweep/Sources/UI/ConfigPanel.swift")
    mac_ui = read_text("RouteSweep/Sources/UI/ContentView.swift")
    if "enum RouteSelectionPolicy" not in mac_state or "enterAdvancedMode" not in mac_state:
        fail("macOS AppState missing RouteSelectionPolicy / enterAdvancedMode (Advanced datacenter selection)")
    else:
        ok("macOS Advanced opens on individual datacenters with RouteSelectionPolicy")
    if "row.representative.node)" not in mac_components.split("private var subtitle: String")[-1]:
        fail("macOS LocationRowView datacenter subtitle must show the node machine name, not the literal word 'node'")
    else:
        ok("macOS datacenter rows show their real node name")
    if "One per country" not in mac_config or "ellipsis.circle" not in mac_config:
        fail("macOS ConfigPanel selection actions must live cleanly in the overflow menu and offer 'One per country'")
    else:
        ok("macOS ConfigPanel clean overflow selection menu verified")
    if "proxy.size.width < 1000" not in mac_ui or "integratedHeader(isCompact:" not in mac_ui:
        fail("macOS ContentView must adapt panel width and header actions below 1000pt")
    else:
        ok("macOS ContentView responsive panel/header verified")
    if "function enterAdvancedMode()" not in html or "@media (max-width: 1120px)" not in html:
        fail("Windows UI missing Advanced datacenter transition or narrow-window CSS")
    else:
        ok("Windows Advanced datacenter transition + narrow-window CSS verified")

    mac_models = read_text("RouteSweep/Sources/Models.swift")
    mac_engine = read_text("RouteSweep/Sources/Core/SweepEngine.swift")
    if ("let connectIdentifier: String" in mac_models
            and "enum ProtocolAvailability" in mac_models
            and "enum VerificationMode" in mac_models
            and "struct SweepAccounting" in mac_models
            and "engineSink" in mac_state
            and "func requestStartSweep()" in mac_state
            and "func waitForIdle()" in mac_engine):
        ok("Failure-007 catalog honesty, engineSink, live-tunnel consent & cancellation guards verified")
    else:
        fail("Missing failure-007 guards (connectIdentifier, ProtocolAvailability, VerificationMode, SweepAccounting, engineSink, requestStartSweep, or waitForIdle)")

    if ('s.contains("not connected")' in mac_models
            and 'parsePortList' in read_text("RouteSweep/Sources/Providers/VPNProvider.swift")
            and 'host.Contains("-st"' not in ss_cs
            and 'FlowRow(spacing: 4)' in mac_config):
        ok("Failure-010 parser parity, non-static -st guard, port validation & unclipped region filter verified")
    else:
        fail("Missing failure-010 guards (macOS 'not connected' parse, parsePortList, Windows -st guard, or FlowRow region filter)")


def check_docs_and_failures() -> None:
    readme = read_text("README.md")
    if "| Surfshark | Not yet" in readme:
        fail("README.md still claims Surfshark is 'Not yet' supported (doc drift)")
    elif "Windows" not in readme:
        fail("README.md missing Windows release/usage documentation")
    else:
        ok("README.md aligned with macOS + Windows + Surfshark support")

    failures_dir = ROOT / "docs/failures"
    notes = sorted(failures_dir.glob("*.md")) if failures_dir.exists() else []
    if len(notes) < 3:
        fail(f"Expected >= 3 failure memory notes in docs/failures/, found {len(notes)}")
    else:
        missing_sections = []
        for note in notes:
            txt = note.read_text(encoding="utf-8")
            if "## Root Cause" not in txt or "## Detection & Prevention" not in txt:
                missing_sections.append(note.name)
        if missing_sections:
            fail(f"Failure notes missing required sections: {missing_sections}")
        else:
            ok(f"Failure memory verified ({len(notes)} notes with Root Cause + Detection & Prevention)")


def main() -> int:
    check_versions()
    check_resources()
    check_invariants()
    check_docs_and_failures()

    for line in CHECKS:
        print(line)
    for line in ERRORS:
        print(line, file=sys.stderr)

    print(f"\nHarness Check Summary: {len(CHECKS)} passed, {len(ERRORS)} failed")
    return 0 if not ERRORS else 1


if __name__ == "__main__":
    raise SystemExit(main())
