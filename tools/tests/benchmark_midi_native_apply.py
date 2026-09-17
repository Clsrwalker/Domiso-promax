"""Measure actual MIDI stage/commit with real score-follow snapshot and analysis."""
from __future__ import annotations

import json
import re
import subprocess
import tempfile
from pathlib import Path

import run_midi_direct_self_test as harness


def main() -> int:
    output = harness.ROOT / "artifacts" / "midi-native-apply-benchmark"
    output.mkdir(parents=True, exist_ok=True)
    main_text = harness.MAIN.read_text(encoding="utf-8-sig")
    bridge = harness.BRIDGE.read_text(encoding="utf-8-sig")
    profiles = (harness.ROOT / "Domiso" / "GameProfiles.ahk").read_text(encoding="utf-8-sig")
    ensemble = (harness.ROOT / "Domiso" / "EnsembleScore.ahk").read_text(encoding="utf-8-sig")
    available = harness.functions(ensemble) | harness.functions(profiles) | harness.functions(main_text)
    stubs = harness.STUBBED - {"analyseNotes", "ensemble_score_snapshot_refresh"}
    selected, pending = {}, harness.ROOT_FUNCTIONS + ["analyseNotes", "ensemble_score_snapshot_refresh"]
    labels = [harness.label_block(main_text, "func_hotkey_play", r"^no_midi_device_warning\("),
              harness.label_block(main_text, "genshin_main", r"^GuiDropFiles\("),
              harness.label_block(main_text, "func_btn_listen_stop", r"^func_btn_listen:")]
    for text in [bridge, *labels]:
        pending += [n for n in re.findall(r"\b([A-Za-z_]\w*)\s*\(", harness.unquoted(text)) if n in available]
    while pending:
        name = pending.pop()
        if name in stubs or name in selected:
            continue
        selected[name] = available[name]
        pending += [n for n in re.findall(r"\b([A-Za-z_]\w*)\s*\(", harness.unquoted(selected[name])) if n in available]
    template = harness.TEMPLATE.read_text(encoding="utf-8-sig")
    template_functions = harness.functions(template)
    for name in ("analyseNotes", "ensemble_score_snapshot_refresh"):
        if name in template_functions:
            template = template.replace(template_functions[name], "")
    start = template.index("assert(midi_direct_hash(")
    end = template.index("for _, failure in failures")
    benchmark = '''
for _, count in [10000,50000]
{
    midi_direct_notes := [], midi_direct_tempos := [{delay:0,beatMs:500}]
    pitches := [60,64,48,67,52,72], voices := ["A","B","C"]
    Loop, %count%
    {
        start := (A_Index-1)*40
        midi_direct_notes.Push({start:start,end:start+120,pitch:pitches[Mod(A_Index-1,6)+1],velocity:90,voice:voices[Mod(A_Index-1,3)+1]})
    }
    midi_direct_meta := {duration_ms:start+220,layout:"genshin"}
    overall := A_TickCount
    ok := midi_direct_apply_events()
    FileAppend, % "BENCH notes=" count " ok=" ok " stage_ms=" midi_direct_apply_stage_ms " commit_ms=" midi_direct_apply_commit_ms " total_ms=" (A_TickCount-overall) " follow_events=" ensemble_score_events.Length() "`n", *
}
'''
    template = template[:start] + benchmark + template[end:]
    template = template.replace("__ACTUAL_FUNCTIONS__", "\n\n".join(selected.values()))
    template = template.replace("__ACTUAL_LABELS__", "\n\n".join(labels))
    template = template.replace("__BRIDGE__", str(harness.BRIDGE)).replace("__MUSIC__", str(harness.ROOT/"Domiso"/"lib"/"Music.ahk"))
    template += "\nlog_write(text, level:=1) {\n}\n"
    (output/"harness.ahk").write_text(template, encoding="utf-8-sig")
    with tempfile.TemporaryDirectory(prefix="domiso-native-benchmark-") as directory:
        path = Path(directory)/"benchmark.ahk"
        path.write_text(template, encoding="utf-8-sig")
        result = subprocess.run([str(harness.ROOT/"Domiso"/"ahk_compiler"/"AutoHotkeyU64.exe"), "/ErrorStdOut", str(path)], cwd=directory,
                                capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=55)
        (output/"result.log").write_text(result.stdout+result.stderr, encoding="utf-8")
        print(result.stdout+result.stderr, end="")
        rows = []
        for line in result.stdout.splitlines():
            if line.startswith("BENCH "):
                rows.append({k:int(v) for k,v in (part.split("=") for part in line.split()[1:])})
        (output/"result.json").write_text(json.dumps(rows, indent=2), encoding="utf-8")
        return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
