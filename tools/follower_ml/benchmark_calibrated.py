"""Independent round-two F4 calibration/duet benchmark; no game or keyboard I/O.

Calibration sees separate own-only audio and commanded notes/times. Duet stems,
renderer gain/delay, and target annotations are held by the evaluator only.
The original 111-WAV benchmark and its reports are never modified.
"""
from __future__ import annotations

import argparse
import importlib
import inspect
import json
import time
from collections import defaultdict
from pathlib import Path

import numpy as np
from scipy.io import wavfile

from .acoustic_frontend import TemplateBank
from .benchmark_follow import (
    ROOT, aggregate, digest, echo_statistics, event_record, load_runtime,
    match_events, observe_fallbacks, save_json,
)
from .common import HOP_SAMPLES, INSTRUMENTS, SAMPLE_RATE

DEFAULT_OUTPUT = ROOT / "artifacts/f4-optimization-round2-20260915"


def waveform(bank: TemplateBank, instrument: int, note: int, colour: str) -> np.ndarray:
    signal = np.array(bank.reference_waveform(instrument, note), dtype=np.float32, copy=True)
    if colour != "dry":
        coefficient = 0.28 if colour == "room_a" else 0.19
        previous = 0.0
        for index in range(len(signal)):
            previous += coefficient * (float(signal[index]) - previous)
            signal[index] = previous
        signal = np.pad(signal, (0, 1600))
        dry = signal.copy()
        taps = ((27, 0.24), (61, 0.12)) if colour == "room_a" else ((33, 0.19), (73, 0.16))
        for milliseconds, amplitude in taps:
            shift = round(milliseconds * 16)
            signal[shift:] += dry[:-shift] * amplitude
    return signal


def mix_note(audio: np.ndarray, signal: np.ndarray, onset_ms: float, gain: float) -> None:
    start = round(onset_ms * 16)
    if start < 0:
        raise ValueError("fixture cannot start before sample zero")
    count = min(len(signal), len(audio) - start)
    if count > 0:
        audio[start:start + count] += signal[:count] * gain


