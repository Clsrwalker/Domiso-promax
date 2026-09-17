"""Bounded callback capture with explicit audio timestamps (no inference).

PortAudio documents input_buffer_adc_time as the first input sample's time,
in the same seconds clock as Stream.get_time():
https://portaudio.com/docs/v19-doxydocs/structPaStreamCallbackTimeInfo.html

WASAPI loopback is already-rendered system audio, not a microphone ADC. The
``portaudio_adc`` label below preserves the API's timing field and does not
claim direct access to WASAPI device positions or QPC timestamps. Drivers may
omit or approximate that field; fallback quality is always explicit.

Importing this module does not import PyAudio or open a device. The callback
only queues immutable bytes and metadata. Mono conversion and all downstream
work run in the consumer thread. No callback waits for queue space.
"""

from __future__ import annotations

import math
import queue
import threading
import time
from collections import deque
from dataclasses import dataclass
from typing import Callable

import numpy as np


@dataclass(frozen=True)
class AudioPacket:
    samples: np.ndarray
    sample_rate: int
    start_ms: float
    discontinuity: bool
    timing_quality: str
    status_flags: int = 0
    dropped_packets: int = 0
    adc_time: float | None = None
    callback_ms: float = 0.0
    clock_uncertainty_ms: float | None = None

    @property
    def end_ms(self) -> float:
        return self.start_ms + len(self.samples) * 1000.0 / self.sample_rate


@dataclass(frozen=True)
class _RawPacket:
    data: bytes
    frame_count: int
    adc_time: float | None
    current_time: float | None
    callback_ms: float
    status_flags: int
    discontinuity_before: bool = False


def _finite_time(value: object) -> float | None:
    try:
        result = float(value)
    except (TypeError, ValueError, OverflowError):
        return None
    return result if math.isfinite(result) and result > 0 else None


