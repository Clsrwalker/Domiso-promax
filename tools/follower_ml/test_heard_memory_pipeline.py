"""Real ONNX -> controller -> SQLite -> causal forecast shadow evaluation.

Only synthetic mixes of existing source samples are used. Ground truth is kept
outside inference and used exclusively to score completed EVENT/FORECAST logs.
No audio device, socket, game process or keyboard is opened.
"""
from __future__ import annotations

import argparse
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import tempfile
import time

import numpy as np

from .acoustic_frontend import TemplateBank
from .common import INSTRUMENTS
from .heard_melody import HeardMelodyMemory
from .predictive_memory import HeardMemoryController
from .runtime import FollowerInference, load_runtime_manifest


NOTES = (7, 9, 10, 12, 11, 9, 7, 8, 10, 11, 13, 12, 10, 8, 7, 5,
         7, 9, 8, 6, 7, 10, 12, 9, 7, 8, 11, 10, 9, 7, 5, 7)
BASE_ONSETS = 400 + np.r_[0., np.cumsum(([280, 320, 240, 280, 360, 320, 240, 400]*4)[:31])]


def add_note(audio, bank, instrument, note, onset_ms, gain=.65):
    source = bank.reference_waveform(instrument, note)
    first = round(onset_ms*16)
    count = min(len(source), len(audio)-first)
    if count > 0:
        audio[first:first+count] += source[:count]*gain


class Reporter:
    def __init__(self, clock):
        self.clock = clock
        self.messages = []

    def send(self, kind, *fields):
        self.messages.append({"kind": kind, "published_ms": self.clock[0], "fields": list(fields)})


def copy_database(source, destination):
    with closing(sqlite3.connect(source)) as src, closing(sqlite3.connect(destination)) as dst:
        src.backup(dst)


def library_rows(path):
    with closing(sqlite3.connect(path)) as connection:
        rows = connection.execute("SELECT identity,notes,times FROM phrases").fetchall()
    return [{"phrase_id": identity, "notes": json.loads(notes), "times": json.loads(times)}
            for identity, notes, times in rows]


def evaluate_forecasts(messages, events, notes, onsets, render_delay_ms):
    by_sequence = {event["sequence"]: event for event in events}
    rows = []
    for message in messages:
        if message["kind"] != "FORECAST":
            continue
        epoch, identity, anchor, note, target, send_at, expires, confidence, error, phrase, interval = message["fields"]
        event = by_sequence[anchor]
        # Evaluation annotation only: inference never receives this index.
        index = int(np.searchsorted(onsets, event["capture_ms"], side="right")-1)
        next_index = index+1
        valid = 0 <= index < len(notes)-1
        expected_note = int(notes[next_index]) if valid else -1
        physical = float(onsets[next_index]) if valid else None
        rows.append({"id": identity, "anchor_sequence": anchor, "anchor_truth_index": index,
                     "published_ms": message["published_ms"], "note": note,
                     "expected_next_note": expected_note, "correct_note": valid and note == expected_note,
                     "target_capture_ms": target, "expected_capture_ms": None if physical is None else physical+20,
                     "capture_error_ms": None if physical is None else target-physical-20,
                     "send_at_ms": send_at, "expected_own_onset_ms": send_at+render_delay_ms,
                     "synchronization_error_ms": None if physical is None else send_at+render_delay_ms-physical,
                     "proposal_lead_ms": send_at-message["published_ms"],
                     "matching_error_ms": error, "matching_confidence": confidence/1000,
                     "phrase_id": phrase})
    return rows


