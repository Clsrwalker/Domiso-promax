"""Hardware-free capture adapter tests; no model sessions, UDP, or audio I/O."""

from __future__ import annotations

import argparse
import io
import json
import queue
import sys
from collections import deque
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import numpy as np

from .audio_capture import AudioPacket, CapturePacketBuffer
from .reference_capture import ReferenceCapturePump, run_reference_loopback, validate_calibration_endpoint
from .runtime import StreamingResampler


class FakeCapture:
    def __init__(self, packets):
        self.packets = deque(packets)
        self.timeouts = []

    def get(self, timeout):
        self.timeouts.append(timeout)
        item = self.packets.popleft()
        if isinstance(item, Exception):
            raise item
        return item


class FakeInference:
    def __init__(self, events=()):
        self.echo = SimpleNamespace(matched_total=4, unmatched_total=2)
        self.decoder = SimpleNamespace(last_drop=None)
        self.last_session_state = {"fixture": True}
        self.last_event_audio_ms = 0.0
        self.outputs = []
        self.active_outputs = []
        self.hops = []
        self.events = deque(events)
        self.resets = 0

    def note_output(self, note, sent_ms, duration_ms, instrument):
        self.outputs.append((note, sent_ms, duration_ms, instrument))
        self.active_outputs.append((note, sent_ms, duration_ms, instrument))

    def reset_stream(self):
        self.resets += 1
        self.active_outputs.clear()

    def push(self, hop, *, score_guide, frame_end_ms):
        self.hops.append((hop.copy(), frame_end_ms, score_guide))
        event = self.events.popleft() if self.events else None
        # An event held briefly by echo verification keeps its earlier audio
        # timestamp. The adapter must not replace it with processing wall time.
        self.last_event_audio_ms = frame_end_ms - 10.0
        return event, 250.0


class FakeReporter:
    def __init__(self, batches=()):
        self.batches = deque(batches)
        self.queued = []
        self.poll_count = 0
        self.statuses = []
        self.events = []
        self.drops = []

    def poll_commands(self):
        self.poll_count += 1
        if self.batches:
            self.queued.extend(self.batches.popleft())
        return None, f"guide-{self.poll_count}"

    def drain_output_commands(self):
        values, self.queued = self.queued, []
        return values

    def status(self, *args, **kwargs):
        self.statuses.append((args, kwargs))

    def event(self, *args):
        self.events.append(args)

    def drop(self, *args):
        self.drops.append(args)


def packet(start, *, count=480, value=.25, gap=False, dropped=0, rate=48000):
    return AudioPacket(np.full(count, value, np.float32), rate, float(start), gap,
                       "portaudio_adc", dropped_packets=dropped)


def check_ready_order() -> None:
    for fail_open in (False, True):
        order = []

        class AudioManager:
            def __enter__(self):
                order.append("manager_open")
                return self

            def __exit__(self, *args):
                order.append("manager_close")

            def get_default_wasapi_loopback(self):
                return {"isLoopbackDevice": True, "defaultSampleRate": 16000, "maxInputChannels": 1, "name": "fake"}

        class Capture:
            def __init__(self, *args, **kwargs):
                pass

            def __enter__(self):
                if fail_open:
                    raise OSError("device unavailable")
                order.append("capture_open_and_clock_anchor")
                return self

            def __exit__(self, *args):
                order.append("capture_close")

            def get(self, timeout):
                raise RuntimeError("test end")

        reporter = FakeReporter()

        def ready(*args):
            assert order[-1] == "capture_open_and_clock_anchor", order
            order.append("READY")

        reporter.ready = ready
        with patch.dict(sys.modules, {"pyaudiowpatch": SimpleNamespace(PyAudio=AudioManager)}), \
                patch("tools.follower_ml.audio_capture.CallbackCapture", Capture), \
                patch("tools.follower_ml.reference_capture.TemplateBank.load", return_value=object()), \
                patch("tools.follower_ml.reference_capture.FollowerInference", return_value=FakeInference()):
            try:
                run_reference_loopback(SimpleNamespace(instrument="HarmonicKey"), reporter, None, Path("unused"))
            except (OSError, RuntimeError) as error:
                assert str(error) == ("device unavailable" if fail_open else "test end")
            else:
                raise AssertionError("test termination was swallowed")
        assert ("READY" in order) is not fail_open, order
        assert order[-1] == "manager_close", order