class CapturePacketBuffer:
    """Single-consumer queue; usable with fake callbacks and no audio devices.

    ``enqueue`` is the producer entry point. ``get`` raises queue.Empty after
    its timeout or EOFError after close once pending packets have been drained.
    Queue overflow drops the oldest packet; the first remaining delivered
    packet carries discontinuity=True and the loss count. Consumers must clear
    partial hops, resampler history, and inference state at a discontinuity.
    """

    def __init__(self, sample_rate: int, channels: int, *, max_packets: int = 8,
                 input_latency_ms: float = 0.0) -> None:
        if sample_rate <= 0 or channels <= 0 or max_packets <= 0:
            raise ValueError("sample rate, channel count, and queue bound must be positive")
        if not math.isfinite(input_latency_ms) or input_latency_ms < 0:
            raise ValueError("input latency must be finite and nonnegative")
        self.sample_rate = int(sample_rate)
        self.channels = int(channels)
        self.max_packets = int(max_packets)
        self.input_latency_ms = float(input_latency_ms)
        self._packets: deque[_RawPacket] = deque()
        self._condition = threading.Condition()
        self._closed = False
        self._dropped_since_delivery = 0
        self._gap_pending = False
        self._received = 0
        self._dropped_total = 0
        self._malformed_total = 0
        self._offset_ms: float | None = None
        self._anchor_quality = "callback_anchor"
        self._clock_uncertainty_ms: float | None = None
        self._last_start_ms: float | None = None
        self._last_end_ms: float | None = None
        self._last_callback_ms: float | None = None
        self._using_adc_clock = False

    def set_clock_anchor(self, stream_time_seconds: float, perf_counter_ms: float,
                         uncertainty_ms: float = 0.0) -> None:
        """Call before starting callbacks; bracket get_time with perf_counter.

        The midpoint gives the clock offset. uncertainty_ms is half the call's
        bracket width and describes calibration only, not device accuracy.
        """
        if _finite_time(stream_time_seconds) is None or not math.isfinite(perf_counter_ms):
            raise ValueError("invalid stream/performance clock anchor")
        if not math.isfinite(uncertainty_ms) or uncertainty_ms < 0:
            raise ValueError("invalid clock uncertainty")
        self._offset_ms = float(perf_counter_ms) - float(stream_time_seconds) * 1000.0
        self._anchor_quality = "stream_anchor"
        self._clock_uncertainty_ms = float(uncertainty_ms)

    @property
    def stats(self) -> dict[str, int]:
        with self._condition:
            return {"received_packets": self._received, "queued_packets": len(self._packets),
                    "dropped_packets": self._dropped_total, "malformed_packets": self._malformed_total}

    def enqueue(self, data: bytes | None, frame_count: int, time_info: dict | None,
                status_flags: int, callback_ms: float) -> bool:
        """Enqueue a callback's immutable bytes; do not decode or infer here."""
        valid = (data is not None and frame_count > 0
                 and len(data) == frame_count * self.channels * 4 and math.isfinite(callback_ms))
        with self._condition:
            if self._closed:
                return False
            if not valid:
                self._malformed_total += 1
                self._gap_pending = True
                return False
            timing = time_info or {}
            packet = _RawPacket(data if isinstance(data, bytes) else bytes(data), int(frame_count),
                                _finite_time(timing.get("input_buffer_adc_time")),
                                _finite_time(timing.get("current_time")), float(callback_ms), int(status_flags),
                                self._gap_pending)
            self._gap_pending = False
            self._received += 1
            if len(self._packets) >= self.max_packets:
                self._packets.popleft()
                self._dropped_total += 1
                self._dropped_since_delivery += 1
            self._packets.append(packet)
            self._condition.notify()
            return True

    def close(self) -> None:
        with self._condition:
            self._closed = True
            self._condition.notify_all()

    def get(self, timeout: float | None = None) -> AudioPacket:
        if timeout is not None and (not math.isfinite(timeout) or timeout < 0):
            raise ValueError("timeout must be finite and nonnegative")
        deadline = None if timeout is None else time.monotonic() + timeout
        with self._condition:
            while not self._packets:
                if self._closed:
                    raise EOFError("capture buffer is closed")
                remaining = None if deadline is None else deadline - time.monotonic()
                if remaining is not None and remaining <= 0:
                    raise queue.Empty
                self._condition.wait(remaining)
            raw = self._packets.popleft()
            dropped = self._dropped_since_delivery
            discontinuity = raw.discontinuity_before or dropped > 0
            self._dropped_since_delivery = 0
        # Only the consumer does NumPy work. Copy even mono input, so callers
        # can process it without retaining or modifying callback storage.
        samples = np.frombuffer(raw.data, dtype="<f4").reshape(-1, self.channels).mean(axis=1, dtype=np.float32)
        if not np.isfinite(samples).all():
            samples = np.nan_to_num(samples, nan=0.0, posinf=0.0, neginf=0.0)
            discontinuity = True
        # paInputUnderflow=1 and paInputOverflow=2. Preserve other flags in the
        # result, but output-only status bits do not prove loss in this input.
        discontinuity = discontinuity or bool(raw.status_flags & 0x03)
        start_ms, quality, timing_gap = self._timestamp(raw, discontinuity)
        discontinuity = discontinuity or timing_gap
        self._last_start_ms = start_ms
        self._last_end_ms = start_ms + raw.frame_count * 1000.0 / self.sample_rate
        self._last_callback_ms = raw.callback_ms
        return AudioPacket(samples, self.sample_rate, start_ms, bool(discontinuity), quality,
                           raw.status_flags, dropped, raw.adc_time, raw.callback_ms,
                           self._clock_uncertainty_ms if quality == "portaudio_adc" else None)

    def _timestamp(self, raw: _RawPacket, discontinuity: bool) -> tuple[float, str, bool]:
        duration_ms = raw.frame_count * 1000.0 / self.sample_rate
        gap = False
        if raw.current_time is not None:
            measured_offset = raw.callback_ms - raw.current_time * 1000.0
            if self._offset_ms is None:
                self._offset_ms = measured_offset
                self._anchor_quality = "callback_anchor"
            elif abs(measured_offset - self._offset_ms) > 200.0:
                # A reset/foreign timebase is not ordinary scheduling jitter.
                # Re-anchor explicitly, preserving the ADC-to-callback offset.
                self._offset_ms = measured_offset
                self._anchor_quality = "callback_anchor"
                self._clock_uncertainty_ms = None
                # A clock source change matters after accepting ADC time.
                # While already estimating time, bad timing metadata alone
                # does not establish that any audio samples were lost.
                gap = self._using_adc_clock
        if raw.adc_time is not None and self._offset_ms is not None:
            candidate = raw.adc_time * 1000.0 + self._offset_ms
            current_valid = (raw.current_time is None
                             or -0.002 <= raw.current_time - raw.adc_time <= 5.0)
            plausible = raw.callback_ms - 5000.0 <= candidate <= raw.callback_ms + 2.0
            regression = self._last_start_ms is not None and candidate <= self._last_start_ms
            if current_valid and plausible and not regression:
                if self._last_end_ms is not None and abs(candidate - self._last_end_ms) > 2.0:
                    gap = True
                quality = "portaudio_adc" if self._anchor_quality == "stream_anchor" else "portaudio_adc_callback_anchor"
                self._using_adc_clock = True
                return candidate, quality, gap
            # Some WASAPI loopback drivers consistently report ADC time one
            # buffer into the future (observed: current_time + 10 ms). Reject
            # that timestamp, but do not turn every intact buffer into audio
            # loss. Only leaving a previously used ADC clock resets state;
            # subsequent estimated packets advance by their sample counts.
            gap = gap or self._using_adc_clock
        self._using_adc_clock = False

        # ADC timing is unavailable or invalid. A stable sample clock avoids
        # turning normal callback-thread jitter into fake musical tempo changes.
        callback_gap = (self._last_callback_ms is not None
                        and abs(raw.callback_ms - self._last_callback_ms - duration_ms) > max(50.0, duration_ms * 4))
        if self._last_end_ms is not None and not (discontinuity or gap or callback_gap):
            return self._last_end_ms, "sample_clock_estimate", False
        candidate = raw.callback_ms - max(duration_ms, self.input_latency_ms)
        if self._last_start_ms is not None and candidate <= self._last_start_ms:
            candidate = float(self._last_end_ms)
            return candidate, "sample_clock_estimate", True
        return candidate, "callback_latency_estimate", gap or callback_gap


