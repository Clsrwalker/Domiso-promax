"""Run the actual native MIDI bridge/player in a temporary, output-free AHK harness.

Production functions and dispatch labels are snapshotted at run time. Only the
device/keyboard/focus/GUI boundaries are substituted; no real app is launched.
The manifest records exactly which production functions were tested.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MAIN = ROOT / "Lyrio" / "Lyrio.ahk"
BRIDGE = ROOT / "Lyrio" / "MidiDirect.ahk"
TEMPLATE = Path(__file__).with_name("midi_direct_self_test.ahk")
ROOT_FUNCTIONS = """genshin_array_sort optimize_genshin_play_array
voice_parse_begin voice_record_note voice_resolve_finalize voice_event_allowed
voice_toggle voice_cycle_target voice_commit_pending voice_reset_for_new_score
score_output_allowed score_output_record_suppressed score_output_set_muted
score_output_mute_toggle score_output_prepare_play note_play note_release
genshin_play genshin_pause genshin_resume genshin_stop genshin_build_resume_from_offset
playback_apply_seek playback_toggle_pause playback_stop_all playback_compute_total_ms
playback_clamp_ms playback_get_current_ms struggle_toggle chord_humanize_toggle
score_busy_for_load score_speed_reset ensemble_score_snapshot_refresh""".split()

# Every replacement is an external effect or a display/observer helper.
STUBBED = {
    "game_note_send", "game_note_send_fast",
    "genshin_window_active", "genshin_window_exist", "game_profile_window_exist",
    "game_profile_not_running_message", "statubar_txt", "analyseNotes",
    "playback_update_labels", "playback_start_progress", "playback_stop_progress",
    "btn1update", "btn2update", "score_output_mute_update_button",
    "voice_switch_update_button", "voice_target_update_control", "struggle_update_button",
    "chord_humanize_update_button", "ensemble_score_follow_reset", "game_hud_set_song",
    "live_control_status", "midi_q",
    "WinActive (foreground query fixture)", "WinExist (foreground query fixture)",
}


def unquoted(text: str) -> str:
    """Blank AHK strings/comments, retaining newlines and structural braces."""
    output, in_string, in_comment, escaped = [], False, False, False
    for char in text:
        if char == "\n":
            in_comment = False
        if in_comment:
            output.append("\n" if char == "\n" else " ")
        elif escaped:
            output.append(" ")
            escaped = False
        elif char == "`":
            output.append(" ")
            escaped = True
        elif char == '"':
            in_string = not in_string
            output.append(" ")
        elif in_string:
            output.append("\n" if char == "\n" else " ")
        elif char == ";":
            in_comment = True
            output.append(" ")
        else:
            output.append(char)
    return "".join(output)


def functions(text: str) -> dict[str, str]:
    clean = unquoted(text)
    result = {}
    for match in re.finditer(r"(?m)^([A-Za-z_]\w*)\(", clean):
        if match[1].lower() in {"if", "while", "for", "loop", "switch", "catch"}:
            continue
        depth, end = 1, match.end()
        while depth and end < len(clean):
            depth += (clean[end] == "(") - (clean[end] == ")")
            end += 1
        while end < len(clean) and clean[end].isspace():
            end += 1
        if end >= len(clean) or clean[end] != "{":
            continue
        depth, end = 1, end + 1
        while depth and end < len(clean):
            depth += (clean[end] == "{") - (clean[end] == "}")
            end += 1
        if depth:
            raise ValueError(f"Unbalanced function {match[1]}")
        result[match[1]] = text[match.start():end]
    return result


def label_block(text: str, start: str, end_pattern: str) -> str:
    position = re.search(rf"(?m)^{re.escape(start)}:\s*$", text)
    if not position:
        raise ValueError(f"Missing label {start}")
    end = re.search(end_pattern, text[position.end():], re.M)
    if not end:
        raise ValueError(f"Missing label boundary {start}")
    return text[position.start():position.end()+end.start()]


def build_fixture(path: Path) -> tuple[str, str]:
    source_hash = hashlib.sha256(b"isolated MIDI bridge fixture").hexdigest()
    rows = ["LYRIO_EVENTS\t1"]
    metadata = {
        "duration_ms": "3500.500", "bpm": "120", "note_count": "4", "event_count": "4",
        "recipe": "literal_melodylock", "profile": "literal_melodylock", "target": "genshin",
        "layout": "genshin", "source": "fixture.mid", "source_path": "fixture.mid",
        "source_hash": source_hash, "engine_version": "1.0.0",
    }
    rows += [f"META\t{k}\t{v}" for k, v in metadata.items()]
    rows += ["TEMPO\t0.000\t120", "TEMPO\t1500.000\t60",
             "NOTE\t0.000\t1000.500\t60\t90\tA",
             "NOTE\t500.250\t1600.750\t64\t70\tB",
             "NOTE\t1200.125\t2000.875\t48\t60\tC",
             "NOTE\t2300.500\t3200.500\t60\t88\tA"]
    data = "\n".join(rows) + "\n"
    path.write_text(data, encoding="utf-8-sig")
    return source_hash, data


def packaged_cases(engine: Path, fixture: Path, directory: Path) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    candidates = []
    for target in ("genshin", "sky", "yihuan", "other"):
        result = subprocess.run([str(engine), "--list-recipes", "--target", target], capture_output=True, text=True, encoding="utf-8", check=True, timeout=15)
        candidates.extend((target, line.split("\t")[1]) for line in result.stdout.splitlines() if "\t" in line and not (target == "other" and line.endswith("\toriginal")))

    def prepare(case: tuple[str, str]) -> list[str]:
        target, recipe = case
        output = directory / f"{target}-{recipe}.events"
        status = output.with_suffix(".ini")
        command = [str(engine), str(fixture), "--target", target, "--recipe", recipe, "--output", str(output), "--status-file", str(status)]
        result = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=40)
        if result.returncode or not output.exists():
            raise RuntimeError(f"Packaged recipe failed {target}/{recipe}: {result.stdout} {result.stderr}")
        meta = {line.split("\t")[1]: line.split("\t")[2] for line in output.read_text(encoding="utf-8-sig").splitlines() if line.startswith("META\t")}
        return [str(output), meta["source_hash"], recipe, target, meta["note_count"]]

    with ThreadPoolExecutor(max_workers=3) as executor:
        rows = list(executor.map(prepare, candidates))
    manifest = directory / "cases.tsv"
    manifest.write_text("\n".join("\t".join(row) for row in rows)+"\n", encoding="utf-8-sig")
    print(f"Prepared {len(rows)} real packaged recipe artifacts.", flush=True)
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts" / "midi-direct-native-test")
    parser.add_argument("--engine", type=Path)
    parser.add_argument("--fixture", type=Path, default=ROOT / "artifacts" / "midi_engine_validation" / "three_voice.mid")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / "result.json").write_text(json.dumps({"passed":False,"state":"running"}), encoding="utf-8")
    (args.out / "result.log").write_text("RUNNING: native MIDI bridge validation\n", encoding="utf-8")
    case_path = packaged_cases(args.engine.resolve(), args.fixture.resolve(), args.out.resolve()/"packaged-output") if args.engine else None
    main_text = MAIN.read_text(encoding="utf-8-sig")
    bridge_text = BRIDGE.read_text(encoding="utf-8-sig")
    profile_text = (ROOT / "Lyrio" / "GameProfiles.ahk").read_text(encoding="utf-8-sig")
    ensemble_text = (ROOT / "Lyrio" / "EnsembleScore.ahk").read_text(encoding="utf-8-sig")
    human_text = (ROOT / "Lyrio" / "HumanPerformance.ahk").read_text(encoding="utf-8-sig")
    playback_text = (ROOT / "Lyrio" / "HumanPlayback.ahk").read_text(encoding="utf-8-sig")
    available = functions(ensemble_text) | functions(profile_text) | functions(main_text) | functions(human_text) | functions(playback_text)
    selected = {}
    pending = list(ROOT_FUNCTIONS)
    # Actual game dispatch, note scheduler and Listen stop labels.
    labels = [
        label_block(main_text, "func_hotkey_play", r"^no_midi_device_warning\("),
        label_block(main_text, "genshin_main", r"^GuiDropFiles\("),
        label_block(main_text, "func_btn_listen_stop", r"^func_btn_listen:"),
    ]
    for source in [bridge_text, *labels]:
        pending.extend(name for name in re.findall(r"\b([A-Za-z_]\w*)\s*\(", unquoted(source)) if name in available)
    while pending:
        name = pending.pop()
        if name in STUBBED or name in selected:
            continue
        if name not in available:
            raise ValueError(f"Required production function missing: {name}")
        selected[name] = available[name]
        pending.extend(callee for callee in re.findall(r"\b([A-Za-z_]\w*)\s*\(", unquoted(selected[name])) if callee in available)

    for name, code in selected.items():
        if re.search(r"(?mi)^\s*(Send(?:Input|Event|Play|Raw)?|ControlSend|WinActivate|Run|RunWait)\b(?!\s*[:=(.])", unquoted(code)):
            raise ValueError(f"Unsafe effect not isolated in {name}")

    manifest = {
        "human_model_sha256": hashlib.sha256(human_text.encode()).hexdigest(),
        "human_playback_sha256": hashlib.sha256(playback_text.encode()).hexdigest(),
        "main_sha256": hashlib.sha256(main_text.encode()).hexdigest(),
        "bridge_sha256": hashlib.sha256(bridge_text.encode()).hexdigest(),
        "profiles_sha256": hashlib.sha256(profile_text.encode()).hexdigest(),
        "ensemble_score_sha256": hashlib.sha256(ensemble_text.encode()).hexdigest(),
        "music_sha256": hashlib.sha256((ROOT / "Lyrio" / "lib" / "Music.ahk").read_bytes()).hexdigest(),
        "actual_functions": sorted(selected), "stubbed_boundaries": sorted(STUBBED),
        "actual_labels": ["func_hotkey_play/func_start_play_dispatch", "genshin_main", "func_btn_listen_stop"],
        "packaged_engine": str(args.engine.resolve()) if args.engine else None,
        "engine_locator_override": bool(args.engine),
        "scope": "numeric bridge, actual player logic; fake key/MIDI sink; no real game/config touched",
    }
    # Foreground input is fixed in the isolated test, so concurrently used apps
    # cannot change scheduler results. No real window is activated or targeted.
    def isolate_foreground(code: str) -> str:
        return re.sub(r"\b(WinActive|WinExist)\(", lambda match: "test_"+match[1]+"(", code)
    selected = {name: isolate_foreground(code) for name, code in selected.items()}
    labels = [isolate_foreground(code) for code in labels]
    (args.out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    with tempfile.TemporaryDirectory(prefix="lyrio-midi-native-test-") as temporary:
        temporary = Path(temporary)
        source_hash, _ = build_fixture(temporary / "valid.events")
        (temporary / "source.bin").write_bytes(b"isolated MIDI bridge fixture")
        template = TEMPLATE.read_text(encoding="utf-8-sig")
        template = template.replace("__SOURCE_HASH__", source_hash)
        template = template.replace("__ACTUAL_FUNCTIONS__", "\n\n".join(selected.values()))
        template = template.replace("__ACTUAL_LABELS__", "\n\n".join(labels))
        if args.engine:
            original_locator = functions(bridge_text)["midi_direct_engine"]
            isolated_bridge = bridge_text.replace(original_locator, 'midi_direct_engine()\n{\n global test_engine\n return {command:midi_q(test_engine), path:test_engine}\n}', 1)
            isolated_path = temporary / "bridge-under-test.ahk"
            isolated_path.write_text(isolated_bridge, encoding="utf-8-sig")
            (args.out / "bridge-under-test.ahk").write_text(isolated_bridge, encoding="utf-8-sig")
            template = template.replace("__BRIDGE__", str(isolated_path))
        else:
            template = template.replace("__BRIDGE__", str(BRIDGE))
        template = template.replace("__MUSIC__", str(ROOT / "Lyrio" / "lib" / "Music.ahk"))
        script = temporary / "test.ahk"
        script.write_text(template, encoding="utf-8-sig")
        print(f"Native harness: {script}", flush=True)
        # Keep a reviewable generated snapshot, but execute only in the temporary cwd.
        (args.out / "harness-snapshot.ahk").write_text(template, encoding="utf-8-sig")
        command = [str(ROOT / "Lyrio" / "ahk_compiler" / "AutoHotkeyU64.exe"), "/ErrorStdOut", str(script), sys.executable, str(args.engine.resolve()) if args.engine else "", str(case_path) if case_path else "", str(args.fixture.resolve()) if args.engine else ""]
        try:
            proc = subprocess.run(command, cwd=temporary, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=45)
        except subprocess.TimeoutExpired as error:
            details = "TIMEOUT: native MIDI bridge test exceeded 45 seconds\n"
            details += error.stdout.decode("utf-8",errors="replace") if isinstance(error.stdout,bytes) else error.stdout or ""
            (args.out / "result.log").write_text(details, encoding="utf-8")
            (args.out / "result.json").write_text(json.dumps({"passed":False,"exit_code":124,"state":"timeout"}), encoding="utf-8")
            print(details, end="")
            return 1
        output = proc.stdout + proc.stderr
        (args.out / "result.log").write_text(output, encoding="utf-8")
        print(output, end="")
        (args.out / "result.json").write_text(json.dumps({"exit_code": proc.returncode, "passed": proc.returncode == 0 and "PASS: native MIDI bridge" in output}, indent=2))
        return 0 if proc.returncode == 0 and "PASS: native MIDI bridge" in output else 1


if __name__ == "__main__":
    raise SystemExit(main())