def check_calibration_endpoint() -> list[str]:
    device = {"name": "Speakers USB [Loopback]", "index": 17, "defaultSampleRate": 48000,
              "maxInputChannels": 2, "isLoopbackDevice": True}
    recorded = {"device_name": device["name"], "device_index": 8,
                "capture_sample_rate": 48000, "channels_averaged": 2}
    def profile(recording=None, **source):
        if recording is not None:
            source["recording_metadata"] = recording
        return SimpleNamespace(instrument_index=0, metadata={"source": source}, validate=lambda *args, **kwargs: None)

    status = validate_calibration_endpoint(profile(recorded), device, 48000, 2)
    assert status["status"] == "declared_endpoint_matched" and status["device_index_changed"]
    assert len(status["validated_fields"]) == 3
    assert not status["volume_checked"] and not status["eq_checked"]
    assert validate_calibration_endpoint(profile({**recorded, "device_name": " speakers usb [loopback] "}), device, 48000, 2)["status"] == "declared_endpoint_matched"
    assert validate_calibration_endpoint(None, device, 48000, 2)["status"] == "not_requested"
    for legacy in (profile(), profile({}), SimpleNamespace(metadata={})):
        legacy_status = validate_calibration_endpoint(legacy, device, 48000, 2)
        assert legacy_status["status"] == "unverified_legacy" and not legacy_status["validated_fields"]
    for synthetic in (profile(synthetic_test_only=True), profile({**recorded, "device_name": "offline fixture", "synthetic_test_only": True})):
        synthetic_status = validate_calibration_endpoint(synthetic, device, 48000, 2)
        assert synthetic_status["status"] == "unverified_synthetic" and not synthetic_status["validated_fields"]
    partial = validate_calibration_endpoint(profile({"device_name": device["name"], "optional_volume": None}), device, 48000, 2)
    assert partial["status"] == "unverified_partial" and partial["validated_fields"] == ["device_name"]
    assert partial["missing_fields"] == ["capture_sample_rate", "channels_averaged"]

    rejections = []
    for field, value in (("device_name", "Other speakers"), ("capture_sample_rate", 16000),
                         ("channels_averaged", 1), ("device_name", ""),
                         ("capture_sample_rate", float("nan")), ("channels_averaged", True)):
        try:
            validate_calibration_endpoint(profile({**recorded, field: value}), device, 48000, 2)
        except ValueError as error:
            assert field in str(error)
            rejections.append(str(error))
        else:
            raise AssertionError(f"endpoint mismatch accepted: {field}/{value}")
    try:
        validate_calibration_endpoint(profile(["malformed"]), device, 48000, 2)
    except ValueError as error:
        assert "recording_metadata" in str(error)
    else:
        raise AssertionError("malformed recorded declaration was accepted")

    # Full live-entry integration uses fake device enumeration and fake stream.
    # A mismatch must fail before stream open, inference creation and READY.
    for mismatch, synthetic in ((False, False), (True, False), (True, True)):
        order = []
        candidate = profile({**recorded, "device_name": "different" if mismatch else device["name"],
                             "synthetic_test_only": synthetic})
        class Manager:
            def __enter__(self):
                order.append("manager")
                return self
            def __exit__(self, *args):
                order.append("manager_close")
            def get_default_wasapi_loopback(self):
                return device.copy()
        class Capture:
            def __init__(self, *args, **kwargs):
                order.append("capture_construct")
            def __enter__(self):
                order.append("capture_open_and_clock_anchor")
                return self
            def __exit__(self, *args):
                order.append("capture_close")
            def get(self, timeout):
                raise RuntimeError("test end")
        reporter = FakeReporter()
        def ready(*args):
            assert order[-1] == "capture_open_and_clock_anchor"
            order.append("READY")
        reporter.ready = ready
        log = io.StringIO()
        with patch.dict(sys.modules, {"pyaudiowpatch": SimpleNamespace(PyAudio=Manager)}), \
                patch("tools.follower_ml.audio_capture.CallbackCapture", Capture), \
                patch("tools.follower_ml.reference_capture.TemplateBank.load", return_value=object()), \
                patch("tools.follower_ml.self_calibration.SelfCalibration.load", return_value=candidate), \
                patch("tools.follower_ml.reference_capture.FollowerInference", return_value=FakeInference()) as create_inference, \
                patch("sys.stderr", log):
            try:
                run_reference_loopback(SimpleNamespace(instrument="HarmonicKey"), reporter, None,
                                       Path("unused"), calibration_path=Path("unused-profile"))
            except ValueError as error:
                assert mismatch and not synthetic and "endpoint mismatch" in str(error)
                assert "capture_construct" not in order and "READY" not in order
                create_inference.assert_not_called()
            except RuntimeError as error:
                assert (not mismatch or synthetic) and str(error) == "test end"
                assert "READY" in order and "capture_close" in order
                assert ("unverified_synthetic" if synthetic else "declared_endpoint_matched") in log.getvalue()
            else:
                raise AssertionError("test termination was swallowed")
        assert order[-1] == "manager_close", order
    return rejections


