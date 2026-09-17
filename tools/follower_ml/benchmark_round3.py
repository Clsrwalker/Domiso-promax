"""Fixed supplemental fast-repeat / complete-tail corpus, with no game I/O.

Inference sees only mixed audio, independently recorded calibration and PLAY.
Targets, source gains, render delay and isolated stems stay in the evaluator.
The first 111 and second 54 WAV corpora are never modified.
"""
from __future__ import annotations

import argparse
import importlib
import json
from collections import defaultdict
from dataclasses import asdict
from pathlib import Path

import numpy as np
from scipy.io import wavfile

from .acoustic_frontend import TemplateBank
from .benchmark_calibrated import evaluate_one, mix_note, waveform
from .benchmark_follow import ROOT, aggregate, digest, load_runtime, match_events, save_json
from .common import INSTRUMENTS, SAMPLE_RATE

OUTPUT = ROOT / "artifacts/f4-optimization-round3-20260915"
ROUND2 = ROOT / "artifacts/f4-optimization-round2-20260915"


def generate(assets: Path, output: Path) -> dict:
    bank = TemplateBank.from_assets(assets)
    directory = output / "duet_fixtures"
    directory.mkdir(parents=True, exist_ok=True)
    profiles = {}
    fixtures = []

    def profile_record(calibration_id: str) -> None:
        prefix = ROUND2 / "derived_profiles" / calibration_id
        profiles[calibration_id] = {
            "json": str(prefix.with_suffix(".json")),
            "json_sha256": digest(prefix.with_suffix(".json")),
            "npz_sha256": digest(prefix.with_suffix(".npz")),
            "source": "Unchanged round2 own-only recordings; two isolated takes per note. No duet fitting.",
        }

    def finish(fixture_id, group, instrument, own_instrument, calibration_id,
               peer, own, noise, targets, commands, truth, segments, extra):
        path = directory / f"{fixture_id}.wav"
        wavfile.write(path, SAMPLE_RATE, peer + own + noise)
        stems = path.with_suffix(".stems.npz")
        np.savez_compressed(stems, peer=peer, own=own, noise=noise)
        tail_end = max((row["tail_end_ms"] for row in truth), default=0)
        if tail_end > len(peer) / 16 - 1000:
            raise AssertionError("Every fixture must include complete own tail and >=1s subsequent silence")
        profile_record(calibration_id)
        record = {
            "id": fixture_id, "group": group, "instrument": INSTRUMENTS[instrument],
            "own_instrument_index": own_instrument, "calibration_id": calibration_id,
            "targets": targets, "play_commands": sorted(commands, key=lambda row: row["timestamp_ms"]),
            "wav": path.name, "wav_sha256": digest(path), "stems": stems.name,
            "stems_sha256": digest(stems), "duration_ms": len(peer) / 16,
            "peer_stopped_ms": targets[-1]["onset_ms"] + 180 if targets else 0,
            "own_last_onset_ms": max((row["actual_onset_ms"] for row in truth), default=0),
            "own_tail_end_ms": tail_end, "synthetic": True,
            "render_truth_evaluator_only": truth, "segments": segments, **extra,
        }
        save_json(path.with_suffix(".json"), record)
        fixtures.append(record)

    for instrument, label in enumerate(INSTRUMENTS):
        for interval in (60, 75, 90, 120):
            for relation in ("same", "different"):
                own_instrument = instrument if relation == "same" else (instrument + 1) % 3
                peer = np.zeros(25000 * 16, dtype=np.float32)
                own = np.zeros_like(peer)
                rng = np.random.default_rng(612391 + instrument * 1709 + interval * 107 + (13 if relation == "different" else 0))
                noise = rng.normal(0, 0.000015, len(peer)).astype(np.float32)
                targets, commands, truth, segments = [], [], [], []
                for segment_index, name in enumerate(("peer_only", "exact_overlap", "stagger_20ms", "mixed_pairs")):
                    start = segment_index * 6000.0
                    notes = (9, 9, 12, 12, 5, 5) if name == "mixed_pairs" else (9,) * 6
                    first = start + 337.375
                    current_targets = []
                    for index, note in enumerate(notes):
                        onset = first + index * interval
                        target = {"note": note, "onset_ms": onset}
                        targets.append(target)
                        current_targets.append(target)
                        mix_note(peer, waveform(bank, instrument, note, "dry"), onset, 0.65)
                        if name == "peer_only":
                            continue
                        own_note = (9, 12, 12, 5, 5, 9)[index] if name == "mixed_pairs" else note
                        relative = 20.0 if name == "stagger_20ms" or (name == "mixed_pairs" and index % 2) else 0.0
                        own_onset = onset + relative
                        signal = waveform(bank, own_instrument, own_note, "dry")
                        commands.append({"note": own_note, "timestamp_ms": own_onset - 35,
                                         "duration_ms": min(45, interval - 15), "instrument_index": own_instrument})
                        mix_note(own, signal, own_onset, 0.65)
                        truth.append({"note": own_note, "actual_onset_ms": own_onset,
                                      "tail_end_ms": own_onset + len(signal) / 16,
                                      "gain": 0.65, "colour": "dry", "instrument_index": own_instrument})
                    segments.append({"name": name, "start_ms": start,
                                     "end_ms": start + 6000 if segment_index < 3 else 25000,
                                     "targets": current_targets})
                fixture_id = f"{label}_repeat{interval}_{relation}"
                finish(fixture_id, f"repeat_{interval}_{relation}", instrument, own_instrument,
                       f"{INSTRUMENTS[own_instrument]}_dry35", peer, own, noise, targets, commands,
                       truth, segments, {"repeat_interval_ms": interval, "own_timbre_relation": relation})

        for condition, gain, colour, calibration_setting in (
            ("stable", 0.65, "dry", "dry35"),
            ("quiet", 0.30, "dry", "dry35"),
            ("loud", 1.05, "dry", "dry35"),
            ("colour_changed", 0.65, "room_b", "room35"),
        ):
            peer = np.zeros(12000 * 16, dtype=np.float32)
            own = np.zeros_like(peer)
            rng = np.random.default_rng(192143 + instrument * 257 + sum(map(ord, condition)))
            noise = rng.normal(0, 0.000015, len(peer)).astype(np.float32)
            commands, truth = [], []
            for index, (note, own_onset) in enumerate(zip((9, 9, 12, 12, 5, 5, 9),
                                                        (337.375, 412.375, 1737.375, 1827.375, 4137.375, 4257.375, 6137.375))):
                signal = waveform(bank, instrument, note, colour)
                commands.append({"note": note, "timestamp_ms": own_onset - 35,
                                 "duration_ms": 45, "instrument_index": instrument})
                mix_note(own, signal, own_onset, gain)
                truth.append({"note": note, "actual_onset_ms": own_onset,
                              "tail_end_ms": own_onset + len(signal) / 16,
                              "gain": gain, "colour": colour, "instrument_index": instrument})
            finish(f"{label}_own_only_{condition}", f"own_only_{condition}", instrument,
                   instrument, f"{label}_{calibration_setting}", peer, own, noise, [], commands,
                   truth, [], {"own_only": True, "calibration_condition": condition})

    corpus = {
        "format": 1, "fixtures": fixtures, "profiles": profiles,
        "asset_manifest_sha256": digest(assets / "manifest.json"),
        "description": "36 supplemental synthetic same-library recordings. 24 fast-repeat recordings each contain 4 independent 6s blocks; 12 own-only recordings last12s. Float32 summed samples retain full tails; no clipping/compression model. Latency is actual causal hop end, selected event[1], exact-pitch one-to-one matching.",
        "limitation": "Independent synthetic arrangements, not held-out timbres or real game captures. Perfect waveform addition cannot model all game voice limits, repeated-note retriggering, audio effects, or renderer level changes.",
    }
    save_json(output / "corpus.json", corpus)
    return corpus


