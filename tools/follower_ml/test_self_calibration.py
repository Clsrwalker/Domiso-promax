"""Own-only calibration tests using synthetic recordings; no devices or keys."""

from __future__ import annotations

import argparse
import hashlib
import json
import tempfile
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .common import SAMPLE_RATE
from .self_calibration import (CalibrationError, CalibrationTrial, SelfCalibration,
                               build_calibration, build_from_wav)


def colour(source: np.ndarray) -> np.ndarray:
    # Fixed own-output EQ and a separate delayed room tail. The builder receives
    # only recorded audio and the PLAY/window annotations, never these values.
    filtered = np.convolve(source, np.asarray([.60, .27, .13], np.float32))
    tail = round(.028 * SAMPLE_RATE)
    result = np.zeros(len(filtered) + tail, np.float32)
    result[:len(filtered)] += filtered
    result[tail:] += filtered * .17
    return result


def make_recording(bank, instrument, notes=(0, 9, 20), *, gains=(.4, .4),
                   delays=(35., 35.), coloured=False, seed=10):
    rng = np.random.default_rng(seed)
    longest_ms = max(len(bank.reference_waveform(instrument, note)) for note in notes) / 16
    trial_ms = max(3200., float(np.ceil((longest_ms + 1000.) / 100) * 100))
    duration = len(notes) * len(gains) * trial_ms / 1000
    audio = rng.normal(0, 1e-6, round(duration * SAMPLE_RATE)).astype(np.float32)
    trials = []
    truths = []
    for note in notes:
        source = bank.reference_waveform(instrument, note)
        if coloured:
            source = colour(source)
        for take, gain in enumerate(gains):
            window_start = len(trials) * trial_ms
            play_ms = window_start + 200.
            onset = round((play_ms + delays[take]) * SAMPLE_RATE / 1000)
            audio[onset:onset + len(source)] += source * gain
            trials.append(CalibrationTrial(note, play_ms, window_start, window_start + trial_ms))
            truths.append((source * gain, delays[take]))
    return audio, trials, truths


def expect_rejected(operation, label):
    try:
        operation()
    except CalibrationError as error:
        return {"case": label, "rejected": str(error)}
    raise AssertionError(f"invalid calibration accepted: {label}")