def generate_corpus(assets: Path, output: Path) -> dict:
    bank = TemplateBank.from_assets(assets)
    cal_dir, test_dir = output / "calibration_recordings", output / "duet_fixtures"
    cal_dir.mkdir(parents=True, exist_ok=True)
    test_dir.mkdir(parents=True, exist_ok=True)
    calibrations, fixtures = [], []
    # Every note gets two independent isolated takes. Tests use different note
    # sequences, onset phases, perturbations and random seeds, not held-out takes
    # masquerading as calibration. This is still the same source sample library.
    for instrument, label in enumerate(INSTRUMENTS):
        longest_ms = max(len(bank.reference_waveform(instrument, note)) for note in range(21)) / 16
        trial_ms = max(3200, int(np.ceil((longest_ms + 700) / 100) * 100))
        for setting, delay_ms, colour in (("dry35", 35, "dry"), ("dry90", 90, "dry"), ("room35", 35, "room_a")):
            calibration_id = f"{label}_{setting}"
            rng = np.random.default_rng(41017 + instrument * 107 + delay_ms + (500 if colour != "dry" else 0))
            order = [int(x) for x in rng.permutation(21)] + [int(x) for x in rng.permutation(21)]
            audio = rng.normal(0, 1e-6, round(len(order) * trial_ms * 16)).astype(np.float32)
            trials = []
            for index, note in enumerate(order):
                start = index * trial_ms
                play_ms = start + 120
                trials.append({"note": note, "play_ms": play_ms, "window_start_ms": start,
                               "window_end_ms": start + trial_ms})
                mix_note(audio, waveform(bank, instrument, note, colour), play_ms + delay_ms, 0.65)
            path = cal_dir / f"{calibration_id}.wav"
            wavfile.write(path, SAMPLE_RATE, audio)
            record = {"id": calibration_id, "wav": path.name, "wav_sha256": digest(path),
                      "instrument_index": instrument, "trials": trials,
                      "synthetic": True, "duration_ms": len(audio) / 16,
                      "description": "Separate synthetic own-only calibration; all21 keys have2 isolated takes. No duet observations used."}
            save_json(path.with_suffix(".json"), record)
            calibrations.append(record)

    scenarios = ("separated", "exact_overlap", "near_2ms", "near_10ms", "near_20ms",
                 "other_timbre_exact", "delay90_calibrated", "delay_jitter", "colour_calibrated",
                 "colour_changed", "own_only", "missed_play_no_sound", "missed_play_peer_same",
                 "gain_became_quiet", "gain_became_loud", "background_noise", "tail_after_peer_stop",
                 "self_without_play_notice")
    for instrument, label in enumerate(INSTRUMENTS):
        for scenario_index, scenario in enumerate(scenarios):
            own_instrument = (instrument + 1) % 3 if scenario == "other_timbre_exact" else instrument
            calibration_setting = "dry90" if scenario == "delay90_calibrated" else (
                "room35" if scenario in ("colour_calibrated", "colour_changed") else "dry35")
            own_delay_ms = 90.0 if scenario == "delay90_calibrated" else 35.0
            own_colour = "room_a" if scenario == "colour_calibrated" else ("room_b" if scenario == "colour_changed" else "dry")
            own_gain = 0.30 if scenario == "gain_became_quiet" else (1.05 if scenario == "gain_became_loud" else 0.65)
            peer = np.zeros(7200 * 16, dtype=np.float32)
            own = np.zeros_like(peer)
            rng = np.random.default_rng(918733 + instrument * 191 + scenario_index * 719)
            noise_scale = 0.005 if scenario == "background_noise" else 0.000015
            noise = rng.normal(0, noise_scale, len(peer)).astype(np.float32)
            if scenario == "background_noise":
                noise += (0.003 * np.sin(np.arange(len(peer)) * 2 * np.pi * 91 / SAMPLE_RATE)).astype(np.float32)
            notes = (9, 9, 12, 12, 5, 5, 9)
            gap = 120 if scenario in ("delay90_calibrated", "delay_jitter") else 227.5
            targets, commands, render_truth = [], [], []
            for index, note in enumerate(notes):
                peer_onset_ms = 307.375 + index * gap
                target = {"note": note, "onset_ms": peer_onset_ms}
                if scenario != "own_only":
                    targets.append(target)
                    mix_note(peer, waveform(bank, instrument, note, "dry"), peer_onset_ms, 0.65)
                relative_ms = 75.0
                if scenario in ("exact_overlap", "other_timbre_exact", "missed_play_peer_same"):
                    relative_ms = 0.0
                elif scenario.startswith("near_"):
                    relative_ms = float(scenario.split("_")[1][:-2])
                elif scenario == "delay90_calibrated":
                    relative_ms = 130.0
                play_ms = peer_onset_ms + relative_ms - own_delay_ms
                jitter = (-6, 0, 8, -3, 5, -8, 2)[index] if scenario == "delay_jitter" else 0
                own_onset_ms = play_ms + own_delay_ms + jitter
                command_note = (note + 3) % 21 if scenario == "missed_play_no_sound" else note
                if scenario != "self_without_play_notice":
                    commands.append({"note": command_note, "timestamp_ms": play_ms, "duration_ms": 90,
                                     "instrument_index": own_instrument})
                rendered = scenario not in ("missed_play_no_sound", "missed_play_peer_same")
                if rendered:
                    mix_note(own, waveform(bank, own_instrument, note, own_colour), own_onset_ms, own_gain)
                render_truth.append({"note": note, "actual_onset_ms": own_onset_ms, "rendered": rendered,
                                     "instrument_index": own_instrument, "gain": own_gain, "colour": own_colour})
            if scenario == "tail_after_peer_stop":
                for index, note in enumerate((9, 12, 9)):
                    play_ms = 3100 + index * 260
                    commands.append({"note": note, "timestamp_ms": play_ms, "duration_ms": 90,
                                     "instrument_index": own_instrument})
                    mix_note(own, waveform(bank, own_instrument, note, own_colour), play_ms + own_delay_ms, own_gain)
            fixture_id = f"{label}_{scenario}"
            path = test_dir / f"{fixture_id}.wav"
            wavfile.write(path, SAMPLE_RATE, peer + own + noise)
            np.savez_compressed(path.with_suffix(".stems.npz"), peer=peer, own=own, noise=noise)
            record = {"id": fixture_id, "group": scenario, "instrument": label,
                      "own_instrument_index": own_instrument, "targets": targets,
                      "play_commands": sorted(commands, key=lambda x: x["timestamp_ms"]),
                      "calibration_id": f"{INSTRUMENTS[own_instrument]}_{calibration_setting}",
                      "wav": path.name, "wav_sha256": digest(path),
                      "stems": path.with_suffix(".stems.npz").name,
                      "duration_ms": len(peer) / 16, "peer_stopped_ms": targets[-1]["onset_ms"] + 180 if targets else 0,
                      "synthetic": True, "render_truth_evaluator_only": render_truth}
            save_json(path.with_suffix(".json"), record)
            fixtures.append(record)
    manifest = {"format": 1, "calibrations": calibrations, "fixtures": fixtures,
                "asset_manifest_sha256": digest(assets / "manifest.json"),
                "warning": "Synthetic same-library data only. Calibration receives own-only clips+PLAY windows. Renderer/stem truth is never supplied to inference."}
    save_json(output / "corpus.json", manifest)
    return manifest