def grouped(rows):
    buckets = defaultdict(list)
    for row in rows:
        buckets[row["group"]].append(row)
    return {name: aggregate(values) for name, values in buckets.items()}


def write_report(output: Path) -> None:
    lines = ["# Round3 supplemental fast-repeat and complete-tail evaluation", "",
             "Research candidates only. The original111 and round2's54 WAV files remain unchanged. These36 additional recordings are synthetic mixtures of the training note library; they do not establish accuracy in a live game.", "",
             "Each rate60/75/90/120ms is covered for3 peer timbres and same/different own timbre. Each25s recording has four separated blocks: peer-only, exact same-pitch overlap,20ms stagger, and mixed-pitch pairs. Twelve additional own-only clips last12s and include all rendered tails plus at least1s silence. Stable/quiet/loud/changed-colour use the same separately derived calibration, never test gain/delay truth.", "",
             "Only actual selected event[1] is scored, using one-to-one exact-pitch matching in0–60ms and separately0–120ms. Emission time is causal hop END, including verification/recovery delay. Projection/error metrics cannot alone prove ownership when peer and own waveforms overlap.", "",
             "Latency percentiles include only events matched within the selected window. A lower strict p95 can reflect exclusion of late events, not faster processing. With repeated identical pitches, matching cannot establish the source identity of each output; a late output may match the next same-pitch target. Strict and relaxed scores and complete event times must therefore be read together.", "",
             "| Runtime | Set | TP | FP | FN | F1 | p95 ms |", "|---|---|---:|---:|---:|---:|---:|"]
    for result_path in sorted(output.glob("*_results.json")):
        if "diagnostic" in result_path.name or "round2" in result_path.name:
            continue
        report = json.loads(result_path.read_text(encoding="utf-8"))
        if not all(key in report for key in ("runtime", "total", "groups", "segments", "fixtures")):
            continue
        for name, metrics in {"ALL": report["total"], **report["groups"]}.items():
            m = metrics["strict_60ms"]
            fmt = lambda x: "n/a" if x is None else f"{x:.4f}"
            lines.append(f"| {report['runtime']} | {name} | {m['tp']} | {m['fp']} | {m['fn']} | {fmt(m['f1'])} | {fmt(m['p95_latency_ms'])} |")
        lines.extend(["", f"## {report['runtime']} segment breakdown", "",
                      "| Rate/own timbre/segment | TP | FP | FN | F1 | p95 ms |",
                      "|---|---:|---:|---:|---:|---:|"])
        for name, metrics in report["segments"].items():
            m = metrics["strict_60ms"]
            lines.append(f"| {name} | {m['tp']} | {m['fp']} | {m['fn']} | {fmt(m['f1'])} | {fmt(m['p95_latency_ms'])} |")
        lines += ["", f"Frozen source: `{report['source_snapshot']}`.",
                  f"Joint timing explicitly requested: `{report.get('configuration', {}).get('calibrated_joint_timing_requested', False)}`. Full effective EchoConfig is retained in the JSON report.",
                  f"Events after final own sample ends: {sum(row['events_after_own_tail'] for row in report['fixtures'])} (includes any peer/noise event; not by itself a feedback proof).", ""]
    (output / "ROUND3_REPORT.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def write_comparison(output: Path, label: str) -> None:
    if label == "baseline":
        return
    lines = [f"# {label}: fixed-corpus comparison", "",
             "Research comparison of actual selected events with causal hop-end latency. Original data/reports are read-only; source and configuration are recorded below."]
    for dataset, reference, candidate in (
        ("round3 supplemental36", output / "baseline_results.json", output / f"{label}_results.json"),
        ("round2 original54", ROUND2 / "calibrated_results.json", output / f"{label}_round2_results.json"),
    ):
        if not candidate.exists():
            continue
        before = json.loads(reference.read_text(encoding="utf-8"))
        after = json.loads(candidate.read_text(encoding="utf-8"))
        if before["corpus_sha256"] != after["corpus_sha256"]:
            raise ValueError("Cannot compare different fixture corpora")
        lines += ["", f"## {dataset}", "",
                  "| Version / window | TP | FP | FN | F1 | p95 ms | worst case CPU p99 ms |",
                  "|---|---:|---:|---:|---:|---:|---:|"]
        for name, report in (("prior candidate", before), (label, after)):
            for window in ("strict_60ms", "relaxed_120ms"):
                m = report["total"][window]
                lines.append(f"| {name} / {window} | {m['tp']} | {m['fp']} | {m['fn']} | {m['f1']:.5f} | {m['p95_latency_ms']:.3f} | {report['total']['worst_fixture_p99_full_push_us'] / 1000:.3f} |")
        lines += ["",
                  f"Snapshot: `{after['source_snapshot']}`.",
                  f"Explicit joint timing flag: `{after.get('configuration', {}).get('calibrated_joint_timing_requested', False)}`.",
                  f"runtime SHA256: `{after['source_hashes']['runtime.py']}`.",
                  f"echo SHA256: `{after['source_hashes']['echo_reference.py']}`.",
                  "", "Changed fixture event counts (TP/FP/FN):", ""]
        previous = {row["id"]: row for row in before["fixtures"]}
        changed = 0
        for row in after["fixtures"]:
            old = previous[row["id"]]
            old_counts = tuple(old["strict_60ms"][key] for key in ("tp", "fp", "fn"))
            new_counts = tuple(row["strict_60ms"][key] for key in ("tp", "fp", "fn"))
            if old_counts != new_counts:
                lines.append(f"- {row['id']}: {old_counts} → {new_counts}")
                changed += 1
        if not changed:
            lines.append("- No fixture count changes.")
        lines.append("")
    lines += ["", "No live-game accuracy or feedback stability is established by these synthetic fixed-PLAY recordings. Latency excludes capture and game rendering. Percentiles condition on matched events; lower strict p95 can mean late events were excluded. Rapid identical-pitch repeats also permit ambiguous matching across adjacent target onsets despite one-to-one scoring. Earlier111-case regression has not been rerun by this comparison.", "",
              "CPU is descriptive on this shared machine, not a controlled isolated speed comparison. Event accuracy and audio-clock latency do not depend on wall-clock load. The25ms joint run specifically overlapped an independent timing ablation for part of its run; that ablation had finished before the20ms full run began. No repeated run was done merely to improve CPU figures."]
    (output / f"{label.upper()}_COMPARISON.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets", type=Path, default=ROOT / "artifacts/follower_ml/assets")
    parser.add_argument("--manifest", type=Path, default=ROOT / "Domiso/follower_runtime/models/manifest.json")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    parser.add_argument("--runtime", type=Path)
    parser.add_argument("--label", default="baseline")
    parser.add_argument("--case", default="")
    parser.add_argument("--generate-only", action="store_true")
    parser.add_argument("--round2", action="store_true", help="Read original54 fixtures/profiles, write only a new regression report here")
    parser.add_argument("--joint", action="store_true", help="Explicit research opt-in: EchoConfig(calibrated_joint_timing=True)")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    corpus_path = (ROUND2 if args.round2 else args.output) / "corpus.json"
    corpus = json.loads(corpus_path.read_text(encoding="utf-8")) if corpus_path.exists() else generate(args.assets, args.output)
    if args.generate_only:
        print(json.dumps({"fixtures": len(corpus["fixtures"]), "corpus_sha256": digest(corpus_path)}))
        return 0
    runtime_path = args.runtime
    if runtime_path is None:
        source = json.loads((args.output / "baseline_source.json").read_text(encoding="utf-8"))
        runtime_path = ROOT / source["snapshot"] / "runtime.py"
    module = load_runtime(runtime_path, args.label, args.output)
    echo_config = module.EchoConfig(calibrated_joint_timing=True) if args.joint else None
    bank = importlib.import_module(module.__package__ + ".acoustic_frontend").TemplateBank.from_assets(args.assets)
    calibration_module = importlib.import_module(module.__package__ + ".self_calibration")
    profiles = {}
    profile_records = corpus.get("profiles")
    if profile_records is None:
        profile_records = {}
        for fixture in corpus["fixtures"]:
            profile_id = fixture["calibration_id"]
            path = ROUND2 / "derived_profiles" / f"{profile_id}.json"
            profile_records[profile_id] = {"json": str(path), "json_sha256": digest(path),
                                           "npz_sha256": digest(path.with_suffix(".npz"))}
    for profile_id, record in profile_records.items():
        path = Path(record["json"])
        if digest(path) != record["json_sha256"] or digest(path.with_suffix(".npz")) != record["npz_sha256"]:
            raise ValueError("Independent calibration profile changed")
        profiles[profile_id] = calibration_module.SelfCalibration.load(path)
    rows, segment_rows = [], []
    fixtures = [fixture for fixture in corpus["fixtures"] if args.case in fixture["id"]]
    for index, fixture in enumerate(fixtures):
        row = evaluate_one(module, bank, profiles[fixture["calibration_id"]], fixture,
                           ROUND2 if args.round2 else args.output, args.manifest, echo_config=echo_config)
        events = row["events"]
        if not args.round2:
            row["events_after_last_own_onset"] = sum(event["decision_ms"] > fixture["own_last_onset_ms"] + 60 for event in events)
            row["events_after_own_tail"] = sum(event["decision_ms"] > fixture["own_tail_end_ms"] + 60 for event in events)
        row["segments"] = []
        for segment in fixture.get("segments", []):
            selected = [event for event in events if segment["start_ms"] <= event["decision_ms"] < segment["end_ms"]]
            result = {"id": fixture["id"] + "_" + segment["name"],
                      "group": fixture["group"] + "_" + segment["name"],
                      "strict_60ms": match_events(selected, segment["targets"], 60),
                      "relaxed_120ms": match_events(selected, segment["targets"], 120)}
            # aggregate() expects fixture timing/count keys, supplied without
            # duplicating CPU accounting from the parent25s audio recording.
            result.update({"target_count": len(segment["targets"]), "predicted_count": len(selected),
                           "duration_ms": segment["end_ms"] - segment["start_ms"],
                           "events_after_peer_stopped": sum(event["decision_ms"] > segment["targets"][-1]["onset_ms"] + 180 for event in selected),
                           "events": selected,
                           "mean_full_push_us": 0, "p99_full_push_us": 0})
            row["segments"].append(result)
            segment_rows.append(result)
        rows.append(row)
        print(f"{args.label} {index + 1}/{len(fixtures)} {fixture['id']}: TP{row['strict_60ms']['tp']} FP{row['strict_60ms']['fp']} FN{row['strict_60ms']['fn']}", flush=True)
    report = {"runtime": args.label, "source_snapshot": module._benchmark_snapshot,
              "source_hashes": module._benchmark_source_hashes, "corpus_sha256": digest(corpus_path),
              "model_manifest_sha256": digest(args.manifest), "total": aggregate(rows),
              "groups": grouped(rows), "segments": grouped(segment_rows), "fixtures": rows,
              "profile_files": profile_records, "dataset": "round2_original54" if args.round2 else "round3_supplemental36"}
    report["configuration"] = {"calibrated_joint_timing_requested": bool(args.joint),
                               "echo_config": asdict(echo_config or module.EchoConfig())}
    save_json(args.output / f"{args.label}{'_round2' if args.round2 else ''}{'_diagnostic' if args.case else ''}_results.json", report)
    if not args.case and not args.round2:
        write_report(args.output)
    if not args.case:
        write_comparison(args.output, args.label)
    print(json.dumps(report["total"], indent=2), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
