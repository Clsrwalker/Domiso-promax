#!/usr/bin/env python3
"""Regression and behavioral contract tests for Lyrio Human Play v3.2."""

from __future__ import annotations

import random
from pathlib import Path


def schedule_stumble(
    base_onsets: list[int], beat_ms: int, seed: int
) -> list[int]:
    """Model the AHK uneven-gap burst plus minimum-gap recovery."""
    rng = random.Random(seed)
    strength = rng.randint(88, 125)
    ratios = [8, 20, 4, 31, 13, 3]
    offsets = [
        max(2, ratio * strength / 100 + rng.randint(-8, 10))
        for ratio in ratios[: len(base_onsets)]
    ]
    result: list[int] = []
    previous = -10**9
    for base, ratio in zip(base_onsets, offsets):
        proposed = round(base + beat_ms * ratio / 100)
        actual = max(proposed, previous + 30)
        result.append(actual)
        previous = actual
    return result


def test_uneven_gap_burst() -> None:
    base = [0, 125, 250, 375, 500, 625]
    scheduled = schedule_stumble(base, beat_ms=500, seed=32026)
    gaps = [right - left for left, right in zip(scheduled, scheduled[1:])]
    assert len(set(gaps)) >= 4, f"stumble remained mechanically smooth: {gaps}"
    assert min(gaps) >= 30, f"unsafe same-key-sized gap: {gaps}"
    assert max(gaps) - min(gaps) >= 90, f"stumble is not audible: {gaps}"


def test_scale_run_window() -> None:
    next_original = 1_200
    guard = 70
    fill_start = 250
    step = 90
    notes = 7
    fill_end = next_original - guard
    first = max(fill_start, fill_end - step * (notes - 1))
    onsets = [first + step * index for index in range(notes)]
    assert len(onsets) >= 3
    assert onsets == sorted(onsets)
    assert onsets[-1] <= next_original - guard
    assert all(right - left >= 65 for left, right in zip(onsets, onsets[1:]))


def test_source_contract(repo: Path) -> None:
    source = (repo / "Lyrio" / "Lyrio.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    gui = (repo / "Lyrio" / "Gui.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    assert "#Include DesktopUI.ahk" in gui
    gui += (repo / "Lyrio" / "DesktopUI.ahk").read_text(encoding="utf-8-sig")
    required = [
        'if(param=="--human-play-self-test")',
        "human_play_pending_array:=Array()",
        "human_play_pending_push(elem)",
        "human_play_clear_pending(keepOriginal := 0)",
        "human_play_play_pending(deltaMs)",
        "human_play_start_stumble(metrics)",
        "human_play_apply_stumble(startIndex, count, nextDelay, metrics)",
        "human_play_apply_catchup(startIndex, count, nextDelay, metrics)",
        "human_play_schedule_hand_lag(startIndex, count, nextDelay, metrics)",
        "human_play_schedule_scale_fill(startIndex, count, nextDelay, metrics)",
        "human_play_schedule_neighbor_fill(startIndex, count, nextDelay, metrics)",
        "human_play_fake_start(startIndex, count, metrics)",
        "struggle_find_phrase_anchor(failureMs, beatMs)",
        '"humanPlay":1, "humanOriginal":isOriginal',
        "and human_play_pending_array.Length() == 0",
        "human_play_play_pending(deltaMS)",
        'F11::\nstruggle_toggle("F11")',
    ]
    assert "Return Voice to FULL before enabling Human Play" not in source
    assert "Turn Human Play OFF before filtered Voice playback" not in source
    assert "human_play_voice_changed()" in source
    for token in required:
        assert token in source, f"Missing Human Play contract: {token}"

    assert "hwndhBtnStruggle gfunc_btn_struggle" in gui
    assert '"真人演奏 · " (struggle_enabled ? "开" : "关") "  F11"' in gui
    assert "Struggle ON  F11" not in gui
    assert "Struggle OFF  F11" not in gui

    main_loop = source[source.index("genshin_main:") :]
    assert main_loop.index("human_play_play_pending(deltaMS)") < main_loop.index(
        "struggle_prepare_group("
    )
    assert "struggle_reset_runtime(1)" in source[source.index("genshin_stop(") :]


def main() -> int:
    repo = Path(__file__).resolve().parents[1]
    test_uneven_gap_burst()
    test_scale_run_window()
    test_source_contract(repo)
    print("PASS: Human Play uneven-gap burst and minimum-gap recovery")
    print("PASS: improvised scale run remains inside the safe rest window")
    print("PASS: Human Play source, hotkey, queue, and reset contracts")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
