"""Hardware-free recording acquisition tests; no capture, hooks or game keys."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import tempfile
from unittest.mock import patch
import wave

import numpy as np

from .audio_capture import AudioPacket, CallbackCapture
from .calibration_recording import OwnOnlyRecording, RecordingConfig, RecordingLimitReached
from .common import SAMPLE_RATE


def packet(samples, start_ms, rate=16000, **kwargs):
    options = dict(discontinuity=False, timing_quality="portaudio_adc", clock_uncertainty_ms=.02)
    options.update(kwargs)
    return AudioPacket(np.asarray(samples, dtype=np.float32), rate, start_ms, **options)


def session(*, config=None, rate=16000, armed=True):
    result = OwnOnlyRecording(rate, "HarmonicKey", own_only=True,
                              config=config or RecordingConfig(pre_ms=100, post_ms=500),
                              metadata={"device_name": "synthetic endpoint", "game_pid": 1234,
                                        "synthetic_test_only": True})
    result.capture_opened(10000.)
    if armed:
        result.arm(10000.)
    return result


def throws(kind, operation):
    try:
        operation()
    except kind:
        return
    raise AssertionError(f"expected {kind.__name__}")


def base_cases():
    checks = []
    unopened = OwnOnlyRecording(16000, "Lyre", own_only=True)
    throws(RuntimeError, lambda: unopened.arm(100))
    throws(RuntimeError, lambda: unopened.consume(packet([.1], 100)))
    throws(ValueError, lambda: OwnOnlyRecording(16000, "Same", own_only=True))
    throws(ValueError, lambda: OwnOnlyRecording(16000, "Lyre", own_only=False))
    checks.append("capture-open-before-arm and explicit own identity/declaration")

    recording = session(armed=False)
    recording.note_down(0, 10100.)
    recording.arm(10500.)
    recording.note_down(1, 10800.)
    recording.note_down(1, 11600.)
    raw = np.full(32000, .1, np.float32)
    recording.consume(packet(raw, 10000.))
    raw[:] = 0  # packets are owned copies, never references to callback storage
    recording.finish(12000.)
    report = recording.annotations()
    assert report["rejected_trials"][0]["reason"] == "not_armed"
    assert report["rejected_trials"][0]["sent_ms"] == 10100.
    assert report["trials"][0] == dict(note=1, play_ms=800., window_start_ms=700., window_end_ms=1300.)
    assert report["accepted_per_note"] == {"1": 1}  # final attack has incomplete tail
    assert not report["minimum_trials_met"]
    assert np.all(recording.audio() == np.float32(.1))
    checks.append("pre-READY timestamp retained; absolute QPC maps to WAV; truncated tail rejected; packet copied")

    def rejected_for(name, *, events=(10400.,), options=None, silence=False, clipped=False, gap=False):
        candidate = session()
        for when in events:
            candidate.note_down(0, when)
        audio = np.full(16000, 0 if silence else 1 if clipped else .1, np.float32)
        if gap:
            candidate.consume(packet(audio[:8000], 10000.))
            candidate.consume(packet(audio[8160:], 10510.))
        else:
            candidate.consume(packet(audio, 10000., **(options or {})))
        candidate.finish(11000.)
        value = candidate.annotations()
        assert not value["trials"], (name, value)
        assert all(item["reason"] == name for item in value["rejected_trials"]), value
        return value

    rejected_for("overlapping_note_windows", events=(10400., 10400.))
    rejected_for("overlapping_note_windows", events=(10400., 10410.))
    rejected_for("clipped_window", clipped=True)
    rejected_for("silent_window", silence=True)
    rejected_for("window_crosses_discontinuity", gap=True)
    rejected_for("window_crosses_discontinuity", options={"discontinuity": True})
    rejected_for("window_crosses_discontinuity", options={"dropped_packets": 1})
    rejected_for("window_crosses_discontinuity", options={"status_flags": 2})
    fallback = rejected_for("window_crosses_discontinuity", options={"timing_quality": "callback_estimated", "clock_uncertainty_ms": None})
    assert fallback["metadata"]["unknown_clock_uncertainty_packets"] == 1
    rejected_for("window_crosses_discontinuity", options={"clock_uncertainty_ms": 4.0})
    rejected_for("window_crosses_discontinuity", options={"clock_uncertainty_ms": float("nan")})
    rejected_for("window_crosses_discontinuity", options={"clock_uncertainty_ms": -1.0})
    nonfinite = session()
    nonfinite.note_down(0, 10400.)
    nonfinite.consume(packet(np.full(16000, np.nan), 10000.))
    assert nonfinite.annotations()["rejected_trials"][0]["reason"] == "window_crosses_discontinuity"
    assert np.isfinite(nonfinite.audio()).all()
    checks.append("simultaneous/nearby notes, clipped/silent audio, loss/gap/overflow and uncertain clocks fail closed")

    candidate = session()
    candidate.note_down(0, 10400., uncertainty_ms=11.)
    candidate.consume(packet(np.full(16000, .1), 10000.))
    assert candidate.annotations()["rejected_trials"][0]["reason"] == "uncertain_note_timestamp"
    candidate = session()
    candidate.note_down(0, 10400.)
    candidate.disarm(10600., "foreground_lost")
    candidate.consume(packet(np.full(16000, .1), 10000.))
    assert candidate.annotations()["rejected_trials"][0]["reason"] == "window_crosses_discontinuity"
    checks.append("uncertain physical polling and focus loss invalidate overlapping trials")

    bounded = session(config=RecordingConfig(pre_ms=100, post_ms=500, max_seconds=1, max_events=1, max_packets=1))
    bounded.note_down(0, 10400.)
    throws(RecordingLimitReached, lambda: bounded.note_down(0, 10401.))
    bounded.consume(packet(np.ones(16), 10000.))
    throws(RecordingLimitReached, lambda: bounded.consume(packet(np.ones(16), 10001.)))
    bounded = session(config=RecordingConfig(pre_ms=100, post_ms=500, max_seconds=1))
    throws(RecordingLimitReached, lambda: bounded.consume(packet(np.ones(16001), 10000.)))
    throws(ValueError, lambda: bounded.consume(packet(np.ones(16), 10000., rate=48000)))
    unsupported = session(rate=44100)
    throws(ValueError, unsupported.export_audio)
    checks.append("audio duration, packet journal and note journal bounded; changed or unmatched rates rejected")

    with tempfile.TemporaryDirectory(prefix="domiso-calibration-recording-") as tmp:
        candidate = session()
        candidate.note_down(2, 10400.)
        candidate.note_down(2, 11200.)
        candidate.consume(packet(np.full(28800, .123), 10000.))
        throws(RuntimeError, lambda: candidate.save(tmp))
        candidate.finish(11800.)
        saved = candidate.save(tmp)
        assert saved["minimum_trials_met"] and saved["instrument_index"] == 0
        assert saved["sample_clock"] == "wav_relative_ms"
        assert saved["metadata"]["device_name"] == "synthetic endpoint"
        with wave.open(str(Path(tmp) / "recording.wav")) as stream:
            assert (stream.getframerate(), stream.getnchannels()) == (16000, 1)
            decoded = np.frombuffer(stream.readframes(stream.getnframes()), dtype="<i2") / 32768
        assert abs(float(decoded.mean()) - .123) < 1 / 32768
        assert json.loads((Path(tmp) / "note_events.jsonl").read_text().splitlines()[0])["sent_ms"] == 10400.
        assert (Path(tmp) / "audio_packets.jsonl").is_file()
        throws(FileExistsError, lambda: candidate.save(tmp))
    checks.append("16k WAV exact scale, builder schema, original journals and no accidental overwrite")
    return checks


def integration_48k(bank):
    """Two recorded takes train; a third independent timeline is held out."""
    from scipy.signal import resample_poly
    from .runtime import StreamingResampler
    from .self_calibration import build_from_wav
    from .echo_reference import OutputEchoTracker

    note, base, delay_ms = 12, 80000., 37.
    source = bank.reference_waveform(0, note)
    # A deterministic physical-output transform is used only by the fixture,
    # never passed to the collector, builder, or held-out reference tracker.
    physical = np.convolve(source, np.asarray([.65, .25, .10], np.float32)) * .30
    source48 = resample_poly(physical, 3, 1).astype(np.float32)
    audio48 = np.zeros(13 * 48000, np.float32)
    plays = (600., 6600.)
    for play in plays:
        at = round((play + delay_ms) * 48)
        audio48[at:at+len(source48)] += source48
    recording = OwnOnlyRecording(48000, "HarmonicKey", own_only=True,
        metadata={"device_name": "synthetic 48k endpoint", "game_pid": 1234, "synthetic_test_only": True})
    recording.capture_opened(base)
    recording.arm(base)
    for play in plays:
        recording.note_down(note, base + play)
    live_converter = StreamingResampler(48000)
    converted = []
    for first in range(0, len(audio48), 480):
        part = audio48[first:first+480]
        recording.consume(packet(part, base + first/48, 48000))
        converted.append(live_converter.process(part))
    recording.finish(base + 13000.)
    streamed = np.concatenate(converted)
    assert np.array_equal(recording.export_audio(), streamed)
    assert abs(recording.wav_origin_ms - (base - 29/48)) < 1e-9
    with tempfile.TemporaryDirectory(prefix="domiso-calibration-48k-") as tmp:
        tmp = Path(tmp)
        report = recording.save(tmp)
        assert len(report["trials"]) == 2 and report["minimum_trials_met"]
        assert abs(report["trials"][0]["play_ms"] - (plays[0] + 29/48)) < 1e-9
        profile = build_from_wav(tmp/"recording.wav", tmp/"annotations.json", bank, required_notes=(note,))
        measured = profile.get(note)
        assert measured is not None and measured.repetitions == 2
        assert abs(measured.delay_ms - delay_ms) < 4.0
        assert profile.metadata["source"]["recording_metadata"]["device_name"] == "synthetic 48k endpoint"

        # A third capture starts at a different absolute QPC time and PLAY
        # phase. The tracker receives only the real original PLAY timestamp.
        held_base, held_play = 300000., 421.25
        held_raw = np.zeros(6 * 48000, np.float32)
        at = round((held_play + delay_ms) * 48)
        held_raw[at:at+len(source48)] = source48
        tracker = OutputEchoTracker(bank, 0, calibration=profile)
        tracker.note_output(note, held_base + held_play, 120., 0)
        converter = StreamingResampler(48000)
        observed, residual = [], []
        for first in range(0, len(held_raw), 480):
            hop = converter.process(held_raw[first:first+480])
            end_ms = held_base + first/48 - 29/48 + 10
            evidence = tracker.push(hop, end_ms)
            if first/48 > held_play + 200:
                observed.append(hop); residual.append(evidence.residual)
        rms_ratio = float(np.linalg.norm(np.concatenate(residual)) / np.linalg.norm(np.concatenate(observed)))
        assert tracker.matched_total == 1 and rms_ratio < .08, rms_ratio
    return {"input_rate": 48000, "wav_rate": 16000, "runtime_samples_bit_identical": True,
            "sample_zero_offset_ms": -29/48, "held_out_play_relative_ms": held_play,
            "measured_render_delay_ms": measured.delay_ms, "held_out_residual_relative_rms": rms_ratio,
            "annotation_delay_was_not_given_to_builder": True}


def run_checks(bank):
    # Any accidental device opening in this entire test path is a hard failure.
    with patch.object(CallbackCapture, "__enter__", side_effect=AssertionError("hardware must stay closed")):
        checks = base_cases()
        integration = integration_48k(bank)
    return {"scope": "synthetic packet collector and separate held-out take; no audio devices or game input",
            "checks": checks, "48k_to_profile_to_held_out": integration, "checks_passed": True}


def main():
    from .acoustic_frontend import TemplateBank
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bank", type=Path, default=Path("artifacts/f4-optimization-20260915/acoustic_templates.npz"))
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = run_checks(TemplateBank.load(args.bank))
    encoded = json.dumps(result, indent=2)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(encoded + "\n", encoding="utf-8")
    print(encoded)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
