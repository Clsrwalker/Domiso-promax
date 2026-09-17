"""Offline calibrated-event safety regressions; no audio device, UDP or keys.

Uses the real ONNX model, bank and independent round-two profile/duet fixtures.
Unit queue cases isolate publication rules; they are not recognition-accuracy
claims. A failing integration still writes a report with the observed events.
"""
from __future__ import annotations

import argparse
import copy
from dataclasses import replace
import json
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .common import HOP_SAMPLES, NOTE_COUNT, SAMPLE_RATE
from .echo_reference import OutputEchoTracker
from .runtime import FollowerInference, load_runtime_manifest
from .self_calibration import SelfCalibration


def event(note=9):
    return (1 << note, note, .9, .9, 1 << note, (note,), (.9,), .8, 0)


def queue_only():
    inference = object.__new__(FollowerInference)
    inference._ready_echo_events = []
    inference._emitted_echo_events = []
    inference.echo_event_drops = 0
    inference.last_event_audio_ms = 0.
    return inference


def check_queue():
    checks = []
    inference = queue_only()
    assert inference._queue_echo_event(1000., event(), 1000.)
    assert inference._take_echo_event(1000.) == event()
    # The same repaired attack, including its near-identical re-interpretation,
    # cannot appear a second time after it already reached the caller.
    assert not inference._queue_echo_event(1000., event(), 1040.)
    assert not inference._queue_echo_event(1010., event(12), 1040.)
    assert inference._take_echo_event(1040.) is None
    checks.append("duplicate/reinterpreted already-emitted attack rejected after repair")

    inference = queue_only()
    for timestamp, note in ((960., 12), (900., 5), (930., 9)):
        assert inference._queue_echo_event(timestamp, event(note), 970.)
    assert [item[0] for item in inference._ready_echo_events] == [900., 930., 960.]
    emitted = []
    for now in (970., 980., 990.):
        value = inference._take_echo_event(now)
        emitted.append((inference.last_event_audio_ms, value[1]))
    assert emitted == [(900., 5), (930., 9), (960., 12)]
    checks.append("queue insertion and publication ordered by captured timestamp")

    inference = queue_only()
    assert not inference._queue_echo_event(919.999, event(), 1000.)
    assert not inference._queue_echo_event(1000.001, event(), 1000.)
    assert not inference._queue_echo_event(float("nan"), event(), 1000.)
    assert inference._queue_echo_event(920., event(), 1000.)
    assert inference._take_echo_event(1000.) is not None  # exact 80ms boundary
    inference = queue_only()
    assert inference._queue_echo_event(1000., event(), 1000.)
    assert inference._take_echo_event(1080.001) is None  # expires while queued
    inference._ready_echo_events = [(1200., event())]
    assert inference._take_echo_event(1100.) is None  # defensive publication guard
    checks.append("future/nonfinite/older-than-80ms events blocked on enqueue and publication")

    inference = queue_only()
    assert inference._queue_echo_event(1000., event(12), 1000.)
    assert inference._take_echo_event(1000.) == event(12)
    assert not inference._queue_echo_event(990., event(5), 1040.)
    # Simulate a previously queued old candidate surviving a history rewrite.
    inference._ready_echo_events = [(980., event(5)), (1040., event(7))]
    assert inference._take_echo_event(1050.) == event(7)
    assert inference.last_event_audio_ms == 1040.
    checks.append("a newer published note forbids old catch-up, including an old queued candidate")

    repeats = {}
    for interval in (60., 75., 90., 120.):
        inference = queue_only()
        observed = []
        for index in range(6):
            stamp = 1000. + index * interval
            assert inference._queue_echo_event(stamp, event(9), stamp + 10.)
            assert inference._take_echo_event(stamp + 10.) == event(9)
            observed.append(inference.last_event_audio_ms)
        assert np.allclose(np.diff(observed), interval)
        repeats[str(int(interval))] = observed
    checks.append("legitimate same-note repeats at 60/75/90/120ms survive without pitch blacklisting")
    return {"passed": True, "checks": checks, "same_note_repeat_timestamps_ms": repeats}


