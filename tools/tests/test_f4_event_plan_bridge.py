"""Real Python EVENT serialization through real AHK follow decisions to plans.

No device, actual UDP socket, game window, main application, or physical key
output is opened. The reporter's socket transport is an in-memory sink. The
AHK model receiver, follow decisions, plan creation and key mapping are copied
unmodified from production at test time; only effect/clock/log boundaries are
replaced. This verifies the bridge after recognition, not acoustic recognition.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from tools.follower_ml.runtime import UdpReporter
from run_midi_direct_self_test import functions, unquoted

STUBBED = {"ensemble_live_io_emit", "ensemble_clock_now_ms", "log_write",
           "ensemble_live_extract_energies", "ensemble_timbre_match"}
ROOT_FUNCTIONS = ["ensemble_model_receive_event", "ensemble_model_reset_session_metrics",
                  "ensemble_follow_init", "ensemble_follow_analyze", "ensemble_piano_key_for_note",
                  "ensemble_score_snapshot_refresh", "ensemble_follow_start"]


class PacketSink:
    def __init__(self):
        self.packets = []

    def setblocking(self, _):
        pass

    def sendto(self, data, address):
        assert address == ("127.0.0.1", 1)
        self.packets.append(data)
        return len(data)


def payloads():
    sink = PacketSink()
    with patch("tools.follower_ml.runtime.socket.socket", return_value=sink):
        reporter = UdpReporter("127.0.0.1", 1, "isolated-plan-test", 2)
    session = {"bpm": 120.0, "bpm_confidence": 0.83, "predicted_note": -1,
               "prediction_confidence": 0.0, "prediction_order": 0, "learned_events": 0,
               "rejected_events": 0, "repeat_hits": 0, "cluster_drops": 0,
               "hold_ms": 188.0, "prior_applied": 0, "rapid_drops": 0, "separated_events": 0}

    def event(note, capture, confidence=.91, attack=.95, candidates=None, margin=.70):
        # Actual nine-field decoder contract; actual reporter performs all wire
        # ordering, scaling, rounding, candidate serialization and sequencing.
        candidates = candidates or ((note, confidence),)
        reporter.event((1 << note, note, confidence, attack, sum(1 << n for n, _ in candidates),
                        tuple(n for n, _ in candidates), tuple(s for _, s in candidates), margin, 0),
                       capture, 734.6, session)

    for note in range(21):
        event(note, 100000 + note*1000)
    event(20, 120120)
    event(9, 121000, confidence=.50, attack=.55)
    event(8, 122000, attack=.49)
    event(7, 123000)
    event(7, 124000)
    event(7, 125000)
    # Logged wrong-note shapes: score reference formerly changed U20 -> J13,
    # and an ambiguous N5 candidate into the unrelated score's Q14.
    event(20, 200000)
    event(5, 202000, confidence=.64, attack=.92, candidates=((5, .64), (14, .61)), margin=.03)
    # A successful output boundary does not prove audible sound. Each first
    # event is recorded by the silent sink; its cross-octave peer must survive.
    for note in range(7):
        event(note, 210000+note*1000)
        event(note+7, 210100+note*1000, confidence=.76, attack=.88,
              candidates=((note+7, .76), (note, .60)), margin=.08)
    assert len(sink.packets) == 43
    return b"\n".join(sink.packets) + b"\n"


def production_closure(snapshot=None):
    all_functions = {}
    for path in [*sorted((ROOT / "Lyrio").glob("Ensemble*.ahk")), ROOT / "Lyrio/F4Memory.ahk"]:
        for name, body in functions(path.read_text(encoding="utf-8-sig")).items():
            if name in all_functions:
                raise AssertionError(f"Duplicate production function {name}")
            all_functions[name] = (path, body)
    if snapshot:
        for name, item in json.loads(snapshot.read_text(encoding="utf-8")).items():
            all_functions[name] = (Path(item["path"]), item["body"])
    needed, todo = {}, ROOT_FUNCTIONS.copy()
    while todo:
        name = todo.pop()
        if name in needed or name in STUBBED:
            continue
        path, body = all_functions[name]
        clean = unquoted(body)
        # Fail closed if a future dependency adds physical effects. No production
        # SendEvent/emitter or device code may enter this independent harness.
        if re.search(r"(?mi)^\s*(?:Send\w*|Run\w*|SetTimer|ControlSend|PostMessage|WinActivate)\s*[, ]", clean):
            raise AssertionError(f"Physical effect in selected production function {name}")
        if re.search(r"\b(?:DllCall|ComObjCreate)\s*\(", clean):
            raise AssertionError(f"Native effect in selected production function {name}")
        needed[name] = (path, body)
        todo.extend(re.findall(r"\b(ensemble_\w+|f4_memory_\w+|log_write)\s*\(", clean))
    assert "ensemble_live_io_emit" not in needed
    return needed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts/f4-event-plan-bridge-20260916")
    parser.add_argument("--function-snapshot", type=Path,
                        help="Optional saved pre-fix functions to prove regression sensitivity; default uses current production")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    wire = payloads()
    needed = production_closure(args.function_snapshot)
    template = Path(__file__).with_name("f4_event_plan_self_test.ahk").read_text(encoding="utf-8-sig")
    script = template.replace("; __PRODUCTION_FUNCTIONS__", "\n\n".join(body for _, body in needed.values()))
    (args.out / "serialized-events.txt").write_bytes(wire)
    with tempfile.TemporaryDirectory(prefix="lyrio-f4-event-plan-") as tmp:
        temporary = Path(tmp)
        target = temporary / "f4_event_plan.ahk"
        target.write_text(script, encoding="utf-8-sig")
        data = temporary / "events.txt"
        data.write_bytes(wire)
        plans = temporary / "plans.tsv"
        process = subprocess.run([str(ROOT / "Lyrio/ahk_compiler/AutoHotkeyU64.exe"), "/ErrorStdOut",
                                  str(target), str(data), str(plans)],
                                 cwd=temporary, capture_output=True, timeout=15,
                                 creationflags=subprocess.CREATE_NO_WINDOW)
        output = (process.stdout+process.stderr).decode("utf-8-sig", errors="replace")
        plan_text = plans.read_text(encoding="utf-8-sig") if plans.exists() else ""
    result = {"passed": process.returncode == 0 and output.startswith("PASS:"),
              "scope": "production Python EVENT serializer -> AHK receiver -> live follow decision -> sendable key plan",
              "limitations": "No live capture, ONNX inference, real UDP receive/READY, or actual key delivery tested.",
              "output": output, "event_packets": len(wire.splitlines()),
              "plans": [line.split("\t") for line in plan_text.splitlines()],
              "stubbed_boundaries": sorted(STUBBED),
              "function_snapshot": str(args.function_snapshot) if args.function_snapshot else None,
              "production_functions": {name: {"path": str(path.relative_to(ROOT)),
                  "sha256": hashlib.sha256(body.encode("utf-8")).hexdigest()} for name, (path, body) in needed.items()},
              "python_runtime_sha256": hashlib.sha256((ROOT / "tools/follower_ml/runtime.py").read_bytes()).hexdigest()}
    (args.out / "result.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
    (args.out / "plans.tsv").write_text(plan_text, encoding="utf-8")
    print(output, end="")
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