def run_phase(bank, manifest, instrument, path, notes, onsets, *, sync, own_render,
              reactive_outputs, render_delay_ms=35.):
    model = load_runtime_manifest(manifest, INSTRUMENTS[instrument])
    inference = FollowerInference(model, acoustic_bank=bank)
    clock = [0.]
    memory = HeardMelodyMemory(path, instrument=INSTRUMENTS[instrument])
    loaded_phrases = memory.state.stored_phrases
    reporter = Reporter(clock)
    controller = HeardMemoryController(memory, reporter, clock_ms=lambda: clock[0])
    controller.control(1, True, True, sync)
    own = (instrument+1) % 3
    length = int(np.ceil((onsets[-1]+5000)/10))*160
    audio = np.zeros(length, np.float32)
    for note, onset in zip(notes, onsets):
        add_note(audio, bank, instrument, int(note), float(onset))
    events = []
    run = longest = 0
    step_cost = []
    own_delays = []
    for offset in range(0, len(audio), 160):
        end = (offset+160)/16
        clock[0] = end
        if end % 100 == 0:
            controller.control(1, True, True, sync)
        started = time.perf_counter_ns()
        event, _ = inference.push(audio[offset:offset+160], frame_end_ms=end)
        controller.tick(inference, end)
        own_delay = controller.own_delay_ms()
        if own_delay is not None:
            own_delays.append(own_delay)
        if event is not None:
            sequence = len(events)+1
            capture = inference.last_event_audio_ms
            controller.observe(event, capture, sequence, inference)
            independent = (event[8] in (0, 1) and event[2] >= .65 and event[3] >= .60
                           and (len(event[5]) == 1 or event[7] >= .10))
            run = run+1 if independent else 0
            longest = max(run, longest)
            events.append({"sequence": sequence, "note": int(event[1]), "capture_ms": capture,
                           "published_ms": end, "confidence": float(event[2]), "attack": float(event[3]),
                           "source": int(event[8]), "margin": float(event[7]),
                           "candidate_count": len(event[5]), "eligible_for_library": independent,
                           "memory_state": controller.state.state,
                           "matched_events": controller.state.matched_events,
                           "memory_confidence": controller.state.confidence})
            if reactive_outputs:
                inference.note_output(event[1], end, 90, own)
                if own_render:
                    add_note(audio, bank, own, event[1], end+render_delay_ms)
            if len(events) >= 128:
                break
        step_cost.append((time.perf_counter_ns()-started)/1e6)
    # Closing creates an independently reloadable SQLite rendition; later
    # phases use a fresh FollowerInference, memory instance and controller.
    forecasts = evaluate_forecasts(reporter.messages, events, notes, onsets, render_delay_ms)
    state_before_close = controller.state
    controller.close()
    messages = reporter.messages
    return {"events": events, "ground_truth": [{"note": int(n), "physical_onset_ms": float(t)} for n,t in zip(notes,onsets)],
            "loaded_phrases": loaded_phrases, "stored_phrases": len(library_rows(path)),
            "longest_independent_event_run": longest, "matched_own_references": inference.echo.matched_total,
            "own_delay_samples": list(controller.delays),
            "stable_own_delay_seen": bool(own_delays),
            "stable_own_delay_min_ms": min(own_delays) if own_delays else None,
            "stable_own_delay_max_ms": max(own_delays) if own_delays else None,
            "forecast_count": len(forecasts), "forecasts": forecasts,
            "correct_forecasts": sum(row["correct_note"] for row in forecasts),
            "all_messages": messages, "storage_error": memory.last_error,
            "final_match_state": state_before_close.state,
            "p95_step_ms": float(np.percentile(step_cost,95)), "max_step_ms": max(step_cost),
            "event_cap_hit": len(events) >= 128}