def run_checks(bank: TemplateBank, output_dir: Path | None = None) -> dict:
    measurements = []
    profiles = []
    for instrument in range(3):
        for coloured in (False, True):
            delay = 90. if coloured else 35.
            audio, trials, _ = make_recording(bank, instrument, delays=(delay, delay), coloured=coloured)
            profile = build_calibration(audio, SAMPLE_RATE, instrument, trials, bank, own_only=True)
            profile.validate(bank, instrument_index=instrument, required_notes=(0, 9, 20))
            assert profile.get(1) is None  # missing is explicit, never inferred
            # A third independent recording is not given to the builder. Test
            # direct fixed-waveform subtraction with no gain/delay refitting.
            _, _, held_out = make_recording(bank, instrument, gains=(.4,), delays=(delay,),
                                           coloured=coloured, seed=501)
            ratios = []
            for note, (truth, true_delay) in zip((0, 9, 20), held_out):
                record = profile.get(note)
                assert record.repetitions == 2 and record.delay_std_ms <= .1 and record.gain_cv < .001
                assert not record.waveform.flags.writeable
                assert true_delay <= record.delay_ms <= true_delay + 4.0
                size = max(len(truth), len(record.waveform)) + round(SAMPLE_RATE * .5)
                observed = np.zeros(size, np.float32)
                expected = np.zeros(size, np.float32)
                true_start = round(true_delay * SAMPLE_RATE / 1000)
                estimated_start = round(record.delay_ms * SAMPLE_RATE / 1000)
                observed[true_start:true_start + len(truth)] = truth
                expected[estimated_start:estimated_start + len(record.waveform)] = record.waveform
                error = float(np.linalg.norm(observed - expected) / np.linalg.norm(observed))
                assert error < .002, f"phase/absolute-scale reconstruction failed: {instrument}/{note}: {error}"
                ratios.append(error)
            measurements.append({"instrument_index": instrument, "colouration": coloured,
                                 "third_take_fixed_reference_relative_rms_error": ratios,
                                 "detected_delays_ms": {str(n): profile.get(n).delay_ms for n in profile.notes}})
            profiles.append(profile)
    # Stable references fail clearly if the bank identity or clock changes.
    profile = profiles[0]
    rejected = [
        expect_rejected(lambda: profile.validate(bank, instrument_index=1), "wrong own instrument"),
        expect_rejected(lambda: profile.validate(bank, sample_rate=48000), "wrong sample clock rate"),
        expect_rejected(lambda: profile.validate(bank, sample_clock="wall_clock_ms"), "ambiguous clock units"),
        expect_rejected(lambda: profile.validate(bank, required_notes=range(21)), "missing requested notes"),
    ]
    class WrongBank:
        def reference_waveform(self, instrument, note):
            return bank.reference_waveform(instrument, note) * .9
    rejected.append(expect_rejected(lambda: profile.validate(WrongBank()), "different source bank"))

    good, trials, _ = make_recording(bank, 0, notes=(9,))
    rejected.append(expect_rejected(lambda: build_calibration(good, SAMPLE_RATE, 0, trials, bank, own_only=False), "duet/unattested source"))
    rejected.append(expect_rejected(lambda: build_calibration(np.zeros_like(good), SAMPLE_RATE, 0, trials, bank, own_only=True), "silent recording"))
    rejected.append(expect_rejected(lambda: build_calibration(good, SAMPLE_RATE, 0, trials[:1], bank, own_only=True), "single take"))
    rejected.append(expect_rejected(lambda: build_calibration(good[:1000], SAMPLE_RATE, 0, trials, bank, own_only=True), "truncated recording"))
    bad_schedule = [CalibrationTrial(9, 200, 0, 3200), CalibrationTrial(9, 3400, 3100, 6400)]
    rejected.append(expect_rejected(lambda: build_calibration(good, SAMPLE_RATE, 0, bad_schedule, bank, own_only=True), "overlapping trial windows"))
    unstable, timing, _ = make_recording(bank, 0, notes=(9,), gains=(.3, .6))
    rejected.append(expect_rejected(lambda: build_calibration(unstable, SAMPLE_RATE, 0, timing, bank, own_only=True), "unstable absolute gain"))
    jitter, timing, _ = make_recording(bank, 0, notes=(9,), delays=(35., 50.))
    rejected.append(expect_rejected(lambda: build_calibration(jitter, SAMPLE_RATE, 0, timing, bank, own_only=True), "unstable output delay"))
    wrong_labels = [CalibrationTrial(1, item.play_ms, item.window_start_ms, item.window_end_ms) for item in trials]
    rejected.append(expect_rejected(lambda: build_calibration(good, SAMPLE_RATE, 0, wrong_labels, bank, own_only=True), "wrong/ambiguous note labels"))
    contaminated = good.copy()
    foreign = bank.reference_waveform(1, 14) * .3
    start = round(3.8 * SAMPLE_RATE)
    contaminated[start:start + len(foreign)] += foreign
    rejected.append(expect_rejected(lambda: build_calibration(contaminated, SAMPLE_RATE, 0, trials, bank, own_only=True), "inconsistent second-source tail"))

    with tempfile.TemporaryDirectory(prefix="domiso-self-calibration-") as folder:
        from scipy.io import wavfile
        folder = Path(folder)
        filename = profile.save(folder / "own-profile.json")
        loaded = SelfCalibration.load(filename)
        loaded.validate(bank)
        via_prefix = SelfCalibration.load(folder / "own-profile")
        for note, record in profile.notes.items():
            np.testing.assert_array_equal(record.waveform, loaded.get(note).waveform)
            assert via_prefix.get(note).delay_ms == record.delay_ms
        payload = filename.with_suffix(".npz")
        original = payload.read_bytes()
        payload.write_bytes(original[:-1] + bytes([original[-1] ^ 1]))
        rejected.append(expect_rejected(lambda: SelfCalibration.load(filename), "corrupted profile payload"))
        wav = folder / "own-only.wav"
        annotations = folder / "own-only.json"
        wavfile.write(wav, SAMPLE_RATE, good)
        recording_metadata = {"device": {"name": "test loopback", "index": 5},
                              "input_sample_rate": 48000, "game_pid": 1234,
                              "timing_quality": "portaudio_adc_mapped",
                              "wav_sha256": "must stay nested, never override the file hash"}
        annotations.write_text(json.dumps({"sample_clock": "wav_relative_ms", "own_only": True,
                                          "instrument_index": 0,
                                          "metadata": recording_metadata,
                                          "trials": [dict(note=t.note, play_ms=t.play_ms, window_start_ms=t.window_start_ms,
                                                          window_end_ms=t.window_end_ms) for t in trials]}), encoding="utf-8")
        from_file = build_from_wav(wav, annotations, bank)
        assert from_file.metadata["source"]["wav_sha256"] == hashlib.sha256(wav.read_bytes()).hexdigest()
        assert from_file.metadata["source"]["recording_metadata"] == recording_metadata
        metadata_roundtrip = SelfCalibration.load(from_file.save(folder / "with-recording-metadata"))
        assert metadata_roundtrip.metadata["source"]["recording_metadata"] == recording_metadata
        bad_annotation = json.loads(annotations.read_text(encoding="utf-8"))
        bad_annotation["metadata"] = ["metadata must be an object"]
        bad_annotations = folder / "bad-metadata.json"
        bad_annotations.write_text(json.dumps(bad_annotation), encoding="utf-8")
        rejected.append(expect_rejected(lambda: build_from_wav(wav, bad_annotations, bank), "invalid recording metadata"))
        if output_dir:
            # This is an explicitly synthetic test profile, never a user's
            # actual calibration and never loaded automatically by the app.
            from_file.metadata["source"]["synthetic_test_only"] = True
            from_file.save(output_dir / "synthetic_unit_profile.json")
    return {"scope": "synthetic own-only captures plus independent third takes; no device/game validation",
            "measurements": measurements, "rejections": rejected,
            "persistence": "JSON/prefix round trip, NPZ checksum, WAV/annotation hashes, and isolated recording metadata passed",
            "checks_passed": True}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bank", type=Path, default=Path("artifacts/f4-optimization-20260915/acoustic_templates.npz"))
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    output_dir = args.output.parent if args.output else None
    if output_dir:
        output_dir.mkdir(parents=True, exist_ok=True)
    result = run_checks(TemplateBank.load(args.bank), output_dir)
    encoded = json.dumps(result, indent=2)
    if args.output:
        args.output.write_text(encoded + "\n", encoding="utf-8")
    print(encoded)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
