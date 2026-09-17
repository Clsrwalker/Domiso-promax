"""Hardware-free callback/timestamp tests. Never imports or opens PyAudio."""

from __future__ import annotations

import argparse
import json
import queue
import threading
from pathlib import Path
from types import SimpleNamespace

import numpy as np

from .audio_capture import CallbackCapture, CapturePacketBuffer


def packet_bytes(value: float = 1.0, channels: int = 2, frames: int = 480) -> bytes:
    return np.full((frames, channels), value, np.float32).tobytes()


def timing(adc: float, current: float) -> dict:
    return {"input_buffer_adc_time": adc, "current_time": current}


def run_checks() -> dict:
    checks = []
    buffer = CapturePacketBuffer(48_000, 2)
    buffer.set_clock_anchor(10.0, 100_000.0, 0.02)
    stereo = np.column_stack((np.ones(480), np.full(480, 3))).astype(np.float32)
    buffer.enqueue(stereo.tobytes(), 480, timing(10.0, 10.01), 0, 100_010.0)
    first = buffer.get(timeout=0)
    np.testing.assert_array_equal(first.samples, np.full(480, 2, np.float32))
    assert first.start_ms == 100_000.0 and first.end_ms == 100_010.0
    assert first.timing_quality == "portaudio_adc" and first.clock_uncertainty_ms == .02
    assert not first.discontinuity
    # Delaying the consumer or callback arrival does not rewrite device time.
    buffer.enqueue(packet_bytes(), 480, timing(10.01, 10.02), 0, 100_027.0)
    delayed = buffer.get(0)
    assert delayed.start_ms == 100_010.0 and not delayed.discontinuity
    checks.append("ADC sample-start preserved under callback/consumer delay; stereo downmix")

    bounded = CapturePacketBuffer(48_000, 2, max_packets=2)
    bounded.set_clock_anchor(1.0, 10_000.0)
    for index in range(3):
        bounded.enqueue(packet_bytes(index), 480, timing(1 + .01 * index, 1.01 + .01 * index),
                        0, 10_010 + 10 * index)
    surviving = bounded.get(0)
    assert surviving.discontinuity and surviving.dropped_packets == 1
    assert surviving.samples[0] == 1 and abs(surviving.start_ms - 10010) < .001
    assert bounded.stats == {"received_packets": 3, "queued_packets": 1, "dropped_packets": 1, "malformed_packets": 0}
    assert not bounded.get(0).discontinuity
    checks.append("bounded oldest-drop queue marks first surviving packet, with exact loss count")

    fallback = CapturePacketBuffer(48_000, 2, input_latency_ms=20)
    fallback.enqueue(packet_bytes(), 480, {}, 0, 1000.0)
    estimated = fallback.get(0)
    assert estimated.start_ms == 980.0 and estimated.timing_quality == "callback_latency_estimate"
    fallback.enqueue(packet_bytes(), 480, timing(0, 0), 0, 1014.0)
    continuous = fallback.get(0)
    assert continuous.start_ms == 990.0 and continuous.timing_quality == "sample_clock_estimate"
    assert continuous.clock_uncertainty_ms is None
    fallback.enqueue(packet_bytes(), 480, {}, 0, 1100.0)
    gap = fallback.get(0)
    assert gap.discontinuity and gap.start_ms == 1080
    checks.append("missing/zero ADC timing labeled as estimate; sample clock smooths jitter and flags long gaps")

    future = CapturePacketBuffer(48_000, 2, input_latency_ms=10)
    future.set_clock_anchor(82572.7764802, 82572776.48015, .0002)
    future_packets = []
    for index in range(100):
        current = 82572.7764802 + index * .01 + (0, .0011, -.0008, .0002)[index % 4]
        future.enqueue(packet_bytes(), 480, timing(current + .01, current),
                       0, current * 1000 + .0172)
        future_packets.append(future.get(0))
    assert not any(item.discontinuity for item in future_packets)
    assert future_packets[0].timing_quality == "callback_latency_estimate"
    assert all(item.timing_quality == "sample_clock_estimate" for item in future_packets[1:])
    assert all(item.clock_uncertainty_ms is None for item in future_packets)
    np.testing.assert_allclose(np.diff([item.start_ms for item in future_packets]), 10, atol=1e-7)
    assert future_packets[0].adc_time == 82572.7864802
    checks.append("actual future-10ms WASAPI ADC metadata + jitter stays estimated and sample-contiguous; no repeated reset")

    transition = CapturePacketBuffer(48_000, 2)
    transition.set_clock_anchor(10, 100_000)
    transition.enqueue(packet_bytes(), 480, timing(10, 10.01), 0, 100_010)
    assert not transition.get(0).discontinuity
    transitions = []
    for index in range(1, 6):
        current = 10.01 + index * .01
        transition.enqueue(packet_bytes(), 480, timing(current + .01, current),
                           0, 100_010 + index * 10)
        transitions.append(transition.get(0))
    assert [item.discontinuity for item in transitions] == [True, False, False, False, False]
    transition.enqueue(packet_bytes(), 480, timing(10.06, 10.07), 0, 100_070)
    reacquired = transition.get(0)
    assert reacquired.timing_quality == "portaudio_adc" and not reacquired.discontinuity
    checks.append("valid-to-invalid ADC transition resets once, stable fallback continues, aligned valid ADC reacquires")

    guarded = CapturePacketBuffer(48_000, 2, input_latency_ms=10)
    guarded_packets = []
    # Invalid timestamps do not disable genuine data-loss guards. A 100ms
    # callback gap and one input-overflow packet must still clear consumers.
    for callback, flags in ((1000, 0), (1010, 0), (1110, 0), (1120, 0), (1130, 2), (1140, 0)):
        current = callback / 1000
        guarded.enqueue(packet_bytes(), 480, timing(current + .01, current), flags, callback)
        guarded_packets.append(guarded.get(0))
    assert [item.discontinuity for item in guarded_packets] == [False, False, True, False, True, False]
    assert guarded_packets[2].start_ms == 1100
    checks.append("estimated clock still marks true callback gaps and input overflow, then resumes without repeated reset")

    regression = CapturePacketBuffer(48_000, 2)
    regression.set_clock_anchor(10.0, 100_000.0)
    regression.enqueue(packet_bytes(), 480, timing(10.0, 10.01), 0, 100_010.0)
    before = regression.get(0)
    regression.enqueue(packet_bytes(), 480, timing(9.95, 10.02), 0, 100_020.0)
    after = regression.get(0)
    assert after.discontinuity and after.start_ms > before.start_ms
    assert after.timing_quality == "callback_latency_estimate" and after.adc_time == 9.95
    regression.enqueue(packet_bytes(), 480, timing(10.02, 10.03), 0, 100_030.0)
    recovered = regression.get(0)
    assert recovered.timing_quality == "portaudio_adc" and not recovered.discontinuity
    checks.append("regressing ADC rejected without hiding original value; subsequent valid clock recovers")

    reset = CapturePacketBuffer(48_000, 2)
    reset.set_clock_anchor(10.0, 100_000.0)
    reset.enqueue(packet_bytes(), 480, timing(10.0, 10.01), 0, 100_010.0)
    reset.get(0)
    reset.enqueue(packet_bytes(), 480, timing(1.01, 1.02), 0, 100_020.0)
    restarted = reset.get(0)
    assert restarted.discontinuity and abs(restarted.start_ms - 100_010) < .001
    assert restarted.timing_quality == "portaudio_adc_callback_anchor"
    checks.append("stream clock reset re-anchors explicitly and marks discontinuity")

    status = CapturePacketBuffer(48_000, 2)
    status.set_clock_anchor(10.0, 100_000.0)
    status.enqueue(packet_bytes(), 480, timing(10.0, 10.01), 2, 100_010.0)
    overflow = status.get(0)
    assert overflow.discontinuity and overflow.status_flags == 2
    status.enqueue(packet_bytes(), 480, timing(10.01, 10.02), 1, 100_020.0)
    assert status.get(0).discontinuity
    status.enqueue(packet_bytes(), 480, timing(10.02, 10.03), 4, 100_030.0)
    assert not status.get(0).discontinuity
    checks.append("input overflow/underflow flags propagate; output-only flags do not fake input loss")

    malformed = CapturePacketBuffer(48_000, 2)
    malformed.enqueue(packet_bytes(), 480, {}, 0, 1000)
    assert not malformed.enqueue(b"bad", 480, {}, 0, 1010)
    malformed.enqueue(packet_bytes(), 480, {}, 0, 1020)
    assert not malformed.get(0).discontinuity  # older queued audio precedes loss
    assert malformed.get(0).discontinuity
    assert malformed.stats["malformed_packets"] == 1
    bad = np.full((480, 2), np.nan, np.float32)
    malformed.enqueue(bad.tobytes(), 480, {}, 0, 1030)
    cleaned = malformed.get(0)
    assert cleaned.discontinuity and np.all(cleaned.samples == 0)
    checks.append("malformed input marks the correct future boundary; nonfinite audio is zeroed and flagged")

    try:
        malformed.get(0)
    except queue.Empty:
        pass
    else:
        raise AssertionError("empty capture did not time out")
    closed = []
    started = threading.Event()
    def consume() -> None:
        started.set()
        try:
            malformed.get()
        except EOFError:
            closed.append(True)
    worker = threading.Thread(target=consume)
    worker.start()
    assert started.wait(.5)
    malformed.close()
    worker.join(.5)
    assert not worker.is_alive() and closed == [True]
    checks.append("consumer timeout and close wakeup do not block indefinitely")

    class FakeStream:
        def __init__(self): self.active = False; self.closed = False
        def get_input_latency(self): return .02
        def get_time(self): return 10.0
        def start_stream(self): self.active = True
        def is_active(self): return self.active
        def stop_stream(self): self.active = False
        def close(self): self.closed = True
    class FakeManager:
        def __init__(self): self.open_calls = 0; self.stream = FakeStream()
        def open(self, **kwargs): self.open_calls += 1; self.args = kwargs; return self.stream
    manager = FakeManager()
    clock = [100.0]
    api = SimpleNamespace(paFloat32=1, paContinue=0)
    device = {"index": 7, "defaultSampleRate": 48000, "maxInputChannels": 2, "isLoopbackDevice": True}
    context = CallbackCapture(manager, device, api=api, clock=lambda: clock[0])
    assert manager.open_calls == 0
    with context as capture:
        assert manager.args["start"] is False and manager.args["input_device_index"] == 7
        clock[0] = 100.020
        result = manager.args["stream_callback"](packet_bytes(), 480, timing(10.01, 10.02), 0)
        assert result == (None, 0)
        captured = capture.get(0)
        assert captured.start_ms == 100010 and captured.timing_quality == "portaudio_adc"
    assert manager.stream.closed and not manager.stream.active
    assert manager.open_calls == 1
    checks.append("fake-manager context: lazy open, stopped-stream calibration, enqueue-only callback, cleanup")
    return {"scope": "fake callback data and fake manager only; no capture/device I/O",
            "checks": checks, "checks_passed": len(checks)}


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
