#!/usr/bin/env python3
"""Static and behavioral regression tests for Lyrio Voice Switch."""

from __future__ import annotations

import argparse
import random
import re
from pathlib import Path


MASK = {"A": 1, "B": 2, "C": 4, "U": 8}
MODE_MASK = {
    "full": 15,
    "melody": 1,
    "harmony": 2,
    "bass": 4,
    "accompaniment": 6,
}


def optimize(events: list[dict], same_key_gap_ms: int) -> tuple[list[dict], int]:
    """Python model of optimize_genshin_play_array()."""
    out: list[dict] = []
    last_by_key: dict[str, int] = {}
    merged = 0
    for original in events:
        ev = dict(original)
        delay = round(ev["delay"])
        duration = max(1, round(ev["time"]))
        note = ev["note"]
        voice_mask = ev.get("voiceMask", MASK["U"])
        if note in last_by_key:
            prev = out[last_by_key[note]]
            gap = delay - prev["delay"]
            if 0 <= gap < same_key_gap_ms:
                prev["time"] = max(
                    prev["delay"] + prev["time"], delay + duration
                ) - prev["delay"]
                prev["voiceMask"] = prev.get("voiceMask", MASK["U"]) | voice_mask
                merged += 1
                continue
        out.append(
            {
                "delay": delay,
                "time": duration,
                "note": note,
                "pitch": ev.get("pitch", 0),
                "voiceMask": voice_mask,
            }
        )
        last_by_key[note] = len(out) - 1
    return out, merged


def legacy_optimize(events: list[dict], same_key_gap_ms: int) -> tuple[list[dict], int]:
    """The v17 optimizer without voice metadata."""
    out: list[dict] = []
    last_by_key: dict[str, int] = {}
    merged = 0
    for ev in events:
        delay = round(ev["delay"])
        duration = max(1, round(ev["time"]))
        note = ev["note"]
        if note in last_by_key:
            prev = out[last_by_key[note]]
            gap = delay - prev["delay"]
            if 0 <= gap < same_key_gap_ms:
                prev["time"] = max(
                    prev["delay"] + prev["time"], delay + duration
                ) - prev["delay"]
                merged += 1
                continue
        out.append(
            {
                "delay": delay,
                "time": duration,
                "note": note,
                "pitch": ev.get("pitch", 0),
            }
        )
        last_by_key[note] = len(out) - 1
    return out, merged


def projection(events: list[dict]) -> list[tuple]:
    return [
        (ev["delay"], ev["time"], ev["note"], ev.get("pitch", 0))
        for ev in events
    ]


def allowed(ev: dict, mode: str) -> bool:
    return mode == "full" or bool(
        ev.get("voiceMask", MASK["U"]) & MODE_MASK[mode]
    )


def test_optimizer_invariance() -> None:
    rng = random.Random(170617)
    notes = list("qwertyu")
    events: list[dict] = []
    delay = 0
    for _ in range(2_000):
        delay += rng.randint(0, 90)
        events.append(
            {
                "delay": delay,
                "time": rng.randint(1, 700),
                "note": rng.choice(notes),
                "pitch": rng.randint(48, 84),
                "voiceMask": rng.choice([1, 2, 4, 8]),
            }
        )
    old, old_merged = legacy_optimize(events, 75)
    new, new_merged = optimize(events, 75)
    assert projection(old) == projection(new), "Full playback trace changed"
    assert old_merged == new_merged, "Full same-key merge count changed"