def check_reset(model, bank, profile):
    inference = FollowerInference(model, acoustic_bank=bank, self_calibration=profile)
    inference.note_output(9, 100., 20., 0)
    inference.push(np.zeros(HOP_SAMPLES, np.float32), frame_end_ms=110.)
    inference._queue_echo_event(110., event(), 110.)
    inference._take_echo_event(110.)
    inference._queue_echo_event(150., event(12), 150.)
    inference._pending_echo_events.append((155., event(5)))
    inference._pending_fallback[155.] = event(5)
    assert inference._audio_history and inference._emitted_echo_events and inference._ready_echo_events
    inference.reset_stream()
    assert not inference._ready_echo_events and not inference._emitted_echo_events
    assert not inference._pending_echo_events and not inference._pending_fallback and not inference._audio_history
    assert inference.last_event_audio_ms == 0 and inference._stream_first_end_ms is None
    assert not inference.echo.references and not np.any(inference._shadow_suppressed_until)
    assert inference._shadow.frame_index == 0 and not np.any(inference.hidden)
    assert inference._queue_echo_event(10., event(), 10.)
    assert inference._take_echo_event(10.) == event()
    return {"passed": True, "check": "reset clears pending/ready/emitted/fallback/history and old clock state"}


def check_delayed_reference(bank, profile):
    note, sent_ms, delay_ms = 9, 100., 200.
    record = replace(profile.get(note), delay_ms=delay_ms)
    notes = dict(profile.notes)
    notes[note] = record
    # Deliberately in-memory unit fixture. No derived profile is saved or
    # mistaken for an independently measured 200ms real-game calibration.
    delayed = SelfCalibration(profile.instrument_index, notes, copy.deepcopy(profile.metadata))
    tracker = OutputEchoTracker(bank, 0, calibration=delayed)
    tracker.note_output(note, sent_ms, 20., 0)
    reference = tracker.references[0]
    deadline = tracker.fit_deadline_ms(reference)
    guard = tracker.guard_duration_ms(reference)
    assert deadline > 200. and guard == 0.
    signal = np.zeros(16000, np.float32)
    onset = round((sent_ms + delay_ms) * 16)
    count = min(len(record.waveform), len(signal)-onset)
    signal[onset:onset+count] = record.waveform[:count]
    residuals = []
    survived = False
    for offset in range(0, len(signal), HOP_SAMPLES):
        end = (offset + HOP_SAMPLES)/16
        evidence = tracker.push(signal[offset:offset+HOP_SAMPLES], end)
        if end == sent_ms + 170.:
            survived = bool(tracker.references and not reference.matched and not evidence.suppressed[note])
        residuals.append(evidence.residual)
    residual = np.concatenate(residuals)
    assert survived, "200ms measured render was removed at the legacy 165ms deadline"
    assert tracker.matched_total == 1 and reference.matched_at_ms > sent_ms + 165.
    assert abs(tracker.last_delay_ms - delay_ms) <= .125
    start = round((reference.matched_at_ms + 10.) * 16)
    ratio = float(np.linalg.norm(residual[start:]) / np.linalg.norm(signal[start:]))
    assert ratio < .001, ratio

    absent = OutputEchoTracker(bank, 0, calibration=delayed)
    absent.note_output(note, sent_ms, 20., 0)
    retired_at = None
    for offset in range(0, 16000, HOP_SAMPLES):
        end = (offset + HOP_SAMPLES)/16
        evidence = absent.push(np.zeros(HOP_SAMPLES, np.float32), end)
        assert evidence.matched_references == 0 and evidence.removed_rms == 0
        if not absent.references and retired_at is None:
            retired_at = end
        if end == sent_ms + 170.:
            assert absent.references and not evidence.suppressed[note]
    assert absent.matched_total == 0 and absent.unmatched_total == 1
    assert retired_at is not None and sent_ms + max(deadline, guard) < retired_at <= sent_ms + max(deadline, guard) + 10.
    return {"passed": True, "in_memory_delay_override_ms": delay_ms, "command_duration_ms": 20.,
            "fit_deadline_age_ms": deadline, "guard_duration_ms": guard,
            "matched_at_ms": reference.matched_at_ms, "measured_delay_ms": tracker.last_delay_ms,
            "matched_residual_relative_rms": ratio, "absent_render_retired_at_ms": retired_at}