class CallbackCapture:
    """Context manager around an existing PyAudio manager and loopback device.

    Constructing the object performs no device I/O. Entering opens/starts only
    the selected input stream; the caller owns and terminates the manager.
    ``api`` and ``clock`` are injectable for tests with no actual audio access.
    """

    def __init__(self, manager: object, device: dict, *, max_packets: int = 8,
                 api: object | None = None, clock: Callable[[], float] = time.perf_counter) -> None:
        self.manager = manager
        self.device = dict(device)
        if not device.get("isLoopbackDevice"):
            raise ValueError("selected device is not a WASAPI loopback endpoint")
        self.sample_rate = int(round(float(device["defaultSampleRate"])))
        self.channels = int(device["maxInputChannels"])
        if self.sample_rate <= 0 or self.channels < 1:
            raise ValueError("selected device has invalid sample rate or no input channels")
        self.buffer = CapturePacketBuffer(self.sample_rate, self.channels, max_packets=max_packets)
        self.api = api
        self.clock = clock
        self.stream = None
        self._entered = False

    def __enter__(self) -> "CallbackCapture":
        if self._entered:
            raise RuntimeError("capture context is single-use; create a new context to restart")
        self._entered = True
        if self.api is None:
            import pyaudiowpatch
            self.api = pyaudiowpatch
        try:
            self.stream = self.manager.open(format=self.api.paFloat32, channels=self.channels,
                                            rate=self.sample_rate, input=True,
                                            input_device_index=int(self.device["index"]),
                                            frames_per_buffer=max(1, self.sample_rate // 100),
                                            stream_callback=self._callback, start=False)
            try:
                latency = float(self.stream.get_input_latency()) * 1000.0
            except (OSError, RuntimeError, ValueError):
                latency = 0.0
            self.buffer.input_latency_ms = latency if math.isfinite(latency) and latency >= 0 else 0.0
            # Select the narrowest bracket; no PortAudio calls occur inside the
            # callback. Some hosts return zero until start, handled explicitly
            # by the time_info callback anchor fallback.
            anchors = []
            for _ in range(3):
                before = self.clock() * 1000.0
                try:
                    stream_seconds = self.stream.get_time()
                except (OSError, RuntimeError, ValueError):
                    stream_seconds = None
                after = self.clock() * 1000.0
                if _finite_time(stream_seconds) is not None and after >= before:
                    anchors.append((after - before, stream_seconds, (before + after) / 2))
            if anchors:
                width, stream_seconds, midpoint = min(anchors)
                self.buffer.set_clock_anchor(stream_seconds, midpoint, width / 2)
            self.stream.start_stream()
            return self
        except BaseException:
            self.close()
            raise

    def _callback(self, in_data: bytes, frame_count: int, time_info: dict,
                  status_flags: int) -> tuple[None, int]:
        self.buffer.enqueue(in_data, frame_count, time_info, status_flags, self.clock() * 1000.0)
        return None, self.api.paContinue

    @property
    def stats(self) -> dict[str, int]:
        return self.buffer.stats

    def get(self, timeout: float | None = None) -> AudioPacket:
        try:
            return self.buffer.get(timeout)
        except queue.Empty:
            if self.stream is not None and not self.stream.is_active():
                raise RuntimeError("audio capture stream stopped") from None
            raise

    def close(self) -> None:
        try:
            if self.stream is not None:
                try:
                    if self.stream.is_active():
                        self.stream.stop_stream()
                finally:
                    self.stream.close()
        finally:
            self.stream = None
            self.buffer.close()

    def __exit__(self, exc_type, exc_value, traceback) -> None:
        self.close()
