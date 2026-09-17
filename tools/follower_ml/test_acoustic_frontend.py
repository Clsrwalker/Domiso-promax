"""Offline acoustic-front-end contract and sound-sample regression checks.

Run with ``python -m tools.follower_ml.test_acoustic_frontend``. The bank's own
source notes validate dictionary construction, not independent recognition
accuracy; the closed-loop benchmark is responsible for generalization claims.
"""

from __future__ import annotations

import argparse
import json
import tempfile
from pathlib import Path
from time import perf_counter

import numpy as np

from .acoustic_frontend import AcousticConfig, StreamingAcousticFrontEnd, TemplateBank
from .common import HOP_SAMPLES, INSTRUMENTS, SAMPLE_RATE


def _run(bank: TemplateBank, instrument: int, audio: np.ndarray):
    frontend = StreamingAcousticFrontEnd(bank, instrument)
    return [frontend.push(audio[start : start + HOP_SAMPLES])
            for start in range(0, len(audio) - HOP_SAMPLES + 1, HOP_SAMPLES)]


def run_checks(bank: TemplateBank) -> dict:
    report: dict = {"scope": "offline unit/sample regression; source notes are not held-out recordings"}
    # Persistence preserves inference and includes actual source lengths, not
    # padded zeros masquerading as measured reference duration.
    with tempfile.TemporaryDirectory(prefix="domiso-acoustic-") as directory:
        path = Path(directory) / "bank.npz"
        bank.save(path)
        restored = TemplateBank.load(path)
        for key in ("templates", "weights", "reference_audio", "reference_lengths"):
            np.testing.assert_array_equal(getattr(bank, key), getattr(restored, key))
        assert not restored.reference_waveform(0, 0).flags.writeable
    report["bank_round_trip"] = "passed"

    frontend = StreamingAcousticFrontEnd(bank)
    silence = np.zeros(HOP_SAMPLES, np.float32)
    for _ in range(100):
        evidence = frontend.push(silence)
        assert not evidence.onset and evidence.rms == 0
        assert np.all(evidence.note_confidence == 0)
    for invalid in (np.zeros(HOP_SAMPLES - 1), np.full(HOP_SAMPLES, np.nan)):
        try:
            frontend.push(invalid)
        except ValueError:
            pass
        else:
            raise AssertionError("invalid audio accepted")
    report["silence_and_input_validation"] = "passed"

    # A steady carrier must not become repeated notes; a prefix's measurements
    # are identical regardless of which audio is pushed later.
    time = np.arange(SAMPLE_RATE, dtype=np.float32) / SAMPLE_RATE
    stationary = (0.1 * np.sin(2 * np.pi * 440 * time)).astype(np.float32)
    evidence = _run(bank, 0, stationary)
    tail_onsets = sum(frame.onset for frame in evidence[16:])
    assert tail_onsets == 0, f"stationary tone generated {tail_onsets} new onsets"
    frontend.reset()
    first = frontend.push(stationary[:HOP_SAMPLES])
    saved_activation = first.note_activation.copy()
    for chunk in np.split(stationary[:1600], 10):
        frontend.push(chunk)
    np.testing.assert_array_equal(first.note_activation, saved_activation)
    frontend.reset()
    replay = frontend.push(stationary[:HOP_SAMPLES])
    np.testing.assert_array_equal(first.note_activation, replay.note_activation)
    assert first.sample_end == replay.sample_end == HOP_SAMPLES
    report["stationary_tail_reset_and_result_ownership"] = "passed"

    # Gain and mild fixed EQ vary the input while note identity remains known.
    dictionary_checks = []
    for instrument, name in enumerate(INSTRUMENTS):
        correct = 0
        onset_hits = 0
        for note in range(21):
            source = bank.reference_waveform(instrument, note)[:1600]
            filtered = (source * 0.7 + np.r_[0.0, source[:-1]] * 0.3).astype(np.float32)
            audio = np.r_[np.zeros(1600), filtered * (0.08 + note * 0.019)].astype(np.float32)
            frames = _run(bank, instrument, audio)
            votes = [int(frame.note_confidence.argmax()) for frame in frames
                     if 120 <= frame.sample_end / 16 <= 170]
            predicted = max(set(votes), key=votes.count)
            correct += int(predicted == note)
            onset_hits += int(any(frame.onset and 100 <= frame.sample_end / 16 <= 140 for frame in frames))
        assert correct == 21, f"{name} dictionary construction: {correct}/21 notes"
        assert onset_hits == 21, f"{name} missing source sample starts: {onset_hits}/21"
        dictionary_checks.append({"instrument": name, "note_checks": correct, "onset_checks": onset_hits})
    report["source_dictionary_regression"] = dictionary_checks

    repeat_checks = []
    for instrument, name in enumerate(INSTRUMENTS):
        audio = np.zeros(SAMPLE_RATE * 3, np.float32)
        source = bank.reference_waveform(instrument, 7) * 0.3
        starts = [1600 + 1920 * index for index in range(6)]
        for start in starts:
            length = min(len(source), len(audio) - start)
            audio[start : start + length] += source[:length]
        frames = _run(bank, instrument, audio)
        onsets = [frame.sample_end for frame in frames if frame.onset]
        matched = [min((end - start for end in onsets if start <= end <= start + 640), default=None)
                   for start in starts]
        assert all(delay is not None for delay in matched), f"{name} 120ms repeated-note attack missing: {matched}"
        # Keep raw tail detections visible: this front end is acoustic evidence,
        # not a player discriminator or a replacement for the neural decoder.
        extra = sum(not any(start <= end <= start + 640 for start in starts) for end in onsets)
        repeat_checks.append({"instrument": name, "matched_attacks": len(matched),
                              "delay_ms": [delay * 1000 / SAMPLE_RATE for delay in matched],
                              "advisory_tail_candidates": extra})
    report["six_same_note_repeats_at_120ms"] = repeat_checks

    frontend = StreamingAcousticFrontEnd(bank)
    times = []
    for index in range(500):
        started = perf_counter()
        frontend.push(stationary[index % 100 * HOP_SAMPLES : (index % 100 + 1) * HOP_SAMPLES])
        times.append((perf_counter() - started) * 1000)
    report["cpu_ms_per_10ms_hop"] = {"median": float(np.median(times)), "p95": float(np.quantile(times, .95))}
    report["checks_passed"] = True
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bank", type=Path, default=Path("artifacts/f4-optimization-20260915/acoustic_templates.npz"))
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    report = run_checks(TemplateBank.load(args.bank))
    encoded = json.dumps(report, indent=2, ensure_ascii=False)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(encoded + "\n", encoding="utf-8")
    print(encoded)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
