#!/usr/bin/env python3
"""Regression tests for Domiso main-window topmost behavior."""

from __future__ import annotations

import re
from pathlib import Path


def function_block(source: str, name: str) -> str:
    match = re.search(rf"(?m)^{re.escape(name)}\([^\n]*\)\r?\n\{{", source)
    if not match:
        raise AssertionError(f"Missing function: {name}")
    start = match.start()
    brace = source.index("{", match.start())
    depth = 0
    for index in range(brace, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start : index + 1]
    raise AssertionError(f"Unclosed function: {name}")


def main() -> int:
    repo = Path(__file__).resolve().parents[1]
    source = (repo / "Domiso" / "DoMiSo.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    gui = (repo / "Domiso" / "Gui.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )

    assert "#Include DesktopUI.ahk" in gui
    desktop = (repo / "Domiso" / "DesktopUI.ahk").read_text(encoding="utf-8-sig")
    creation = function_block(desktop, "desktop_create")
    assert re.search(r"Gui, main:New,[^\n]*-AlwaysOnTop", creation)
    assert "MonitorWorkArea" in creation
    assert "(workH-24)/760" in creation
    assert "desktop_layout(w,h)" in creation

    helper = function_block(source, "main_keep_non_topmost")
    restore = function_block(source, "txt_list_restore_main")
    show = function_block(source, "main_show")
    hide = function_block(source, "txt_list_hide_main")

    assert "WinSet, AlwaysOnTop, Off" in helper
    assert "AlwaysOnTop, On" not in helper
    assert "main_keep_non_topmost()" in restore
    assert "main_keep_non_topmost()" in show
    assert "main_keep_non_topmost()" in hide
    assert "AlwaysOnTop, On" not in restore
    assert "AlwaysOnTop, On" not in show
    assert "txt_list_restore_main(1)" in source
    assert "txt_list_restore_main(0, 1)" not in source

    print("PASS: main window starts and restores without WS_EX_TOPMOST")
    print("PASS: tray Show Domiso no longer forces AlwaysOnTop")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
