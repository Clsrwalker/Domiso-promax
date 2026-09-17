"""Reproducible, offline F4 melody-event comparison (never sends game keys).

The WAV and JSON pairs are synthetic mixtures of the existing game-note assets,
not recordings of a multiplayer game. Both runtimes read exactly the same WAV;
PLAY commands are a fixed, annotated schedule independent of model decisions.
Only event[1], the note actually selected as melody, is scored. Event[0]'s chord
mask is deliberately ignored. Timestamps are causal audio-hop END times.

Run from the repository root, e.g.::

    python -m tools.follower_ml.benchmark_follow --runtimes baseline

The preserved baseline must exist before changing runtime.py. It is never
overwritten by this script. No score guide or oracle melody is given to either
runtime. The template bank (when enabled) sees the common asset library only.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib
import importlib.util
import inspect
import json
import sys
import time
from collections import defaultdict
from pathlib import Path
from types import ModuleType

import numpy as np
from scipy.io import wavfile

from .common import HOP_SAMPLES, INSTRUMENTS, NOTE_COUNT, SAMPLE_RATE
from .dataset import AssetBank, SyntheticFollowerDataset

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT = ROOT / "artifacts" / "f4-optimization-20260915"


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save_json(path: Path, value: object) -> None:
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def note_event(note: int, onset_ms: float, instrument: int, gain: float = 0.65) -> dict:
    return {"note": note, "onset_ms": float(onset_ms), "instrument": instrument, "gain": gain}


def render_events(bank: AssetBank, events: list[dict], duration_ms: float) -> np.ndarray:
    audio = np.zeros(round(duration_ms * SAMPLE_RATE / 1000), dtype=np.float32)
    for event in events:
        asset = bank.get(event["instrument"], event["note"])
        # AssetBank.onset is the annotated acoustic onset, not a note/key command.
        signal = asset.samples[asset.onset:].copy() * event["gain"]
        if event.get("lowpass"):
            # Held-out colouration; do not apply it to the prototype's bank.
            coefficient = 0.28
            previous = 0.0
            for index in range(signal.size):
                previous += coefficient * (float(signal[index]) - previous)
                signal[index] = previous
        if event.get("reverb"):
            dry = signal.copy()
            for delay_ms, gain in ((27, 0.24), (61, 0.12)):
                delay = round(delay_ms * SAMPLE_RATE / 1000)
                if delay < signal.size:
                    signal[delay:] += dry[:-delay] * gain
        start = round(event["onset_ms"] * SAMPLE_RATE / 1000)
        available = min(signal.size, audio.size - start)
        if available > 0:
            audio[start:start + available] += signal[:available]
    return audio


def write_fixture(directory: Path, name: str, audio: np.ndarray, metadata: dict) -> dict:
    # Float32 WAV avoids unequal quantization in the original regression set.
    path = directory / f"{name}.wav"
    wavfile.write(path, SAMPLE_RATE, audio.astype(np.float32))
    metadata.update({"id": name, "wav": path.name, "sample_rate": SAMPLE_RATE,
                     "duration_ms": len(audio) * 1000 / SAMPLE_RATE,
                     "wav_sha256": digest(path), "synthetic": True,
                     "targets": sorted(metadata["targets"], key=lambda x: x["onset_ms"])})
    save_json(path.with_suffix(".json"), metadata)
    return metadata


def generate_fixtures(assets: Path, directory: Path, sequences: int) -> list[dict]:
    directory.mkdir(parents=True, exist_ok=True)
    bank = AssetBank(assets)
    fixtures: list[dict] = []
    for instrument, label in enumerate(INSTRUMENTS):
        cases: list[tuple[str, list[dict], list[dict], dict]] = []
        cases.append(("isolated", [note_event(n, 200 + i * 380, instrument)
                                  for i, n in enumerate([2, 5, 8, 11, 14, 18])], [], {}))
        cases.append(("sustained", [note_event(9, 200, instrument)], [], {}))
        cases.append(("same_note_120ms", [note_event(9, 200 + i * 120, instrument)
                                         for i in range(12)], [], {}))
        cases.append(("octave_changes", [note_event(n, 200 + i * 180, instrument)
                                         for i, n in enumerate([2, 9, 16, 9, 2, 16, 9, 2])], [], {}))
        melody = [note_event(n, 200 + i * 220, instrument)
                  for i, n in enumerate([9, 10, 12, 11, 9, 8, 10, 9])]
        backing = [note_event(max(0, e["note"] - interval), e["onset_ms"], instrument, 0.24)
                   for e in melody for interval in (4, 7)]
        cases.append(("polyphony", melody, backing, {"role_note": "Target is the louder continuous melodic voice; labels are not supplied to inference."}))
        # Fixed render schedule; follows the peer by 40ms key-send + render delay.
        for name, delay_ms, self_gain, different_timbre, perturb, reference in (
            ("peer_self", 35, 0.65, False, False, "correct"),
            ("self_quiet_delay0", 0, 0.25, False, False, "correct"),
            ("self_loud_delay90", 90, 1.0, False, False, "correct"),
            ("self_coloured_delay55", 55, 0.80, False, True, "correct"),
            ("self_other_timbre", 35, 0.65, True, False, "correct"),
            ("self_wrong_reference", 35, 0.65, True, False, "wrong_instrument"),
            ("self_missing_reference", 35, 0.65, False, False, "missing"),
        ):
            peer = [note_event(n, 200 + i * 120, instrument)
                    for i, n in enumerate([9, 9, 9, 10, 10, 9, 9, 8, 8, 9])]
            actual_self = (instrument + 1) % len(INSTRUMENTS) if different_timbre else instrument
            own, commands = [], []
            for event in peer:
                command_ms = event["onset_ms"] + 40
                own_event = note_event(event["note"], command_ms + delay_ms, actual_self, self_gain)
                own_event.update({"lowpass": perturb, "reverb": perturb})
                own.append(own_event)
                if reference != "missing":
                    commands.append({"note": event["note"], "timestamp_ms": command_ms,
                                     "duration_ms": 90, "instrument_index": instrument if reference == "wrong_instrument" else actual_self})
            # Extra own-only attacks after the peer has stopped challenge feedback rejection.
            for index, note in enumerate((9, 9, 10)):
                command_ms = 1650 + index * 180
                own_event = note_event(note, command_ms + delay_ms, actual_self, self_gain)
                own_event.update({"lowpass": perturb, "reverb": perturb})
                own.append(own_event)
                if reference != "missing":
                    commands.append({"note": note, "timestamp_ms": command_ms,
                                     "duration_ms": 90, "instrument_index": instrument if reference == "wrong_instrument" else actual_self})
            cases.append((name, peer, own, {"play_commands": commands, "self_events": own,
                         "render_delay_ms": delay_ms, "reference_quality": reference,
                         "diagnostic_only": reference != "correct", "peer_stopped_ms": 1400}))
        # Own-only from start has zero expected melody; it exposes pure self-triggering.
        own = [note_event(n, 235 + i * 250, instrument) for i, n in enumerate((7, 9, 9, 11, 14))]
        commands = [{"note": e["note"], "timestamp_ms": e["onset_ms"] - 35,
                     "duration_ms": 90, "instrument_index": instrument} for e in own]
        cases.append(("own_only", [], own, {"play_commands": commands, "self_events": own,
                                           "peer_stopped_ms": 0, "reference_quality": "correct"}))
        for name, targets, other, extra in cases:
            audio = render_events(bank, targets + other, 3000)
            metadata = {"group": name, "instrument": label, "targets": targets,
                        "play_commands": [], "source": "game-note asset mixture", **extra}
            fixtures.append(write_fixture(directory, f"{label}_{name}", audio, metadata))
        # Exact existing 24-sequence regression, now evaluating the actual melody.
        dataset = SyntheticFollowerDataset(assets, length=sequences, frames=192,
                                           seed=20260819, split="test", augment=True,
                                           forced_instrument=instrument)
        for index in range(sequences):
            audio, targets = dataset[index]
            melody_targets = []
            acoustic = targets["acoustic_onset"].numpy() >= 0.99
            for decision_frame, note in np.argwhere(targets["melody"].numpy() >= 0.99):
                candidates = np.flatnonzero(acoustic[:, note])
                # The dataset annotates its selected melody 2 frames after onset.
                expected = int(decision_frame) - 2
                onset_frame = int(candidates[np.argmin(np.abs(candidates - expected))])
                melody_targets.append(note_event(int(note), onset_frame * 10, instrument))
            metadata = {"group": "existing_24seq", "instrument": label,
                        "targets": melody_targets, "play_commands": [],
                        "source": "existing SyntheticFollowerDataset test seed20260819",
                        "onset_time_quantization_ms": 10}
            fixtures.append(write_fixture(directory, f"{label}_regression_{index:02d}", audio.numpy(), metadata))
    save_json(directory / "manifest.json", {"format": 1, "fixtures": fixtures,
              "asset_manifest_sha256": digest(assets / "manifest.json"),
              "warning": "Synthetic game-note mixtures, not live multiplayer recordings; source assets are also used by the existing model training pipeline."})
    return fixtures


def load_runtime(path: Path, label: str, output: Path) -> ModuleType:
    # Freeze code before loading: a concurrent edit must not invalidate the run's
    # source hashes, and later dynamic imports must use the same frozen version.
    source_root = path.parent if (path.parent / "common.py").exists() else Path(__file__).parent
    source_files = {p.name: p for p in source_root.glob("*.py")}
    source_files["runtime.py"] = path
    source_bytes = {name: source.read_bytes() for name, source in source_files.items()}
    combined = hashlib.sha256(b"".join(name.encode() + data for name, data in sorted(source_bytes.items()))).hexdigest()
    snapshot = output / "sources" / f"{label}-{combined[:16]}"
    snapshot.mkdir(parents=True, exist_ok=True)
    for filename, data in source_bytes.items():
        (snapshot / filename).write_bytes(data)
    package_name = f"_f4_benchmark_{label}_{combined[:16]}"
    package = ModuleType(package_name)
    package.__path__ = [str(snapshot)]
    sys.modules[package_name] = package
    name = package_name + ".runtime"
    spec = importlib.util.spec_from_file_location(name, snapshot / "runtime.py")
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot import runtime {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    module._benchmark_source_hashes = {name: hashlib.sha256(data).hexdigest() for name, data in source_bytes.items()}
    module._benchmark_snapshot = str(snapshot)
    return module


def match_events(predicted: list[dict], targets: list[dict], tolerance_ms: float) -> dict:
    # One-to-one minimum-time-error matching per pitch. A duplicate is always FP.
    pairs = sorted((p["decision_ms"] - t["onset_ms"], pi, ti)
                   for pi, p in enumerate(predicted) for ti, t in enumerate(targets)
                   if p["note"] == t["note"] and 0 <= p["decision_ms"] - t["onset_ms"] <= tolerance_ms)
    used_predictions: set[int] = set()
    used_targets: set[int] = set()
    latencies: list[float] = []
    for latency, pi, ti in pairs:
        if pi not in used_predictions and ti not in used_targets:
            used_predictions.add(pi)
            used_targets.add(ti)
            latencies.append(latency)
    tp = len(used_targets)
    fp, fn = len(predicted) - tp, len(targets) - tp
    precision = tp / (tp + fp) if tp + fp else None
    recall = tp / (tp + fn) if tp + fn else None
    return {"tp": tp, "fp": fp, "fn": fn, "precision": precision, "recall": recall,
            "f1": 2 * tp / (2 * tp + fp + fn) if 2 * tp + fp + fn else None,
            "latencies_ms": latencies,
            "p50_latency_ms": float(np.median(latencies)) if latencies else None,
            "p95_latency_ms": float(np.percentile(latencies, 95)) if latencies else None,
            "false_events": [p for i, p in enumerate(predicted) if i not in used_predictions]}


class ObservedFallbacks(dict):
    """Observe existing fallback consumption without changing runtime decisions.

    Runtime's unverified release uses pop(timestamp); verified-history cleanup
    uses pop(timestamp, None). This records only the former. Scores/timestamps
    still come from actual outputs, never from the queue or ground-truth labels.
    """
    def __init__(self, original: dict) -> None:
        super().__init__(original)
        self.released: set[tuple[float, int]] = set()

    def pop(self, key: object, *default: object) -> object:
        value = super().pop(key, *default)
        if not default and value is not None:
            self.released.add((float(key), int(value[1])))
        return value


def observe_fallbacks(follower: object) -> None:
    if hasattr(follower, "_pending_fallback"):
        follower._pending_fallback = ObservedFallbacks(follower._pending_fallback)


def event_record(follower: object, event: tuple, frame_end: float) -> dict:
    candidate_ms = float(getattr(follower, "last_event_audio_ms", 0.0))
    if not getattr(follower, "echo", None) or candidate_ms <= 0:
        candidate_ms = frame_end
    observed = getattr(follower, "_pending_fallback", None)
    unverified = isinstance(observed, ObservedFallbacks) and (candidate_ms, int(event[1])) in observed.released
    return {"note": int(event[1]), "decision_ms": frame_end,
            "confidence": float(event[2]), "source": int(event[8]),
            "candidate_decision_ms": candidate_ms,
            "verification_hold_ms": frame_end - candidate_ms,
            "unverified_shadow_fallback": unverified}


def evaluate_fixture(module: ModuleType, fixture: dict, directory: Path, manifest: Path,
                     acoustic_bank: object | None = None) -> dict:
    sample_rate, audio = wavfile.read(directory / fixture["wav"])
    if sample_rate != SAMPLE_RATE or audio.ndim != 1:
        raise ValueError("benchmark requires mono 16kHz WAV")
    if digest(directory / fixture["wav"]) != fixture["wav_sha256"]:
        raise ValueError(f"fixture changed: {fixture['id']}")
    model = module.load_runtime_manifest(manifest, fixture["instrument"])
    kwargs = {"acoustic_bank": acoustic_bank} if acoustic_bank is not None else {}
    follower = module.FollowerInference(model, **kwargs)
    observe_fallbacks(follower)
    modern = "frame_end_ms" in inspect.signature(follower.push).parameters
    suppression_until = np.zeros(NOTE_COUNT, dtype=np.float64)
    commands = sorted(fixture["play_commands"], key=lambda x: x["timestamp_ms"])
    command_index = 0
    events, costs, model_costs = [], [], []
    for frame, offset in enumerate(range(0, len(audio), HOP_SAMPLES)):
        frame_end = (frame + 1) * 10.0
        while command_index < len(commands) and commands[command_index]["timestamp_ms"] <= frame_end:
            command = commands[command_index]
            if acoustic_bank is not None:
                follower.note_output(command["note"], command["timestamp_ms"], command["duration_ms"],
                                     instrument_index=command.get("instrument_index"))
            # Reproduce baseline UdpReporter PLAY mask exactly, but with fixture time.
            until = command["timestamp_ms"] + max(130, min(480, command["duration_ms"] + 95))
            suppression_until[command["note"]] = max(suppression_until[command["note"]], until)
            command_index += 1
        hop = audio[offset:offset + HOP_SAMPLES]
        if len(hop) < HOP_SAMPLES:
            hop = np.pad(hop, (0, HOP_SAMPLES - len(hop)))
        call_kwargs = {"frame_end_ms": frame_end} if modern else {}
        suppressed = None if acoustic_bank is not None else suppression_until > frame_end
        started = time.perf_counter_ns()
        event, inference_us = follower.push(hop, suppressed=suppressed, **call_kwargs)
        costs.append((time.perf_counter_ns() - started) / 1000)
        model_costs.append(float(inference_us))
        if event is not None:
            events.append(event_record(follower, event, frame_end))
    strict = match_events(events, fixture["targets"], 60)
    relaxed = match_events(events, fixture["targets"], 120)
    stopped = fixture.get("peer_stopped_ms")
    return {"id": fixture["id"], "group": fixture["group"], "instrument": fixture["instrument"],
            "diagnostic_only": fixture.get("diagnostic_only", False),
            "duration_ms": fixture["duration_ms"], "wav_sha256": fixture["wav_sha256"],
            "target_count": len(fixture["targets"]), "predicted_count": len(events),
            "strict_60ms": strict, "relaxed_120ms": relaxed, "events": events,
            "events_after_peer_stopped": sum(e["decision_ms"] > stopped for e in events) if stopped is not None else None,
            "mean_full_push_us": float(np.mean(costs)), "p99_full_push_us": float(np.percentile(costs, 99)),
            "mean_reported_runtime_us": float(np.mean(model_costs)), "echo": echo_statistics(follower)}


def echo_statistics(follower: object) -> dict | None:
    echo = getattr(follower, "echo", None)
    if echo is None:
        return None
    return {"matched_total": int(echo.matched_total), "unmatched_total": int(echo.unmatched_total),
            "pending_unmatched": sum(not reference.matched for reference in echo.references),
            "active_matched": sum(reference.matched for reference in echo.references),
            "last_delay_ms": float(echo.last_delay_ms), "last_gain": float(echo.last_gain),
            "unverified_fallback_queued": len(getattr(getattr(follower, "_pending_fallback", None), "released", []))}


def evaluate_feedback(module: ModuleType, label: str, assets: Path, directory: Path,
                      manifest: Path, acoustic_bank: object | None) -> list[dict]:
    """Closed-loop simulation: each emitted note injects a future own waveform.

    This is separate from the paired fixed-WAV comparison because model decisions
    necessarily produce different future recordings. Every generated recording
    and PLAY event is saved; a duration limit and output cap bound self-oscillation.
    """
    bank = AssetBank(assets)
    directory.mkdir(parents=True, exist_ok=True)
    rows = []
    for instrument, name in enumerate(INSTRUMENTS):
        for phrase_name, notes, gap in (("repeat120", [9] * 10, 120),
                                        ("changing180", [7, 9, 10, 11, 9, 9, 8, 7], 180)):
            for delay_ms, colour, other_timbre in (
                (delay, colour, other) for delay, colour in ((35, False), (90, False), (55, True))
                for other in (False, True)
            ):
                self_instrument = (instrument + 1) % len(INSTRUMENTS) if other_timbre else instrument
                targets = [note_event(note, 200 + i * gap, instrument) for i, note in enumerate(notes)]
                total_ms = 6000
                peer_stopped = targets[-1]["onset_ms"] + 180
                audio = render_events(bank, targets, total_ms)
                follower = module.FollowerInference(module.load_runtime_manifest(manifest, name),
                            **({"acoustic_bank": acoustic_bank} if acoustic_bank is not None else {}))
                observe_fallbacks(follower)
                modern = "frame_end_ms" in inspect.signature(follower.push).parameters
                suppression_until = np.zeros(NOTE_COUNT)
                events, commands, own_events, costs = [], [], [], []
                maximum_events = 128
                aborted = False
                for frame, offset in enumerate(range(0, len(audio), HOP_SAMPLES)):
                    frame_end = (frame + 1) * 10.0
                    kwargs = {"frame_end_ms": frame_end} if modern else {}
                    suppressed = None if acoustic_bank is not None else suppression_until > frame_end
                    started = time.perf_counter_ns()
                    event, _inference_us = follower.push(audio[offset:offset + HOP_SAMPLES], suppressed=suppressed, **kwargs)
                    costs.append((time.perf_counter_ns() - started) / 1000)
                    if event is None:
                        continue
                    note = int(event[1])
                    events.append(event_record(follower, event, frame_end))
                    if len(events) >= maximum_events:
                        aborted = True
                        break
                    command = {"note": note, "timestamp_ms": frame_end, "duration_ms": 90,
                               "instrument_index": self_instrument}
                    commands.append(command)
                    if acoustic_bank is not None:
                        follower.note_output(note, frame_end, 90, instrument_index=self_instrument)
                    suppression_until[note] = max(suppression_until[note], frame_end + 185)
                    own = note_event(note, frame_end + delay_ms, self_instrument, 0.65)
                    own.update({"lowpass": colour, "reverb": colour})
                    own_events.append(own)
                    # Only samples strictly in the future are changed.
                    audio += render_events(bank, [own], total_ms)
                fixture_id = f"{label}_{name}_{phrase_name}_delay{delay_ms}{'_coloured' if colour else ''}{'_other_timbre' if other_timbre else ''}"
                metadata = {"group": f"feedback_{phrase_name}", "instrument": name, "targets": targets,
                            "play_commands": commands, "self_events": own_events,
                            "peer_stopped_ms": peer_stopped, "render_delay_ms": delay_ms,
                            "self_instrument": INSTRUMENTS[self_instrument], "reference_quality": "correct",
                            "output_cap_reached": aborted, "maximum_events": maximum_events,
                            "runtime": label, "comparison": "closed-loop; waveforms differ between runtimes"}
                fixture = write_fixture(directory, fixture_id, audio, metadata)
                row = {"id": fixture_id, "group": fixture["group"], "instrument": name,
                       "duration_ms": frame_end, "diagnostic_only": False,
                       "target_count": len(targets), "predicted_count": len(events),
                       "strict_60ms": match_events(events, targets, 60),
                       "relaxed_120ms": match_events(events, targets, 120),
                       "events": events, "events_after_peer_stopped": sum(e["decision_ms"] > peer_stopped for e in events),
                       "events_more_than_1s_after_peer_stopped": sum(e["decision_ms"] > peer_stopped + 1000 for e in events),
                       "last_event_ms": events[-1]["decision_ms"] if events else None,
                       "mean_full_push_us": float(np.mean(costs)), "p99_full_push_us": float(np.percentile(costs, 99)),
                       "output_cap_reached": aborted, "echo": echo_statistics(follower),
                       "wav_sha256": fixture["wav_sha256"]}
                rows.append(row)
    return rows


def aggregate(rows: list[dict]) -> dict:
    result = {}
    for metric in ("strict_60ms", "relaxed_120ms"):
        tp = sum(r[metric]["tp"] for r in rows)
        fp = sum(r[metric]["fp"] for r in rows)
        fn = sum(r[metric]["fn"] for r in rows)
        latency = [x for r in rows for x in r[metric]["latencies_ms"]]
        minutes = sum(r["duration_ms"] for r in rows) / 60000
        result[metric] = {"tp": tp, "fp": fp, "fn": fn,
                          "precision": tp / (tp + fp) if tp + fp else None,
                          "recall": tp / (tp + fn) if tp + fn else None,
                          "f1": 2 * tp / (2 * tp + fp + fn) if 2 * tp + fp + fn else None,
                          "false_events_per_minute": fp / minutes if minutes else None,
                          "p50_latency_ms": float(np.median(latency)) if latency else None,
                          "p95_latency_ms": float(np.percentile(latency, 95)) if latency else None}
    result["events_after_peer_stopped"] = sum(r["events_after_peer_stopped"] or 0 for r in rows)
    result["worst_fixture_p99_full_push_us"] = max((r["p99_full_push_us"] for r in rows), default=0)
    result["echo_matched_total"] = sum((r.get("echo") or {}).get("matched_total", 0) for r in rows)
    result["echo_unmatched_total"] = sum((r.get("echo") or {}).get("unmatched_total", 0) for r in rows)
    held = [event.get("verification_hold_ms", 0.0) for row in rows for event in row.get("events", [])]
    result["unverified_shadow_fallback_emissions"] = sum(event.get("unverified_shadow_fallback", False)
                                    for row in rows for event in row.get("events", []))
    result["verification_hold_p95_ms"] = float(np.percentile(held, 95)) if held else 0.0
    result["verification_hold_max_ms"] = max(held, default=0.0)
    return result


def create_bank(module: ModuleType, assets: Path) -> object:
    # A deliberately explicit adapter: never fall back silently to baseline.
    frontend = importlib.import_module(module.__package__ + ".acoustic_frontend")
    return frontend.TemplateBank.from_assets(assets)


def write_report(output: Path, reports: dict[str, dict], filename: str = "BENCHMARK_REPORT.md") -> None:
    lines = ["# F4 offline melody-event benchmark", "",
             "These results use synthetic mixtures of existing game-note assets. They do not establish live-game accuracy or end-to-end game latency.", "",
             "Both paths read identical hashed WAV files and identical fixed PLAY schedules. Targets are the selected melody; only runtime event[1] is evaluated. No score guide is supplied.", "",
             "Strict timing: matching pitch and causal decision 0–60 ms after annotated acoustic onset. Relaxed timing: 0–120 ms. Duplicate outputs count as false positives. Latency is measured at the end of the last required 10 ms input hop; it excludes capture, OS, and game rendering latency. Original regression onset labels have 10 ms quantization.", "",
             "| Runtime | Group | Precision | Recall | F1 | FP | FN | p50/p95 ms |", "|---|---|---:|---:|---:|---:|---:|---:|"]
    for label, report in reports.items():
        for group, values in report["groups"].items():
            m = values["strict_60ms"]
            percent = lambda x: f"{x:.3f}" if x is not None else "n/a"
            millis = lambda x: f"{x:.1f}" if x is not None else "n/a"
            lines.append(f"| {label} | {group} | {percent(m['precision'])} | {percent(m['recall'])} | {percent(m['f1'])} | {m['fp']} | {m['fn']} | {millis(m['p50_latency_ms'])}/{millis(m['p95_latency_ms'])} |")
    for label, report in reports.items():
        summary = report["valid_reference_total"]
        if "unverified_shadow_fallback_emissions" in summary:
            lines += ["", f"{label}: {summary['unverified_shadow_fallback_emissions']} outputs used the unverified shadow fallback in valid-reference cases. Verification queue hold p95/max: {summary['verification_hold_p95_ms']:.1f}/{summary['verification_hold_max_ms']:.1f} ms. This is additional queue hold, not total acoustic-to-output latency."]
    lines += ["", "Wrong/missing-reference cases are diagnostic stress cases and are excluded from the main valid-reference total. The fixture WAVs are frozen independently of inference; this measures rejection and recall under the same mixture, not a complete live feedback loop.", "",
              "Training-domain caveat: the original models and any acoustic template bank share the source note library used to generate these mixtures. Low-pass, reverb, gain, delay, and timbre variations are synthetic perturbations, not held-out recordings. Real multiplayer recordings with ground truth are still required."]
    (output / filename).write_text("\n".join(lines) + "\n", encoding="utf-8")


def write_feedback_report(output: Path) -> None:
    lines = ["# F4 causal feedback simulation", "",
             "Every actual selected melody event generates a PLAY command and injects the corresponding instrument sample into future audio. Each runtime therefore generates its own recording; these results must not be presented as the paired same-WAV benchmark.", "",
             "Synthetic simulation only: 3 peer instruments, repeated notes at 120 ms and changing melody at 180 ms, same/different self instrument, 35/90 ms render delay and 55 ms with low-pass/reverb. Correct self-instrument metadata is available. Every run is limited to 6 s and 128 emitted events. Samples use the training library, so real-game validation is still necessary.", "",
             "| Runtime | Precision | Recall | F1 | FP | FN | Outputs after peer stops | Outputs >1s after peer stops | Safety cap hit |", "|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    notes = []
    for label in ("baseline", "prototype"):
        path = output / f"{label}_feedback_results.json"
        if not path.exists():
            continue
        report = json.loads(path.read_text(encoding="utf-8"))
        m = report["summary"]["strict_60ms"]
        late = sum(row["events_more_than_1s_after_peer_stopped"] for row in report["fixtures"])
        caps = sum(row["output_cap_reached"] for row in report["fixtures"])
        lines.append(f"| {label} | {m['precision']:.3f} | {m['recall']:.3f} | {m['f1']:.3f} | {m['fp']} | {m['fn']} | {report['summary']['events_after_peer_stopped']} | {late} | {caps} |")
        if "unverified_shadow_fallback_emissions" in report["summary"]:
            notes += ["", f"{label}: unverified shadow fallback outputs={report['summary']['unverified_shadow_fallback_emissions']}; maximum extra verification hold={report['summary']['verification_hold_max_ms']:.1f} ms.", ""]
    lines += notes
    (output / "FEEDBACK_REPORT.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets", type=Path, default=ROOT / "artifacts/follower_ml/assets")
    parser.add_argument("--manifest", type=Path, default=ROOT / "Domiso/follower_runtime/models/manifest.json")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--baseline", type=Path, default=DEFAULT_OUTPUT / "runtime_baseline.py")
    parser.add_argument("--prototype", type=Path, default=ROOT / "tools/follower_ml/runtime.py")
    parser.add_argument("--runtimes", choices=("baseline", "prototype", "both"), default="both")
    parser.add_argument("--sequences", type=int, default=24)
    parser.add_argument("--generate-only", action="store_true")
    parser.add_argument("--regenerate", action="store_true")
    parser.add_argument("--skip-regression", action="store_true")
    parser.add_argument("--case", default="", help="Substring to restrict fixture IDs for diagnostics")
    parser.add_argument("--closed-loop", action="store_true", help="Also run separate feedback-generated simulations")
    parser.add_argument("--only-closed-loop", action="store_true")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    directory = args.output / "fixtures"
    fixture_manifest = directory / "manifest.json"
    if args.regenerate or not fixture_manifest.exists():
        fixtures = generate_fixtures(args.assets, directory, args.sequences)
    else:
        fixtures = json.loads(fixture_manifest.read_text(encoding="utf-8"))["fixtures"]
    if args.generate_only:
        print(json.dumps({"fixtures": len(fixtures), "directory": str(directory)}))
        return 0
    selected = [x for x in fixtures if args.case in x["id"] and (not args.skip_regression or x["group"] != "existing_24seq")]
    if not selected:
        raise ValueError("no selected fixtures")
    reports = {}
    labels = ("baseline", "prototype") if args.runtimes == "both" else (args.runtimes,)
    for label in labels:
        runtime_path = args.baseline if label == "baseline" else args.prototype
        module = load_runtime(runtime_path, label, args.output)
        bank = create_bank(module, args.assets) if label == "prototype" else None
        if args.closed_loop or args.only_closed_loop:
            feedback_rows = evaluate_feedback(module, label, args.assets, args.output / "feedback_fixtures", args.manifest, bank)
            feedback_report = {"runtime": label, "source_snapshot": module._benchmark_snapshot,
                               "source_hashes": module._benchmark_source_hashes,
                               "comparison": "Separate closed-loop simulation; each runtime generates its own future input",
                               "summary": aggregate(feedback_rows), "fixtures": feedback_rows}
            save_json(args.output / f"{label}_feedback_results.json", feedback_report)
            write_feedback_report(args.output)
            print(json.dumps({"runtime": label, "closed_loop": feedback_report["summary"]}, indent=2))
        if args.only_closed_loop:
            continue
        rows = [evaluate_fixture(module, fixture, directory, args.manifest, bank) for fixture in selected]
        groups: dict[str, list[dict]] = defaultdict(list)
        instruments: dict[str, list[dict]] = defaultdict(list)
        for row in rows:
            groups[row["group"]].append(row)
            instruments[row["instrument"]].append(row)
        report = {"runtime": label, "runtime_path": str(runtime_path), "runtime_sha256": module._benchmark_source_hashes["runtime.py"],
                  "source_snapshot": module._benchmark_snapshot, "source_hashes": module._benchmark_source_hashes,
                  "fixture_manifest_sha256": digest(fixture_manifest), "model_manifest_sha256": digest(args.manifest),
                  "metric": "event[1] selected melody; one-to-one note/onset matching using hop-end decision time",
                  "valid_reference_total": aggregate([x for x in rows if not x["diagnostic_only"]]),
                  "groups": {key: aggregate(value) for key, value in groups.items()},
                  "instruments": {key: aggregate(value) for key, value in instruments.items()}, "fixtures": rows}
        suffix = "_diagnostic" if args.case or args.skip_regression else ""
        save_json(args.output / f"{label}{suffix}_results.json", report)
        reports[label] = report
        print(json.dumps({"runtime": label, "summary": report["valid_reference_total"],
                          "regression": report["groups"].get("existing_24seq")}, indent=2))
    # Include a previous complete counterpart only when its fixture corpus matches.
    if not args.case and not args.skip_regression and not args.only_closed_loop:
        for label in ("baseline", "prototype"):
            path = args.output / f"{label}_results.json"
            if label not in reports and path.exists():
                previous = json.loads(path.read_text(encoding="utf-8"))
                if previous["fixture_manifest_sha256"] == digest(fixture_manifest):
                    reports[label] = previous
    if reports:
        write_report(args.output, reports, "BENCHMARK_DIAGNOSTIC_REPORT.md" if args.case or args.skip_regression else "BENCHMARK_REPORT.md")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