def test_masks_and_filters() -> None:
    events = [
        {"delay": 0, "time": 100, "note": "q", "voiceMask": 1},
        {"delay": 30, "time": 200, "note": "q", "voiceMask": 2},
        {"delay": 100, "time": 100, "note": "w", "voiceMask": 4},
        {"delay": 200, "time": 100, "note": "e", "voiceMask": 8},
    ]
    merged, count = optimize(events, 75)
    assert count == 1
    assert merged[0]["voiceMask"] == 3, "Merged A+B event lost a role"
    assert [ev["note"] for ev in merged if allowed(ev, "full")] == ["q", "w", "e"]
    assert [ev["note"] for ev in merged if allowed(ev, "melody")] == ["q"]
    assert [ev["note"] for ev in merged if allowed(ev, "harmony")] == ["q"]
    assert [ev["note"] for ev in merged if allowed(ev, "bass")] == ["w"]
    assert [ev["note"] for ev in merged if allowed(ev, "accompaniment")] == [
        "q",
        "w",
    ]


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
        "voice_parse_line_marker(A_LoopField)",
        "voice_resolve_finalize()",
        "voice_reset_for_new_score()",
        '"voiceMask":voice_current_mask',
        "prev.voiceMask := voice_event_mask(prev) | voiceMask",
        "if(!voice_event_allowed(elem))",
        "if(voice_event_allowed(genshin_play_array[genshin_prepare_p]))",
        "chord_humanize_target_active() && voice_event_allowed(elem)",
        "voice_commit_pending()",
        'F6::\nvoice_toggle("F6")',
        '+F6::\nvoice_cycle_target("Shift+F6")',
        "Voice switch is for F9 score playback | F4 Stop",
        "func_voice_target_select:",
        "func_btn_voice_switch:",
    ]
    assert "Return Voice to FULL before enabling Human Play" not in source
    assert "Turn Human Play OFF before filtered Voice playback" not in source
    assert "human_play_voice_changed()" in source
    for token in required:
        assert token in source, f"Missing source contract: {token}"
    assert '"分声部 · " (mode="full" ? "关" : "开") "  F6"' in gui
    assert "Shift+F6 切换目标声部" in gui
    assert '"voice_target_select","主旋律 A|和声 B|低音 C|伴奏 B+C"' in gui
    assert "gfunc_voice_target_select" in gui
    assert "hwndhBtnVoice gfunc_btn_voice_switch" in gui
    assert "voice_switch_update_button" in gui
    assert not re.search(r"(?m)^F6::Reload\s*$", source)


VOICE_RE = re.compile(r"^\s*;\s*Voice\s+([ABC])\b", re.I | re.M)


def test_real_txt(repo: Path, full_scan: bool) -> dict[str, int]:
    txt_root = repo / "txt"
    paths = list(txt_root.rglob("*.txt"))
    if not full_scan:
        paths = paths[: min(2_000, len(paths))]
    counts = {"A": 0, "B": 0, "C": 0, "complete": 0}
    examples: list[Path] = []
    for path in paths:
        text = path.read_text(encoding="utf-8-sig", errors="ignore")
        voices = [match.upper() for match in VOICE_RE.findall(text)]
        present = set(voices)
        for voice in "ABC":
            if voice in present:
                counts[voice] += 1
        if all(voice in present for voice in "ABC"):
            counts["complete"] += 1
            if len(examples) < 100:
                examples.append(path)
    assert examples, "No real A/B/C TXT example found"
    for path in examples:
        text = path.read_text(encoding="utf-8-sig", errors="ignore")
        pos_a = text.lower().find("; voice a")
        pos_b = text.lower().find("; voice b")
        pos_c = text.lower().find("; voice c")
        assert 0 <= pos_a < pos_b < pos_c, f"Unexpected Voice order: {path}"
        assert text.lower().count("rollback=9999") >= 2, (
            f"Missing rollback overlay: {path}"
        )
    return counts


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--repo",
        type=Path,
        default=Path(__file__).resolve().parents[1],
    )
    parser.add_argument("--full-scan", action="store_true")
    args = parser.parse_args()
    repo = args.repo.resolve()

    test_optimizer_invariance()
    test_masks_and_filters()
    test_source_contract(repo)
    counts = test_real_txt(repo, args.full_scan)

    print("PASS: v17 Full optimizer trace is unchanged")
    print("PASS: Voice masks, filtering, and cross-voice merge union")
    print("PASS: AHK source/hotkey propagation contract")
    print(
        "PASS: real TXT markers "
        f"A={counts['A']} B={counts['B']} C={counts['C']} "
        f"complete={counts['complete']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