def run(root, output_dir):
    bank_path = root / "artifacts/f4-optimization-20260915/acoustic_templates.npz"
    manifest = root / "Domiso/follower_runtime/models/manifest.json"
    bank = TemplateBank.load(bank_path)
    sources = [root / "tools/follower_ml" / name for name in
               ("runtime.py", "echo_reference.py", "heard_melody.py", "predictive_memory.py")]
    hashes = {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in sources}
    cases = []
    jitter = np.asarray(([0., 3., -2., 1., -3., 2., 0., -1.]*4))
    varied_times = 400 + (BASE_ONSETS-400)*1.08 + jitter
    with tempfile.TemporaryDirectory(prefix="domiso-memory-pipeline-") as temporary:
        temporary = Path(temporary)
        for instrument, name in enumerate(INSTRUMENTS):
            training = temporary / (name+"_learn.sqlite")
            phase = run_phase(bank, manifest, instrument, training, NOTES, BASE_ONSETS,
                              sync=False, own_render=False, reactive_outputs=False)
            phase["library"] = library_rows(training)
            cases.append({"instrument": name, "case": "first_hearing_pure_peer", **phase})
            queries = [("known_1.08tempo_jitter_with_own", NOTES, True)]
            if name == "Lyre":
                variation = (*NOTES[:24], *((note+4) % 21 for note in NOTES[24:]))
                queries.extend((("known_but_silent_PLAY", NOTES, False),
                                ("unknown_melody_with_own", tuple((note+4)%21 for note in NOTES), True),
                                ("unseen_changed_ending_with_own", variation, True)))
            for case, notes, own_render in queries:
                query_path = temporary / f"{name}_{case}.sqlite"
                copy_database(training, query_path)
                phase = run_phase(bank, manifest, instrument, query_path, notes, varied_times,
                                  sync=True, own_render=own_render, reactive_outputs=True)
                cases.append({"instrument": name, "case": case, **phase})
    issues = []
    for case in cases:
        label = case["instrument"]+" "+case["case"]
        if case["case"] == "first_hearing_pure_peer":
            if case["longest_independent_event_run"] < 12 or case["stored_phrases"] < 1:
                issues.append(label+": actual-model events did not persist a complete phrase")
        elif case["case"] == "known_1.08tempo_jitter_with_own":
            if not case["stable_own_delay_seen"]:
                issues.append(label+": no three stable verified own-render references")
            if not case["forecast_count"]:
                issues.append(label+": no forecast reached the actual controller gates")
            if case["correct_forecasts"] != case["forecast_count"]:
                issues.append(label+": wrong-note forecast")
        elif case["case"] in ("known_but_silent_PLAY", "unknown_melody_with_own") and case["forecast_count"]:
            issues.append(label+": unverified/unknown input forecasted")
        elif case["case"] == "unseen_changed_ending_with_own":
            branch = case["ground_truth"][24]
            mismatch = next((e for e in case["events"]
                             if e["capture_ms"] >= branch["physical_onset_ms"]
                             and e["note"] == branch["note"]), None)
            wrong = [forecast for forecast in case["forecasts"] if not forecast["correct_note"]]
            if (mismatch is None or len(wrong) > 1
                    or any(f["published_ms"] >= mismatch["published_ms"] for f in case["forecasts"])):
                issues.append(label+": continued forecasting after heard divergence")
            for forecast in wrong:
                if not any(message["kind"] == "CANCEL" and message["fields"][1] == forecast["id"]
                           and message["published_ms"] <= mismatch["published_ms"]+10
                           for message in case["all_messages"]):
                    issues.append(label+": initial branch proposal was not cancelled on observation")
        if case["event_cap_hit"] or case["storage_error"]:
            issues.append(label+": event cap or storage error")
    stable_sources = all(hashlib.sha256(path.read_bytes()).hexdigest() == hashes[str(path)] for path in sources)
    return {"scope": "real packaged ONNX plus source-sample synthetic audio; controller sends proposals only to an in-memory reporter; all own sounds come from normal reactive EVENT outputs",
            "source_sha256": hashes, "sources_unchanged_during_run": stable_sources,
            "bank_sha256": hashlib.sha256(bank_path.read_bytes()).hexdigest(),
            "cases": cases, "issues": issues, "ok": not issues and stable_sources,
            "audio_opened": False, "keys_sent": False,
            "variation_boundary": "An unseen changed ending can invalidate an already issued one-note proposal; evaluation preserves it rather than giving the matcher future truth. It must cancel after the observed mismatch, not continue autonomously."}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    report = run(Path(__file__).resolve().parents[2], args.output.parent)
    args.output.write_text(json.dumps(report, indent=2)+"\n", encoding="utf-8")
    for case in report["cases"]:
        print(case["instrument"], case["case"], "events", len(case["events"]),
              "learn-run", case["longest_independent_event_run"], "stored", case["stored_phrases"],
              "own-delay", case["stable_own_delay_min_ms"], "forecasts", case["forecast_count"],
              "correct", case["correct_forecasts"])
    print("issues:", report["issues"])
    if not report["ok"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