def replay_fixture(model, bank, profile, fixture_path, *, masked):
    from scipy.io import wavfile
    metadata = json.loads(fixture_path.read_text(encoding="utf-8"))
    rate, raw = wavfile.read(fixture_path.parent / metadata["wav"])
    assert rate == SAMPLE_RATE and raw.ndim == 1
    samples = raw.astype(np.float32)
    if np.issubdtype(raw.dtype, np.integer):
        samples /= float(2 ** (np.iinfo(raw.dtype).bits - 1))
    return replay_audio(model, bank, profile, samples, metadata["play_commands"], masked=masked)


def replay_audio(model, bank, profile, samples, play_commands, *, masked,
                 simulate_legacy_shadow_mask=False):
    inference = FollowerInference(model, acoustic_bank=bank, self_calibration=profile)
    current_clock = [0.]
    if simulate_legacy_shadow_mask:
        # Sensitivity control only: reproduce the previous shadow call which
        # forwarded the own-note guard but omitted the caller's external mask.
        # This modifies only this disposable test instance, never source files.
        original_shadow_push = inference._shadow.push
        def legacy_shadow_push(hop, suppressed=None, score_guide=None, **kwargs):
            return original_shadow_push(hop, inference._shadow_suppressed_until > current_clock[0],
                                        score_guide, **kwargs)
        inference._shadow.push = legacy_shadow_push
    # Only causal commanded notes/times enter the recognizer. Target labels,
    # true render delay/gain and clean stems remain unused by this regression.
    commands = sorted(play_commands, key=lambda item: item["timestamp_ms"])
    next_command = 0
    emitted = []
    repairs = 0
    external_history_frames = 0
    for first in range(0, len(samples), HOP_SAMPLES):
        end_ms = (first + HOP_SAMPLES) / 16
        current_clock[0] = end_ms
        while next_command < len(commands) and commands[next_command]["timestamp_ms"] <= end_ms:
            command = commands[next_command]
            inference.note_output(command["note"], command["timestamp_ms"], command["duration_ms"], command["instrument_index"])
            next_command += 1
        mask = np.ones(NOTE_COUNT, dtype=bool) if masked else None
        hop = samples[first:first+HOP_SAMPLES]
        if len(hop) < HOP_SAMPLES:
            hop = np.pad(hop, (0, HOP_SAMPLES-len(hop)))
        value, _ = inference.push(hop, mask, frame_end_ms=end_ms)
        if any(reference.matched and reference.matched_at_ms == end_ms for reference in inference.echo.references):
            repairs += 1
        if masked:
            mask[:] = False  # external callers can reuse their original array
            for history in inference._audio_history:
                assert np.all(history["external_suppressed"]), "history lost/corrupted caller's suppression mask"
            external_history_frames += 1
        if value is not None:
            emitted.append({"note": value[1], "audio_ms": inference.last_event_audio_ms,
                            "published_ms": end_ms, "source": value[8]})
    assert all(0 <= item["published_ms"] - item["audio_ms"] <= 80. for item in emitted)
    assert all(current["audio_ms"] - previous["audio_ms"] > 20.
               for previous, current in zip(emitted, emitted[1:])), "replay published old/duplicate catch-up notes"
    return {"events": emitted, "matched_references": inference.echo.matched_total,
            "history_repair_triggers": repairs, "verified_external_history_frames": external_history_frames}


