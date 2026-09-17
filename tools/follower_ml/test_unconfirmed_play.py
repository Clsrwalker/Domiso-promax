"""Real-model offline PLAY/render separation checks. No device or game keys."""
from __future__ import annotations

import argparse
import hashlib
import importlib
import json
import sys
import time
import types
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .common import INSTRUMENTS
from .runtime import FollowerInference, load_runtime_manifest


def mix(audio, bank, instrument, note, onset, gain=.65):
    waveform = bank.reference_waveform(instrument, note)
    first = round(onset * 16)
    count = min(len(audio) - first, len(waveform))
    if count > 0:
        audio[first:first + count] += waveform[:count] * gain


def replay(bank, model, audio, own_instrument, commands=(), feedback=False, render_delay=35):
    follower = FollowerInference(model, acoustic_bank=bank)
    audio = audio.copy()
    commands = sorted(commands, key=lambda row: row[1])
    next_command = 0
    events, costs, active_costs = [], [], []
    for offset in range(0, len(audio), 160):
        end = (offset + 160) / 16
        # A command caused by an event at this hop's end reaches the next hop.
        # Feeding it before its own triggering event would fabricate a mask.
        while next_command < len(commands) and commands[next_command][1] < end:
            note, sent_ms, duration = commands[next_command]
            follower.note_output(note, sent_ms, duration, own_instrument)
            next_command += 1
        started = time.perf_counter()
        event, _ = follower.push(audio[offset:offset + 160], frame_end_ms=end)
        elapsed = (time.perf_counter() - started) * 1000
        costs.append(elapsed)
        if follower.echo.references:
            active_costs.append(elapsed)
        if event is not None:
            events.append({"note": int(event[1]), "decision_ms": end,
                           "captured_ms": follower.last_event_audio_ms})
            if feedback:
                follower.note_output(event[1], end, 90, own_instrument)
                mix(audio, bank, own_instrument, event[1], end + render_delay)
            if len(events) >= 64:
                break
    return {"events": events, "matched": follower.echo.matched_total,
            "unmatched": follower.echo.unmatched_total,
            "pending": len(follower._pending_echo_events),
            "probe_deferred": getattr(follower, "echo_probe_deferred", None),
            "probe_dropped": getattr(follower, "echo_probe_dropped", None),
            "p95_push_ms": float(np.percentile(costs, 95)),
            "max_push_ms": max(costs),
            "active_p95_push_ms": float(np.percentile(active_costs, 95)) if active_costs else None,
            "active_max_push_ms": max(active_costs) if active_costs else None,
            "event_cap_hit": len(events) >= 64}


