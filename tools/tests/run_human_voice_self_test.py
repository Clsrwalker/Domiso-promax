"""Exercise the actual F6/F11 scheduler with an output-free native AHK harness.

Snapshots production functions and the real scheduler label at runtime. The only
substitutions are external key/focus/display boundaries; generated notes, voice
filtering, ownership, learning, and lifecycle behavior remain production code.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import tempfile
from pathlib import Path

from run_midi_direct_self_test import functions, label_block, unquoted

ROOT = Path(__file__).resolve().parents[2]
TEMPLATE = Path(__file__).with_name("human_voice_self_test.ahk")
STUBBED = {
    "game_note_send", "game_note_send_fast", "genshin_window_active",
    "genshin_window_exist", "game_profile_window_exist",
    "game_profile_not_running_message", "statubar_txt", "analyseNotes",
    "playback_update_labels", "playback_start_progress", "playback_stop_progress",
    "btn1update", "btn2update", "score_output_mute_update_button",
    "voice_switch_update_button", "voice_target_update_control",
    "struggle_update_button", "chord_humanize_update_button",
    "ensemble_score_follow_reset", "game_hud_set_song", "live_control_status",
    "midi_direct_notify",
}
ROOT_FUNCTIONS = """voice_parse_begin voice_parse_line_marker voice_record_note
voice_resolve_finalize voice_event_allowed voice_toggle voice_set_target
voice_commit_pending voice_reset_for_new_score struggle_toggle
note_play note_release genshin_release_all_notes genshin_play genshin_pause
genshin_resume genshin_stop playback_apply_seek playback_toggle_pause
playback_stop_all score_output_set_muted score_output_prepare_play
human_play_make_event human_play_schedule_group human_play_schedule_hand_lag
human_play_schedule_scale_fill human_play_schedule_neighbor_fill
struggle_play_wrong_note struggle_begin_replay struggle_group_metrics
struggle_prepare_group struggle_record_group human_play_play_pending
chord_humanize_toggle chord_humanize_schedule_group""".split()
ROOT_FUNCTIONS += ["queue_game_note", "midi_direct_apply_events", "genshin_array_sort", "optimize_genshin_play_array"]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts" / "human-voice-native-test")
    parser.add_argument("--source-dir", type=Path, default=ROOT / "Lyrio",
                        help="Production source snapshot to exercise (defaults to current source)")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    sources = {name: (args.source_dir / name).read_text(encoding="utf-8-sig")
               for name in ("Lyrio.ahk", "GameProfiles.ahk", "EnsembleScore.ahk", "MidiDirect.ahk", "HumanPerformance.ahk", "HumanPlayback.ahk")}
    available = {}
    for source in sources.values():
        available.update(functions(source))
    labels = [label_block(sources["Lyrio.ahk"], "genshin_main", r"^GuiDropFiles\("),
              label_block(sources["Lyrio.ahk"], "func_btn_listen_stop", r"^func_btn_listen:")]
    pending = list(ROOT_FUNCTIONS)
    pending.extend(name for name in available if name.startswith("human_model_"))
    pending.extend(name for name in available if name.startswith("human_performance_"))
    pending.extend(name for name in functions(sources["HumanPlayback.ahk"]))
    for code in labels:
        pending.extend(name for name in re.findall(r"\b([A-Za-z_]\w*)\s*\(", unquoted(code)) if name in available)
    selected = {}
    while pending:
        name = pending.pop()
        if name in STUBBED or name in selected:
            continue
        if name not in available:
            raise ValueError(f"Missing production function: {name}")
        selected[name] = available[name]
        pending.extend(callee for callee in re.findall(r"\b([A-Za-z_]\w*)\s*\(", unquoted(selected[name])) if callee in available)
    for name, code in selected.items():
        if re.search(r"(?mi)^\s*(Send(?:Input|Event|Play|Raw)?|ControlSend|WinActivate|Run|RunWait)\b(?!\s*[:=(.])", unquoted(code)):
            raise ValueError(f"Unsafe effect not isolated in {name}")
    manifest = {
        "source_directory": str(args.source_dir.resolve()),
        "source_sha256": {name: hashlib.sha256(code.encode()).hexdigest() for name, code in sources.items()},
        "actual_functions": sorted(selected), "actual_labels": ["genshin_main", "func_btn_listen_stop"],
        "stubbed_boundaries": sorted(STUBBED) + ["WinActive", "WinExist", "MIDI Notes sink"],
        "observers": ["note_play transparent argument observer; original body retained as production_note_play"],
        "clock_boundary": "QueryPerformanceCounter is virtual only during accelerated long-score cases; actual clock otherwise",
        "scope": "Actual shared TXT/MIDI event scheduler; no real game keys, sound, user settings, or UI launched",
    }
    (out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    def isolated(code: str) -> str:
        code = re.sub(r"\b(WinActive|WinExist)\(", lambda m: "test_" + m[1] + "(", code)
        code = re.sub(r'DllCall\("QueryPerformanceCounter",\s*"Int64P",\s*(\w+)\)', r'\1 := test_performance_counter()', code)
        return re.sub(r"\Anote_play\(", "production_note_play(", code)
    template = TEMPLATE.read_text(encoding="utf-8-sig")
    template = template.replace("__ACTUAL_FUNCTIONS__", "\n\n".join(isolated(code) for code in selected.values()))
    template = template.replace("__ACTUAL_LABELS__", "\n\n".join(isolated(code) for code in labels))
    (out / "harness-snapshot.ahk").write_text(template, encoding="utf-8-sig")
    (out / "result.json").write_text(json.dumps({"passed": False, "state": "running"}), encoding="utf-8")
    with tempfile.TemporaryDirectory(prefix="lyrio-human-voice-test-") as temporary:
        script = Path(temporary) / "test.ahk"
        script.write_text(template, encoding="utf-8-sig")
        command = [str(ROOT / "Lyrio/ahk_compiler/AutoHotkeyU64.exe"), "/ErrorStdOut", str(script)]
        try:
            result = subprocess.run(command, cwd=temporary, capture_output=True, text=True,
                                    encoding="utf-8", errors="replace", timeout=40)
            output = result.stdout + result.stderr
            passed = result.returncode == 0 and "PASS: human voice native" in output
            record = {"passed": passed, "exit_code": result.returncode}
        except subprocess.TimeoutExpired as error:
            output = "TIMEOUT: human voice native exceeded 40 seconds\n"
            output += error.stdout.decode("utf-8", errors="replace") if isinstance(error.stdout, bytes) else error.stdout or ""
            passed, record = False, {"passed": False, "state": "timeout", "exit_code": 124}
        for filename in ("trace.tsv",):
            source = Path(temporary) / filename
            if source.exists():
                (out / filename).write_bytes(source.read_bytes())
    (out / "result.log").write_text(output, encoding="utf-8")
    match = re.search(r"human voice native (\d+) assertions, (\d+) failures", output)
    if match:
        record.update(assertions=int(match[1]), failures=int(match[2]))
    model = re.search(r"MODEL: (\d+) assertions, (\d+) failures", output)
    if model:
        record.update(model_assertions=int(model[1]), model_failures=int(model[2]))
    record["stress"] = [
        {"voice": match[1], "groups": int(match[2]), "ticks": int(match[3]),
         "actual_down_calls": int(match[4]), "invalid_down_calls": int(match[5]),
         "rewinds": int(match[6]), "maximum_pending": int(match[7]), "virtual_ms": int(match[8])}
        for match in re.finditer(r"STRESS: (\w+) \| groups=(\d+) ticks=(\d+) down=(\d+) invalidDown=(\d+) rewinds=(\d+) maxQueue=(\d+) virtualMs=(\d+)", output)
    ]
    (out / "result.json").write_text(json.dumps(record, indent=2), encoding="utf-8")
    print(output, end="")
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
