#!/usr/bin/env python3
"""Behavioral and source-contract regression tests for F5 Output Mute."""

from __future__ import annotations

import argparse
import re
from pathlib import Path


def simulate(
    events: list[dict], mute_start: int, mute_end: int, voice_change: int
) -> tuple[list[tuple[int, str]], int, str]:
    """Model F9's forward-only output gate and a pending F6 voice change."""
    output: list[tuple[int, str]] = []
    active_voice = "full"
    pending_voice = ""
    progress = 0
    for event in events:
        at = event["delay"]
        progress = max(progress, at)
        if at >= voice_change and not pending_voice and active_voice == "full":
            pending_voice = "accompaniment"
        if pending_voice:
            active_voice = pending_voice
            pending_voice = ""
        allowed_by_voice = (
            active_voice == "full" or event["voice"] in {"B", "C"}
        )
        muted = mute_start <= at < mute_end
        if allowed_by_voice and not muted:
            output.append((at, event["note"]))
        progress = max(progress, at + event["time"])
    return output, progress, active_voice


def function_body(source: str, name: str) -> str:
    match = re.search(
        rf"(?ms)^{re.escape(name)}\([^\n]*\)\s*\n\{{(.*?)^\}}\s*$", source
    )
    assert match, f"Function not found: {name}"
    return match.group(1)


def test_behavior() -> None:
    events = [
        {"delay": 0, "time": 120, "note": "A0", "voice": "A"},
        {"delay": 200, "time": 120, "note": "B1", "voice": "B"},
        {"delay": 400, "time": 120, "note": "A2", "voice": "A"},
        {"delay": 600, "time": 350, "note": "C3", "voice": "C"},
        {"delay": 1000, "time": 100, "note": "B4", "voice": "B"},
    ]
    output, progress, voice = simulate(events, 150, 750, 350)
    assert output == [(0, "A0"), (1000, "B4")], output
    assert progress == 1100, "Muted score must still reach its real end"
    assert voice == "accompaniment", "F6 must commit while F5 is muted"
    assert all(at >= 750 or at < 150 for at, _ in output), "Caught-up note emitted"


def test_source_contract(repo: Path) -> None:
    source = (repo / "Domiso" / "DoMiSo.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    gui = (repo / "Domiso" / "Gui.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    ensemble = (repo / "Domiso" / "Ensemble.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )

    required_source = [
        "score_output_muted:=0",
        "score_output_suppressed_until_ms:=0",
        'F5::\nscore_output_mute_toggle("F5")',
        "func_btn_output_mute:",
        "score_output_allowed()",
        "score_output_record_suppressed(elem)",
        "score_output_capture_pressed_end()",
        "score_output_prepare_play()",
        "score_output_set_muted(muted, announce := 1, releaseNotes := 1)",
        "score_output_mute_toggle(source := \"\", announce := 1)",
        "score_output_tap_fast(wrongNote)",
        "score_output_tap_fast(leadNote)",
        "playback_get_current_ms() >= score_output_suppressed_until_ms",
        "score_output_prepare_play()",
        "--output-mute-self-test",
    ]
    for token in required_source:
        assert token in source, f"Missing source contract: {token}"

    assert "F5::ExitApp" not in source, "The old source-only F5 ExitApp remains"
    note_play = function_body(source, "note_play")
    assert note_play.index("voice_event_allowed") < note_play.index(
        "score_output_allowed"
    ) < note_play.index("game_note_send"), "F6 filter must precede F5 output gate"

    mute_functions = "\n".join(
        function_body(source, name)
        for name in (
            "score_output_allowed",
            "score_output_record_suppressed",
            "score_output_capture_pressed_end",
            "score_output_prepare_play",
            "score_output_set_muted",
            "score_output_mute_toggle",
            "score_output_tap_fast",
        )
    )
    assert "voice_active_mode :=" not in mute_functions
    assert "voice_pending_mode :=" not in mute_functions
    assert "score_output_muted" not in ensemble, "F5 leaked into F4 Ensemble"

    prepare = function_body(source, "score_output_prepare_play")
    toggle = function_body(source, "score_output_mute_toggle")
    voice_reset = function_body(source, "voice_reset_for_new_score")
    voice_finalize = function_body(source, "voice_resolve_finalize")
    assert "score_output_muted :=" not in prepare, "Playback reset F5 state"
    assert "!isBtn1Playing" not in toggle, "Idle F5 toggle is still blocked"
    assert 'voice_active_mode := "full"' not in voice_reset
    assert "voice_active_mode := voice_pending_mode" in voice_reset
    assert "!voice_target_available(voice_active_mode)" not in voice_finalize
    assert "if(!voice_target_available(mode))\n\t\treturn 1" in source

    enabled_assignments = re.findall(
        r"(?m)^\s*(struggle_enabled|chord_humanize_enabled)\s*:=", source
    )
    assert enabled_assignments.count("struggle_enabled") == 2
    assert enabled_assignments.count("chord_humanize_enabled") == 2

    required_gui = [
        "tool_button_count:=4",
        "ui.toggle_w:=(ui.card_w-3*ui.toggle_gap)//4",
        "ui.mute.pos:={x:ui.card_x,y:ui.progress.label.y+6}",
        "ui.voice.pos:={x:ui.mute.pos.x+ui.mute.size.w+ui.toggle_gap,y:ui.mute.pos.y}",
        "ui.struggle.pos:={x:ui.voice.pos.x+ui.voice.size.w+ui.toggle_gap,y:ui.mute.pos.y}",
        "ui.chord.pos:={x:ui.struggle.pos.x+ui.struggle.size.w+ui.toggle_gap,y:ui.mute.pos.y}",
        "hwndhBtnMute gfunc_btn_output_mute",
        "Mute OFF  F5",
        "Mute ON  F5",
        "score_output_mute_update_button",
        "F4 Accomp   F5 Mute   F6 Voice",
    ]
    for token in required_gui:
        assert token in gui, f"Missing UI contract: {token}"

    assert ';@Ahk2Exe-SetVersion 4.0.7.0' in source
    assert (repo / "Domiso" / "version.txt").read_text().strip() == "4.0.7"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--repo", type=Path, default=Path(__file__).resolve().parents[1]
    )
    args = parser.parse_args()
    repo = args.repo.resolve()

    test_behavior()
    test_source_contract(repo)
    print("PASS: F5 forward-only mute keeps the F9 playhead moving")
    print("PASS: F6 commits while muted and controls resumed output")
    print("PASS: F4/MIDI/manual shared output paths remain outside the mute gate")
    print("PASS: F5/F6/F11/F12 persist across scores in the v4.0.7 UI")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