def run():
    root = Path(__file__).resolve().parents[2]
    bank = TemplateBank.load(root / "artifacts/f4-optimization-20260915/acoustic_templates.npz")
    manifest = root / "Domiso/follower_runtime/models/manifest.json"
    rows = []
    for instrument, name in enumerate(INSTRUMENTS):
        model = load_runtime_manifest(manifest, name)
        peer = np.zeros(8 * 16000, np.float32)
        for note, onset in ((9, 400), (9, 520), (12, 1400), (12, 1520)):
            mix(peer, bank, instrument, note, onset)
        baseline = replay(bank, model, peer, instrument)
        rows.append({"instrument": name, "case": "peer_without_PLAY", **baseline})
        commands = [(event["note"], event["decision_ms"], 210) for event in baseline["events"]]
        for own in (instrument, (instrument + 1) % 3):
            relation = "same" if own == instrument else "different"
            silent = replay(bank, model, peer, own, commands)
            rows.append({"instrument": name, "case": f"silent_PLAY_{relation}",
                         "equivalent": silent["events"] == baseline["events"], **silent})
            silence = replay(bank, model, np.zeros_like(peer), own, [(9, 100, 210)])
            rows.append({"instrument": name, "case": f"silence_{relation}", **silence})
            spaced = np.zeros_like(peer)
            for note, onset in ((9, 400), (9, 850), (12, 1400), (12, 1850)):
                mix(spaced, bank, instrument, note, onset)
            spaced_baseline = replay(bank, model, spaced, own)
            spaced_commands = [(event["note"], event["decision_ms"], 210) for event in spaced_baseline["events"]]
            spaced_result = replay(bank, model, spaced, own, spaced_commands)
            rows.append({"instrument": name, "case": f"silent_PLAY_spaced_{relation}",
                         "equivalent": spaced_result["events"] == spaced_baseline["events"], **spaced_result})
            different_peer = np.zeros_like(peer)
            for note, onset in ((9, 400), (12, 520), (5, 1400)):
                mix(different_peer, bank, instrument, note, onset)
            independent = replay(bank, model, different_peer, own, feedback=True, render_delay=90)
            rows.append({"instrument": name, "case": f"feedback_independent_pitch_{relation}_delay90",
                         "after_3s": sum(event["decision_ms"] > 3000 for event in independent["events"]),
                         **independent})
            for delay in (35, 90):
                own_audio = np.zeros_like(peer)
                own_commands = []
                for note, onset in ((9, 400), (9, 520), (12, 1400), (12, 1520)):
                    mix(own_audio, bank, own, note, onset)
                    own_commands.append((note, onset - delay, 90))
                result = replay(bank, model, own_audio, own, own_commands)
                rows.append({"instrument": name, "case": f"own_only_{relation}_delay{delay}", **result})
                if delay == 35:
                    unannounced = replay(bank, model, own_audio, own)
                    rows.append({"instrument": name, "case": f"own_without_PLAY_{relation}", **unannounced})
                feedback = replay(bank, model, peer, own, feedback=True, render_delay=delay)
                rows.append({"instrument": name, "case": f"feedback_{relation}_delay{delay}",
                             "after_3s": sum(event["decision_ms"] > 3000 for event in feedback["events"]),
                             **feedback})
    sources = [root / "tools/follower_ml" / name for name in
               ("runtime.py", "echo_reference.py", "reference_capture.py")]
    failures = []
    for row in rows:
        name, events = row["case"], row["events"]
        notes = [event["note"] for event in events]
        if name.startswith(("silence_", "own_only_")) and events:
            failures.append(f"{row['instrument']} {name}: own/silent input emitted {len(events)} events")
        if name.startswith("own_without_PLAY") and not events:
            failures.append(f"{row['instrument']} {name}: no positive model control")
        if name.startswith("silent_PLAY") and name != "silent_PLAY_same" and not row["equivalent"]:
            failures.append(f"{row['instrument']} {name}: silent PLAY changed notes or publication timing")
        if name.startswith("feedback"):
            expected = [9, 12, 5] if "independent_pitch" in name else [9, 9, 12, 12]
            if notes != expected or row["after_3s"] or row["event_cap_hit"]:
                failures.append(f"{row['instrument']} {name}: expected {expected}, got {notes}")
    return {"scope": "offline supplied source timbres; no capture, network, game process or keyboard",
            "source_sha256": {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in sources},
            "cases": rows, "failures": failures, "checks_passed": not failures,
            "known_ambiguity": "silent_PLAY_same rapid repetitions can be indistinguishable from the requested own waveform"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--source-dir", type=Path)
    args = parser.parse_args()
    if args.source_dir:
        package = types.ModuleType("unconfirmed_play_baseline")
        package.__path__ = [str(args.source_dir.resolve()), str(Path(__file__).resolve().parent)]
        sys.modules[package.__name__] = package
        global FollowerInference
        FollowerInference = importlib.import_module(package.__name__ + ".runtime").FollowerInference
    report = run()
    if args.source_dir:
        report["source_sha256"] = {str(path): hashlib.sha256(path.read_bytes()).hexdigest()
                                   for path in args.source_dir.glob("*.py")}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    for row in report["cases"]:
        print(row["instrument"], row["case"], "events", len(row["events"]),
              "notes", [event["note"] for event in row["events"]],
              "matched", row["matched"], "equivalent", row.get("equivalent"),
              "after3s", row.get("after_3s"), "p95", round(row["p95_push_ms"], 3))
    if not args.source_dir:
        assert report["checks_passed"], report["failures"]


if __name__ == "__main__":
    main()