def run_checks() -> dict:
    checks = []
    now = [0.0]
    reporter = FakeReporter([[(9, 995.0, 80.0)], [], []])
    inference = FakeInference()
    capture = FakeCapture([queue.Empty(), queue.Empty(), packet(1020)])
    pump = ReferenceCapturePump(capture, inference, reporter, 48000, 2, clock=lambda: now[0])
    now[0] = .25
    assert not pump.step()
    assert inference.active_outputs == [(9, 995.0, 80.0, 2)]
    assert not reporter.statuses and not inference.hops
    now[0] = 1.25
    assert not pump.step()
    assert len(reporter.statuses) == 1
    args, status = reporter.statuses[0]
    assert args[:2] == (0, 0) and status["rms"] == 0
    assert status["timing_quality"] == "waiting_for_audio"
    assert status["echo_matched"] == 4 and status["echo_unmatched"] == 2
    assert pump.step()
    assert inference.active_outputs == [(9, 995.0, 80.0, 2)]
    assert reporter.poll_count == 3 and len(inference.hops) == 1
    checks.append("PLAY during idle is retained once with original time/instrument; idle STATUS continues")

    now = [0.0]
    event = (1 << 9, 9, .8, .8, 1)
    inference = FakeInference(events=[event, event])
    reporter = FakeReporter()
    capture = FakeCapture([packet(1000), packet(1010)])
    pump = ReferenceCapturePump(capture, inference, reporter, 48000, 0, clock=lambda: now[0])
    now[0] = 9.0  # consumer is deliberately unrelated to audio capture time
    pump.step()
    now[0] = 17.0
    pump.step()
    expected = np.asarray([1010, 1020]) + (2 - 31) * 1000 / 48000
    np.testing.assert_allclose([hop[1] for hop in inference.hops], expected)
    assert [emitted[1] for emitted in reporter.events] == [round(value - 10) for value in expected]
    assert all(len(hop[0]) == 160 for hop in inference.hops)
    assert reporter.statuses[-1][1]["timing_quality"] == "portaudio_adc"
    checks.append("48k FIR phase and causal hop-end timestamp chain ignore consumer wall time; delayed event time preserved")

    # A partial pre-gap hop must never be mixed into the first post-gap hop.
    inference = FakeInference()
    reporter = FakeReporter([[(9, 995.0, 80.0)], []])
    capture = FakeCapture([packet(1000, count=240, value=.1),
                           packet(1040, value=.8, gap=True, dropped=3)])
    pump = ReferenceCapturePump(capture, inference, reporter, 48000, 1, clock=lambda: 0.0)
    assert pump.step() and not inference.hops and len(pump.pending) == 80
    assert pump.step() and len(inference.hops) == 1 and inference.resets == 1
    fresh = StreamingResampler(48000).process(np.full(480, .8, np.float32))
    np.testing.assert_array_equal(inference.hops[0][0], fresh)
    assert abs(inference.hops[0][1] - (1050 - 29 / 48)) < 1e-6
    assert inference.active_outputs == [(9, 995.0, 80.0, 1)]
    assert inference.outputs == [(9, 995.0, 80.0, 1), (9, 995.0, 80.0, 1)]
    assert pump.dropped == 3 and not len(pump.pending)
    checks.append("gap resets pending/FIR/model; recent candidate PLAY restored with original timestamp")

    inference = FakeInference()
    reporter = FakeReporter([[(9, 995.0, 80.0)], []])
    capture = FakeCapture([queue.Empty(), packet(2000, gap=True)])
    pump = ReferenceCapturePump(capture, inference, reporter, 48000, 0, clock=lambda: 0.0)
    pump.step()
    pump.step()
    assert inference.resets == 1 and not inference.active_outputs
    assert inference.outputs == [(9, 995.0, 80.0, 0)]
    checks.append("expired PLAY is not retimestamped as new output after a gap; long unverified tails remain documented limitation")

    # Exercise the real byte queue and real resampler together, with no actual
    # PortAudio device. Only inference/transport endpoints are fake.
    buffer = CapturePacketBuffer(16000, 1, max_packets=1)
    buffer.set_clock_anchor(1.0, 1000.0)
    for i in range(2):
        buffer.enqueue(np.full(160, .2 + i, np.float32).tobytes(), 160,
                       {"input_buffer_adc_time": 1.0 + .01 * i, "current_time": 1.01 + .01 * i},
                       0, 1010 + i * 10)
    inference = FakeInference()
    reporter = FakeReporter()
    pump = ReferenceCapturePump(buffer, inference, reporter, 16000, 0, clock=lambda: 0.0)
    pump.step()
    assert inference.resets == 1 and pump.dropped == 1
    np.testing.assert_array_equal(inference.hops[0][0], np.full(160, 1.2, np.float32))
    assert inference.hops[0][1] == 1020.0
    checks.append("real bounded byte queue through 16k adapter: oldest-drop recovery and no FIR timing adjustment")

    capture = FakeCapture([RuntimeError("audio capture stream stopped")])
    pump = ReferenceCapturePump(capture, FakeInference(), FakeReporter(), 48000, 0, clock=lambda: 0.0)
    try:
        pump.step()
    except RuntimeError as error:
        assert str(error) == "audio capture stream stopped"
    else:
        raise AssertionError("stopped stream was mistaken for ordinary idle")
    checks.append("stopped stream propagates instead of looping as idle")
    check_ready_order()
    checks.append("READY follows opened/anchored capture; failed stream open never reports readiness")
    endpoint_rejections = check_calibration_endpoint()
    checks.append("recorded endpoint name/rate/channels checked; unstable index ignored; legacy/partial/synthetic status explicit")
    checks.append("endpoint mismatch rejects before stream/inference/READY; compatible and synthetic mocks preserve opened-stream READY order")
    return {"scope": "hardware-free adapter integration; real queue/resampler, fake inference and transport",
            "checks": checks, "checks_passed": len(checks),
            "calibration_endpoint_rejections": endpoint_rejections,
            "remaining_gap_limit": "gap discards verified/provisional waveform state; restored commands need fresh audio evidence"}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    report = run_checks()
    encoded = json.dumps(report, indent=2)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(encoded + "\n", encoding="utf-8")
    print(encoded)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