def build_profiles(module: object, corpus: dict, bank: object, output: Path) -> tuple[dict, list[dict]]:
    calibration_module = importlib.import_module(module.__package__ + ".self_calibration")
    profiles, summaries = {}, []
    target_dir = output / "derived_profiles"
    target_dir.mkdir(exist_ok=True)
    for record in corpus["calibrations"]:
        path = output / "calibration_recordings" / record["wav"]
        if digest(path) != record["wav_sha256"]:
            raise ValueError(f"calibration recording changed: {path}")
        sample_rate, audio = wavfile.read(path)
        trials = [calibration_module.CalibrationTrial(**row) for row in record["trials"]]
        profile = calibration_module.build_calibration(audio, sample_rate, record["instrument_index"], trials, bank,
                   own_only=True, metadata={"id": record["id"], "source": "synthetic own-only calibration recording"})
        profile.save(target_dir / record["id"])
        profiles[record["id"]] = profile
        notes = []
        for note in range(21):
            learned = profile.get(note)
            if learned is not None:
                notes.append({"note": note, "delay_ms": float(learned.delay_ms),
                              "confidence": float(learned.confidence), "repetitions": int(learned.repetitions)})
        summaries.append({"id": record["id"], "accepted_notes": len(notes), "notes": notes})
    save_json(output / "calibration_summary.json", summaries)
    return profiles, summaries


def evaluate_one(module: object, bank: object, profile: object | None, fixture: dict,
                 output: Path, manifest: Path, *, echo_config: object | None = None) -> dict:
    path = output / "duet_fixtures" / fixture["wav"]
    if digest(path) != fixture["wav_sha256"]:
        raise ValueError("test recording changed")
    rate, audio = wavfile.read(path)
    if rate != SAMPLE_RATE:
        raise ValueError("expected16kHz")
    kwargs = {"acoustic_bank": bank}
    if echo_config is not None:
        kwargs["echo_config"] = echo_config
    if profile is not None:
        kwargs["self_calibration"] = profile
    follower = module.FollowerInference(module.load_runtime_manifest(manifest, fixture["instrument"]), **kwargs)
    observe_fallbacks(follower)
    events, costs = [], []
    residual = np.zeros_like(audio)
    commands = fixture["play_commands"]
    command_index = 0
    for offset in range(0, len(audio), HOP_SAMPLES):
        end_ms = (offset + HOP_SAMPLES) / 16
        while command_index < len(commands) and commands[command_index]["timestamp_ms"] <= end_ms:
            command = commands[command_index]
            follower.note_output(command["note"], command["timestamp_ms"], command["duration_ms"],
                                 instrument_index=command["instrument_index"])
            command_index += 1
        started = time.perf_counter_ns()
        event, _reported_us = follower.push(audio[offset:offset + HOP_SAMPLES], frame_end_ms=end_ms)
        costs.append((time.perf_counter_ns() - started) / 1000)
        residual[offset:offset + HOP_SAMPLES] = follower.last_echo_evidence.residual
        if event is not None:
            events.append(event_record(follower, event, end_ms))
    with np.load(output / "duet_fixtures" / fixture["stems"]) as stems:
        peer, own, noise = stems["peer"], stems["own"], stems["noise"]
    ideal = peer + noise
    error_energy = float(np.sum((residual.astype(np.float64) - ideal) ** 2))
    peer_energy = float(np.sum(peer.astype(np.float64) ** 2))
    own_energy = float(np.sum(own.astype(np.float64) ** 2))
    # Score waveform error jointly with selected events. A clean residual alone
    # does not establish note/onset accuracy; peer projection alone can reward
    # leftover own energy when both use the identical waveform.
    projection = float(np.sum((residual.astype(np.float64) - noise) * peer) / peer_energy) if peer_energy > 1e-10 else None
    return {"id": fixture["id"], "group": fixture["group"], "instrument": fixture["instrument"],
            "duration_ms": fixture["duration_ms"], "diagnostic_only": False,
            "wav_sha256": fixture["wav_sha256"], "calibration_id": fixture["calibration_id"] if profile is not None else None,
            "target_count": len(fixture["targets"]), "predicted_count": len(events), "events": events,
            "strict_60ms": match_events(events, fixture["targets"], 60),
            "relaxed_120ms": match_events(events, fixture["targets"], 120),
            "events_after_peer_stopped": sum(e["decision_ms"] > fixture["peer_stopped_ms"] for e in events),
            "events_more_than_1s_after_peer_stopped": sum(e["decision_ms"] > fixture["peer_stopped_ms"] + 1000 for e in events),
            "mean_full_push_us": float(np.mean(costs)), "p99_full_push_us": float(np.percentile(costs, 99)),
            "echo": echo_statistics(follower),
            "waveform": {"error_energy": error_energy, "peer_energy": peer_energy, "own_energy": own_energy,
                         "error_relative_to_peer": float(np.sqrt(error_energy / peer_energy)) if peer_energy > 1e-10 else None,
                         "error_relative_to_own": float(np.sqrt(error_energy / own_energy)) if own_energy > 1e-10 else None,
                         "peer_projection_ratio": projection}}


