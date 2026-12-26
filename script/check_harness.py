#!/usr/bin/env python3
"""
RaveBSD Harness Drift & Invariant Checker (Python 3 stdlib only).
Verifies version alignment, failure-memory docs, icon opacity, anti-hardcode rules,
"Made by Morad" attribution, and RANT privacy invariant.
"""
from __future__ import annotations

import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
failures: list[str] = []


def check(cond: bool, msg: str) -> None:
    if cond:
        print(f"  OK  {msg}")
    else:
        print(f"FAIL  {msg}")
        failures.append(msg)


def main() -> int:
    print("Running RaveBSD harness checks...")

    # 1. Version alignment across Info.plist, CHANGELOG.md, and Swift fallback
    plist_path = ROOT / "RaveBSD/Info.plist"
    with plist_path.open("rb") as f:
        plist = plistlib.load(f)
    plist_ver = plist.get("CFBundleShortVersionString", "")
    check(bool(re.match(r"^\d+\.\d+\.\d+$", plist_ver)), f"Info.plist version valid ({plist_ver})")

    changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    check(f"## {plist_ver} " in changelog, f"CHANGELOG.md contains ## {plist_ver}")

    # 2. Required docs & failure memory
    for rel in ("AGENTS.md", "README.md", "desktop/Windows.txt", "runtime-node-sha256.txt"):
        check((ROOT / rel).exists(), f"{rel} exists")

    # 3. Full-bleed opaque AppIcon (no white-box alpha corners)
    check((ROOT / "Resources/AppIcon.icns").exists(), "Resources/AppIcon.icns exists")
    icon_png = ROOT / "Resources/AppIcon-1024.png"
    check(icon_png.exists(), "Resources/AppIcon-1024.png exists")
    if icon_png.exists():
        res = subprocess.run(["sips", "-g", "hasAlpha", str(icon_png)], capture_output=True, text=True)
        check("hasAlpha: no" in res.stdout, "Resources/AppIcon-1024.png is opaque (hasAlpha: no)")

    make_icon = (ROOT / "script/make_icon.swift").read_text(encoding="utf-8")
    check("noneSkipLast" in make_icon, "make_icon.swift uses opaque noneSkipLast RGB context")

    # 4. Forbidden hardcoded paths & unsafe patterns in Swift + scripts
    swift_files = list((ROOT / "RaveBSD/Sources").rglob("*.swift"))
    all_swift = "\n".join(p.read_text(encoding="utf-8") for p in swift_files)
    check("/.hermes/node" not in all_swift, "No hardcoded /.hermes/node path in Swift sources")
    check("/Volumes/" not in all_swift, "No hardcoded /Volumes/ path in Swift sources")
    check("applicationIconImage" not in all_swift, "No runtime NSApp.applicationIconImage override")
    check("Made by Morad" in all_swift, "Attribution 'Made by Morad' present in UI")
    check("ravebooksearch.com" in all_swift, "Upstream credit 'ravebooksearch.com' present in UI")
    check("RANT" not in all_swift and "rant-game" not in all_swift.lower(), "RANT remains strictly unlinked/private")

    # 5. Engine files & loopback safety intact
    server_js = (ROOT / "src/server.js").read_text(encoding="utf-8")
    browser_js = (ROOT / "src/browser.js").read_text(encoding="utf-8")
    pkg = json.loads((ROOT / "package.json").read_text(encoding="utf-8"))
    check("'127.0.0.1'" in server_js, "src/server.js binds loopback 127.0.0.1")
    check("refusing unsandboxed launch" in browser_js, "src/browser.js refuses unsandboxed fallback")
    check("version" in pkg, f"engine package.json valid (v{pkg.get('version')})")

    import plistlib, re
    app_version = plistlib.loads((ROOT / "RaveBSD/Info.plist").read_bytes())["CFBundleShortVersionString"]
    desktop_src = (ROOT / "src/desktop-release.js").read_text(encoding="utf-8")
    check(f"DESKTOP_VERSION = '{app_version}'" in desktop_src, "Desktop reported version matches bundle metadata")
    check("aghamorad/RaveBSD-Desktop" in desktop_src and "desktopUpdate()" in server_js, "Desktop browser update uses official Desktop release, not upstream tags")

    print(f"\nPassed {len(failures) == 0 and 'ALL' or 'partial'}; failures={len(failures)}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