def check_external_mask(model, bank, profile, fixture_dir):
    cases = []
    issues = []
    for name in ("HarmonicKey_exact_overlap", "HarmonicKey_near_20ms"):
        path = fixture_dir / (name + ".json")
        positive = replay_fixture(model, bank, profile, path, masked=False)
        masked = replay_fixture(model, bank, profile, path, masked=True)
        if not positive["events"]:
            issues.append(f"{name}: unmasked positive control was silent")
        if not masked["matched_references"] or not masked["history_repair_triggers"]:
            issues.append(f"{name}: calibrated-match/history-repair path was not exercised")
        if masked["events"]:
            issues.append(f"{name}: {len(masked['events'])} events escaped an all-21-notes external mask")
        cases.append({"fixture": name, "unmasked": positive, "externally_masked": masked})
    # A measured slow own render leaves time for the shadow fallback to hear
    # an earlier, different peer key. Same-note overlap fixtures alone can miss
    # this bug because the own-note guard already hides their shadow events.
    own_note, peer_note = 9, 12
    notes = dict(profile.notes)
    notes[own_note] = replace(notes[own_note], delay_ms=200.)
    slow_profile = SelfCalibration(0, notes, copy.deepcopy(profile.metadata))
    samples = np.zeros(SAMPLE_RATE, np.float32)
    for signal, onset_ms, gain in ((notes[own_note].waveform, 300., 1.),
                                   (bank.reference_waveform(0, peer_note), 140., .65)):
        first = round(onset_ms * 16)
        count = min(len(signal), len(samples) - first)
        samples[first:first+count] += signal[:count] * gain
    commands = [dict(note=own_note, timestamp_ms=100., duration_ms=20., instrument_index=0)]
    masked = replay_audio(model, bank, slow_profile, samples, commands, masked=True)
    legacy = replay_audio(model, bank, slow_profile, samples, commands, masked=True,
                          simulate_legacy_shadow_mask=True)
    if masked["events"]:
        issues.append("slow_render_earlier_other_key: shadow fallback escaped the all-note external mask")
    if not masked["matched_references"] or not masked["history_repair_triggers"]:
        issues.append("slow_render_earlier_other_key: matching/repair path was not exercised")
    if legacy["events"]:
        issues.append("slow_render_earlier_other_key: unused shadow result bypassed the external mask")
    cases.append({"fixture": "in_memory_200ms_own_render_with_earlier_different_peer_key",
                  "externally_masked": masked,
                  "deliberately_injected_legacy_shadow_mask_omission": legacy})
    return {"passed": not issues, "issues": issues, "cases": cases}


def run_checks(bank, model, profile, fixture_dir):
    results = {}
    for name, operation in (
        ("causal_event_queue", check_queue),
        ("stream_reset", lambda: check_reset(model, bank, profile)),
        ("delayed_calibrated_reference_lifecycle", lambda: check_delayed_reference(bank, profile)),
        ("external_mask_during_calibrated_history_repair", lambda: check_external_mask(model, bank, profile, fixture_dir)),
    ):
        try:
            results[name] = operation()
        except Exception as error:
            results[name] = {"passed": False, "error_type": type(error).__name__, "error": str(error)}
    return {"scope": "hardware-free real ONNX/profile/duet replay plus isolated publication/lifecycle checks",
            "synthetic_audio_only": True, "groups": results,
            "checks_passed": all(item["passed"] for item in results.values())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bank", type=Path, default=Path("artifacts/f4-optimization-20260915/acoustic_templates.npz"))
    parser.add_argument("--manifest", type=Path, default=Path("Domiso/follower_runtime/models/manifest.json"))
    parser.add_argument("--profile", type=Path, default=Path("artifacts/f4-optimization-round2-20260915/derived_profiles/HarmonicKey_dry35.json"))
    parser.add_argument("--fixtures", type=Path, default=Path("artifacts/f4-optimization-round2-20260915/duet_fixtures"))
    parser.add_argument("--output", type=Path, default=Path("artifacts/f4-optimization-round3-20260915/calibrated_event_safety.json"))
    args = parser.parse_args()
    bank = TemplateBank.load(args.bank)
    profile = SelfCalibration.load(args.profile)
    profile.validate(bank, instrument_index=0)
    result = run_checks(bank, load_runtime_manifest(args.manifest, "HarmonicKey"), profile, args.fixtures)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(result, indent=2)
    args.output.write_text(payload + "\n", encoding="utf-8")
    print(payload)
    return 0 if result["checks_passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
