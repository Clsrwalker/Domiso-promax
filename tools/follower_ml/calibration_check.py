"""Check an existing own-only profile against a new isolated recording.

This is an explicit offline check, never an estimate learned from duet audio.
Record at least three separated keys twice using calibration_recording, then:

python -m tools.follower_ml.calibration_check PROFILE.json RECORDING.wav ANNOTATIONS.json --bank BANK.npz

The reference profile is never changed. A passed subset checks those keys and
the present recording only; it cannot guarantee unchanged future game volume,
unplayed keys, or prove that another player was silent during recording.
The delay measurement includes key-poll timing error. A timing mismatch asks
for a better measurement; it does not prove that the game's latency changed.
"""
from __future__ import annotations

import argparse
import json
from dataclasses import asdict, dataclass
from pathlib import Path

import numpy as np

from .common import SAMPLE_RATE
from .self_calibration import SelfCalibration, build_from_wav


@dataclass(frozen=True)
class CheckLimits:
    minimum_notes: int = 3
    gain_relative_tolerance: float = 0.10
    shape_relative_tolerance: float = 0.10
    delay_tolerance_ms: float = 3.0
    anchor_search_ms: float = 5.0


def compare_profiles(reference: SelfCalibration, check: SelfCalibration,
                     *, bank=None, limits: CheckLimits | None = None) -> dict:
    limits = limits or CheckLimits()
    if (not 1 <= limits.minimum_notes <= 21
            or not all(np.isfinite(value) and value >= 0 for value in (
                limits.gain_relative_tolerance, limits.shape_relative_tolerance,
                limits.delay_tolerance_ms, limits.anchor_search_ms))
            or limits.anchor_search_ms > 10.0):
        raise ValueError("invalid own-only check limits")
    reference.validate(bank)
    check.validate(bank, instrument_index=reference.instrument_index)
    notes = sorted(set(reference.notes) & set(check.notes))
    if len(notes) < limits.minimum_notes:
        raise ValueError(f"own-only check requires at least {limits.minimum_notes} shared calibrated keys")
    maximum_shift = round(limits.anchor_search_ms * SAMPLE_RATE / 1000)
    measurements = []
    for note in notes:
        original, current = reference.get(note), check.get(note)
        if reference.metadata["reference_sha256"][str(note)] != check.metadata["reference_sha256"][str(note)]:
            raise ValueError(f"note {note}: check uses a different source bank")
        # Onset thresholding may trim a few more/less samples. Align those
        # anchors before comparing amplitude, shape and physical delay.
        best = None
        for shift in range(-maximum_shift, maximum_shift + 1):
            old = original.waveform[max(shift, 0):]
            new = current.waveform[max(-shift, 0):]
            count = max(len(old), len(new))
            old = np.pad(old, (0, count - len(old))).astype(np.float64)
            new = np.pad(new, (0, count - len(new))).astype(np.float64)
            energy = float(old @ old)
            dot = float(old @ new)
            gain = dot / max(energy, 1e-12)
            error = float(np.linalg.norm(new - gain * old) / max(np.linalg.norm(new), 1e-12))
            # Whole measured tails participate, including zero padding. A
            # longer room tail must not disappear by comparing only attacks.
            if best is None or error < best[0]:
                best = (error, shift, gain)
        shape_error, shift, gain = best
        delay_change = current.delay_ms - original.delay_ms - shift * 1000 / SAMPLE_RATE
        reasons = []
        if abs(gain - 1.0) > limits.gain_relative_tolerance:
            reasons.append("volume_changed")
        if shape_error > limits.shape_relative_tolerance:
            reasons.append("waveform_or_room_changed")
        if abs(delay_change) > limits.delay_tolerance_ms:
            reasons.append("measured_play_to_audio_delay_changed")
        if maximum_shift and abs(shift) == maximum_shift:
            reasons.append("waveform_alignment_at_search_limit")
        measurements.append({"note": note, "gain_ratio": gain,
                             "shape_relative_error": shape_error,
                             "delay_change_ms": delay_change, "anchor_shift_samples": shift,
                             "passed": not reasons, "reasons": reasons})
    unchecked = sorted(set(reference.notes) - set(notes))
    passed = all(item["passed"] for item in measurements)
    source = check.metadata.get("source", {})
    source = source if isinstance(source, dict) else {}
    recording = source.get("recording_metadata", {})
    if not isinstance(recording, dict):
        raise ValueError("fresh check recording_metadata must be an object")
    if source.get("synthetic_test_only") is True or recording.get("synthetic_test_only") is True:
        endpoint = {"status": "unverified_synthetic_check",
                    "reason": "synthetic check cannot establish the current physical endpoint"}
    elif all(recording.get(key) is not None for key in (
            "device_name", "capture_sample_rate", "channels_averaged")):
        from .reference_capture import validate_calibration_endpoint

        if not isinstance(recording["device_name"], str) or not recording["device_name"].strip():
            raise ValueError("fresh check has an invalid device_name")
        for field in ("capture_sample_rate", "channels_averaged"):
            raw = recording[field]
            try:
                number = float(raw)
            except (TypeError, ValueError):
                number = float("nan")
            if isinstance(raw, bool) or not np.isfinite(number) or number <= 0 or number != int(number):
                raise ValueError(f"fresh check has an invalid {field}; expected a positive integer")
        endpoint = validate_calibration_endpoint(reference,
            {"name": recording["device_name"], "index": recording.get("device_index")},
            int(recording["capture_sample_rate"]), int(recording["channels_averaged"]))
    else:
        endpoint = {"status": "unverified_check_recording",
                    "reason": "fresh own-only recording lacks complete endpoint declarations"}
    return {"passed": passed,
            "status": ("checked_subset_compatible" if unchecked else "checked_profile_compatible")
                      if passed else "recalibration_required",
            "checked_notes": notes, "unchecked_notes": unchecked,
            "limits": asdict(limits), "measurements": measurements,
            "endpoint_validation": endpoint,
            "profile_updated": False,
            "timing_limit": "Measured delay includes key-poll uncertainty; a mismatch is not proof of changed game latency.",
            "scope": "new declared-own-only recording; checked keys only; not continuous duet validation"}


def main() -> int:
    from .acoustic_frontend import TemplateBank

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", type=Path)
    parser.add_argument("wav", type=Path)
    parser.add_argument("annotations", type=Path)
    parser.add_argument("--bank", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    bank = TemplateBank.load(args.bank)
    reference = SelfCalibration.load(args.profile)
    check = build_from_wav(args.wav, args.annotations, bank)
    report = compare_profiles(reference, check, bank=bank)
    payload = json.dumps(report, ensure_ascii=False, indent=2)
    if args.output:
        # A check report must not accidentally replace a profile or recording.
        if args.output.resolve() in {args.profile.resolve(), args.wav.resolve(),
                                      args.annotations.resolve(), args.bank.resolve()}:
            raise ValueError("check report output must differ from all input files")
        args.output.parent.mkdir(parents=True, exist_ok=True)
        with args.output.open("x", encoding="utf-8") as output:
            output.write(payload + "\n")
    print(payload)
    return 0 if report["passed"] else 2


if __name__ == "__main__":
    raise SystemExit(main())