def report_table(output: Path) -> None:
    lines = ["# Round2: independent calibration and duet evaluation", "",
             "Calibration is derived from separate own-only synthetic recordings containing two isolated takes of every key. Inference receives those learned profiles and PLAY commands; duet truth, source gain/delay and isolated stems are evaluator-only. All source samples still come from the training library; these results do not establish live-game accuracy.", "",
             "The same54 mixed WAV files are used for v1 and calibrated runtime. Only selected event[1] is scored, with one-to-one pitch matching and causal hop-end latency. Error relative to own measures RMS(residual − peer − noise)/RMS(own); lower is better. It is reported together with event accuracy to avoid treating waveform cancellation alone as success.", "",
             "| Runtime | Scenario | TP | FP | FN | F1 | p95 ms | Error/own |", "|---|---|---:|---:|---:|---:|---:|---:|"]
    for label in ("v1", "calibrated"):
        path = output / f"{label}_results.json"
        if not path.exists():
            continue
        report = json.loads(path.read_text(encoding="utf-8"))
        for group, rows in report["groups"].items():
            m = rows["metrics"]["strict_60ms"]
            fmt = lambda v: f"{v:.3f}" if v is not None else "n/a"
            lines.append(f"| {label} | {group} | {m['tp']} | {m['fp']} | {m['fn']} | {fmt(m['f1'])} | {fmt(m['p95_latency_ms'])} | {fmt(rows['error_relative_to_own'])} |")
    lines += ["", "Stale gain, changed room colour, missing render and missing PLAY notification are explicit stress tests. Identical waveform/onset with unknown execution success remains ambiguous even with a calibrated gain; the corpus includes that counterexample. No score targets are supplied to the runtime."]
    (output / "ROUND2_REPORT.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets", type=Path, default=ROOT / "artifacts/follower_ml/assets")
    parser.add_argument("--manifest", type=Path, default=ROOT / "Domiso/follower_runtime/models/manifest.json")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--v1", type=Path, default=DEFAULT_OUTPUT / "v1_source/runtime.py")
    parser.add_argument("--runtime", type=Path, default=ROOT / "tools/follower_ml/runtime.py")
    parser.add_argument("--mode", choices=("v1", "calibrated", "both"), default="both")
    parser.add_argument("--generate-only", action="store_true")
    parser.add_argument("--regenerate", action="store_true")
    parser.add_argument("--case", default="")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    corpus_file = args.output / "corpus.json"
    corpus = generate_corpus(args.assets, args.output) if args.regenerate or not corpus_file.exists() else json.loads(corpus_file.read_text(encoding="utf-8"))
    if args.generate_only:
        print(json.dumps({"calibration_recordings": len(corpus["calibrations"]), "duet_fixtures": len(corpus["fixtures"])}))
        return 0
    selected = [fixture for fixture in corpus["fixtures"] if args.case in fixture["id"]]
    for label in (("v1", "calibrated") if args.mode == "both" else (args.mode,)):
        module = load_runtime(args.v1 if label == "v1" else args.runtime, label, args.output)
        bank = importlib.import_module(module.__package__ + ".acoustic_frontend").TemplateBank.from_assets(args.assets)
        profiles, summary = build_profiles(module, corpus, bank, args.output) if label == "calibrated" else ({}, [])
        rows = [evaluate_one(module, bank, profiles.get(fixture["calibration_id"]), fixture, args.output, args.manifest) for fixture in selected]
        grouped = defaultdict(list)
        for row in rows:
            grouped[row["group"]].append(row)
        groups = {}
        for group, values in grouped.items():
            error = sum(row["waveform"]["error_energy"] for row in values)
            own = sum(row["waveform"]["own_energy"] for row in values)
            groups[group] = {"metrics": aggregate(values), "error_relative_to_own": float(np.sqrt(error / own)) if own > 1e-10 else None}
        report = {"runtime": label, "source_snapshot": module._benchmark_snapshot,
                  "source_hashes": module._benchmark_source_hashes, "corpus_sha256": digest(corpus_file),
                  "calibration_summary": summary, "total": aggregate(rows), "groups": groups, "fixtures": rows}
        save_json(args.output / f"{label}{'_diagnostic' if args.case else ''}_results.json", report)
        print(json.dumps({"runtime": label, "summary": report["total"]}, indent=2), flush=True)
    if not args.case:
        report_table(args.output)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
