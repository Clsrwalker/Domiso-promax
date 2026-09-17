"""Offline checks of volume, room, delay and onset-anchor revalidation."""
from __future__ import annotations

import argparse
import copy
import json
from dataclasses import replace
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .calibration_check import compare_profiles
from .self_calibration import SelfCalibration


def run(profile: SelfCalibration, bank: TemplateBank) -> dict:
    subset = (5, 9, 12)

    def changed(gain=1.0, delay=0.0, shift=0, room=False):
        records = {}
        for note in subset:
            record = profile.get(note)
            waveform = record.waveform.copy() * gain
            if room:
                altered = np.pad(waveform, (0, 1100))
                altered[1100:] += waveform * .4
                waveform = altered
            if shift >= 0:
                waveform = waveform[shift:]
            else:
                waveform = np.pad(waveform, (-shift, 0))
            records[note] = replace(record, waveform=waveform,
                                    delay_ms=record.delay_ms + delay + shift / 16.0)
        return SelfCalibration(profile.instrument_index, records, copy.deepcopy(profile.metadata))

    reports = {}
    for name, candidate, expected in (
        ("unchanged", changed(), True),
        ("quieter", changed(gain=.70), False),
        ("louder", changed(gain=1.30), False),
        ("late_render", changed(delay=12), False),
        ("room_tail", changed(room=True), False),
        ("later_threshold_anchor", changed(shift=2), True),
        ("earlier_threshold_anchor", changed(shift=-2), True),
    ):
        result = compare_profiles(profile, candidate, bank=bank)
        assert result["passed"] is expected, (name, result)
        assert result["checked_notes"] == list(subset)
        assert result["unchecked_notes"] == sorted(set(profile.notes) - set(subset))
        assert result["profile_updated"] is False
        reports[name] = result
    assert all("volume_changed" in x["reasons"] for x in reports["louder"]["measurements"])
    assert all("volume_changed" in x["reasons"] for x in reports["quieter"]["measurements"])
    assert all("measured_play_to_audio_delay_changed" in x["reasons"] for x in reports["late_render"]["measurements"])
    assert all("waveform_or_room_changed" in x["reasons"] for x in reports["room_tail"]["measurements"])
    for name in ("later_threshold_anchor", "earlier_threshold_anchor"):
        assert all(abs(x["delay_change_ms"]) < .001 for x in reports[name]["measurements"])
    too_short = changed()
    too_short.notes.pop(12)
    try:
        compare_profiles(profile, too_short, bank=bank)
    except ValueError:
        pass
    else:
        raise AssertionError("two notes were accepted as a three-note check")
    # Different endpoint identity must fail even when the copied waveforms
    # happen to match. Metadata-only agreement is reported separately from
    # the new recording's signal measurements.
    declared = copy.deepcopy(profile)
    declared.metadata["source"] = {"recording_metadata": {
        "device_name": "Recorded speakers", "capture_sample_rate": 48000, "channels_averaged": 2}}
    candidate = changed()
    candidate.metadata["source"] = {"recording_metadata": {
        "device_name": "Other speakers", "capture_sample_rate": 48000, "channels_averaged": 2}}
    try:
        compare_profiles(declared, candidate, bank=bank)
    except ValueError as error:
        assert "endpoint mismatch" in str(error)
    else:
        raise AssertionError("different endpoint was accepted")
    candidate.metadata["source"]["recording_metadata"]["device_name"] = "Recorded speakers"
    assert compare_profiles(declared, candidate, bank=bank)["endpoint_validation"]["status"] == "declared_endpoint_matched"
    candidate.metadata["source"]["recording_metadata"]["synthetic_test_only"] = True
    assert compare_profiles(declared, candidate, bank=bank)["endpoint_validation"]["status"] == "unverified_synthetic_check"
    del candidate.metadata["source"]["recording_metadata"]["synthetic_test_only"]
    for field, invalid in (("capture_sample_rate", 48000.9), ("channels_averaged", 2.9), ("channels_averaged", True)):
        declaration = candidate.metadata["source"]["recording_metadata"]
        original = declaration[field]
        declaration[field] = invalid
        try:
            compare_profiles(declared, candidate, bank=bank)
        except ValueError as error:
            assert "positive integer" in str(error)
        else:
            raise AssertionError("fractional/bool fresh endpoint declaration accepted")
        finally:
            declaration[field] = original
    return {"scope": "measured-profile perturbations only; not live game validation",
            "checks_passed": True, "partial_coverage_explicit": True,
            "insufficient_notes_rejected": True, "changed_endpoint_rejected": True,
            "synthetic_and_invalid_fresh_endpoint_checks": True, "cases": reports}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", required=True, type=Path)
    parser.add_argument("--bank", required=True, type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    report = run(SelfCalibration.load(args.profile), TemplateBank.load(args.bank))
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({key: value for key, value in report.items() if key != "cases"}))


if __name__ == "__main__":
    main()
