"""Explicitly enabled live adapter for the experimental F4 acoustic path.

A capture gap discards partial audio and inference state. Recent PLAY commands
are re-registered with their ORIGINAL timestamps as unverified candidates.
A previously fitted reference is not reused across an unknown gap. Restoring
a PLAY never restores a pitch mask or proof of rendered sound. Own tails after
a gap require fresh waveform evidence; source attribution remains uncertain.
"""
from __future__ import annotations

import json
import math
import queue
import sys
import time
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .common import HOP_SAMPLES, INSTRUMENTS, SAMPLE_RATE
from .echo_reference import EchoConfig
from .runtime import FollowerInference, RuntimeModel, StreamingResampler, UdpReporter


def validate_calibration_endpoint(calibration, device: dict, sample_rate: int,
                                  channels: int) -> dict:
    """Compare capture declarations without touching an audio device.

    PortAudio indexes change after reconnects/reboots, so an index is diagnostic
    only. Names are the strongest endpoint identity currently recorded; they
    are not a Windows endpoint GUID and can collide. Matching this declaration
    does not validate volume, EQ, driver processing or live render delay.
    Legacy/partial/synthetic profiles remain explicitly experimental.
    """
    actual = {"device_name": str(device.get("name", "")),
              "device_index": device.get("index"), "capture_sample_rate": int(sample_rate),
              "channels_averaged": int(channels)}
    result = {"status": "not_requested", "validated_fields": [], "missing_fields": [],
              "actual": actual, "volume_checked": False, "eq_checked": False,
              "identity_method": "device_name_without_stable_endpoint_guid"}
    if calibration is None:
        return result
    metadata = getattr(calibration, "metadata", {})
    source = metadata.get("source", {}) if isinstance(metadata, dict) else {}
    source = source if isinstance(source, dict) else {}
    recording = source.get("recording_metadata")
    if recording is not None and not isinstance(recording, dict):
        raise ValueError("own calibration recording_metadata must be an object; rebuild the calibration profile")
    recording = recording or {}
    fields = ("device_name", "capture_sample_rate", "channels_averaged")
    if source.get("synthetic_test_only") is True or recording.get("synthetic_test_only") is True:
        result.update(status="unverified_synthetic", missing_fields=list(fields))
        return result
    if not recording:
        result.update(status="unverified_legacy", missing_fields=list(fields))
        return result
    for field in fields:
        expected = recording.get(field)
        if expected is None:
            result["missing_fields"].append(field)
            continue
        if field == "device_name":
            if not isinstance(expected, str) or not expected.strip():
                raise ValueError("own calibration has an invalid device_name; rebuild the calibration profile")
            matched = expected.strip().casefold() == actual[field].strip().casefold()
        else:
            try:
                number = float(expected)
            except (TypeError, ValueError):
                number = math.nan
            if isinstance(expected, bool) or not math.isfinite(number) or number <= 0 or int(number) != number:
                raise ValueError(f"own calibration has an invalid {field}; rebuild the calibration profile")
            matched = int(number) == actual[field]
        if not matched:
            raise ValueError(f"own calibration endpoint mismatch: {field} recorded={expected!r}, "
                             f"selected={actual[field]!r}; select the recorded playback endpoint/settings "
                             "or record a new own-only calibration")
        result["validated_fields"].append(field)
    result["status"] = "unverified_partial" if result["missing_fields"] else "declared_endpoint_matched"
    result["recorded_device_index"] = recording.get("device_index")
    result["device_index_changed"] = (recording.get("device_index") is not None
                                      and actual["device_index"] is not None
                                      and recording["device_index"] != actual["device_index"])
    return result


class ReferenceCapturePump:
    """One bounded capture/controls step, separated for hardware-free tests."""

    def __init__(self, capture, inference: FollowerInference, reporter: UdpReporter,
                 sample_rate: int, own_instrument: int, *, clock=time.monotonic, memory=None) -> None:
        self.capture = capture
        self.inference = inference
        self.reporter = reporter
        self.sample_rate = sample_rate
        self.own_instrument = own_instrument
        self.clock = clock
        self.memory = memory
        self.converter = StreamingResampler(sample_rate)
        # 63-tap FIR group delay with the existing converter's [2::3] phase.
        # This is filter alignment, not measured game/device latency.
        self.sample_offset_ms = (2 - 31) * 1000.0 / sample_rate if sample_rate == 48000 else 0.0
        self.packets = self.frames = self.dropped = 0
        self.pending = np.zeros(0, dtype=np.float32)
        self.pending_start_ms = 0.0
        self.inference_ema = self.rms_peak = 0.0
        self.last_status = self.clock()
        self.quality = "waiting_for_audio"
        self.recent_outputs: list[tuple[int, float, float]] = []

    def _poll_commands(self):
        _legacy_mask, guide = self.reporter.poll_commands()
        if self.memory is not None:
            for controls in self.reporter.drain_memory_controls():
                self.memory.control(*controls)
        for note, sent_ms, duration_ms in self.reporter.drain_output_commands():
            self.inference.note_output(note, sent_ms, duration_ms, self.own_instrument)
            self.recent_outputs.append((note, sent_ms, duration_ms))
        if self.memory is not None:
            for note, sent_ms, identity in self.reporter.drain_prediction_commands():
                self.memory.output_ack(self.inference, note, sent_ms, identity)
        self.recent_outputs = self.recent_outputs[-128:]
        return guide

    def _status(self, *, idle: bool = False) -> None:
        now = self.clock()
        if now - self.last_status < 1.0:
            return
        self.reporter.status(self.packets, self.frames, self.inference_ema,
                             rms=0.0 if idle else self.rms_peak,
                             timing_quality=self.quality, dropped=self.dropped,
                             echo_matched=self.inference.echo.matched_total,
                             echo_unmatched=self.inference.echo.unmatched_total,
                             echo_probe_deferred=getattr(self.inference, "echo_probe_deferred", 0),
                             echo_probe_dropped=getattr(self.inference, "echo_probe_dropped", 0))
        self.last_status = now
        self.rms_peak = 0.0

    def step(self, timeout: float = 0.25) -> bool:
        """Return True after an audio packet, False after a live idle timeout.

        Stream-stop and other exceptions propagate to the host. Controls are
        polled on both paths; PLAY during a silent render-start interval remains
        available when its corresponding audio subsequently arrives.
        """
        try:
            packet = self.capture.get(timeout=timeout)
        except queue.Empty:
            self._poll_commands()
            if self.memory is not None:
                self.memory.tick(self.inference)
            self._status(idle=True)
            return False
        self.packets += 1
        self.quality = packet.timing_quality
        self.recent_outputs = [command for command in self.recent_outputs
                               if command[1] >= packet.start_ms - 480.0]
        if packet.discontinuity:
            if self.memory is not None:
                self.memory.discontinuity()
            self.converter = StreamingResampler(self.sample_rate)
            self.pending = np.zeros(0, dtype=np.float32)
            self.inference.reset_stream()
            # Retain recent candidate commands, without fabricating a fresh PLAY
            # time, restoring a pitch mask, or trusting a pre-gap waveform fit.
            for note, sent_ms, duration_ms in self.recent_outputs:
                self.inference.note_output(note, sent_ms, duration_ms, self.own_instrument)
        self.dropped += packet.dropped_packets
        if self.pending.size == 0:
            self.pending_start_ms = packet.start_ms + self.sample_offset_ms
        converted = self.converter.process(packet.samples)
        self.pending = np.concatenate((self.pending, converted))
        self.rms_peak = max(self.rms_peak, float(np.sqrt(np.mean(np.square(packet.samples), dtype=np.float64))))
        guide = self._poll_commands()
        while self.pending.size >= HOP_SAMPLES:
            hop = self.pending[:HOP_SAMPLES]
            self.pending = self.pending[HOP_SAMPLES:]
            frame_end_ms = self.pending_start_ms + HOP_SAMPLES * 1000.0 / SAMPLE_RATE
            self.pending_start_ms = frame_end_ms
            event, cost = self.inference.push(hop, score_guide=guide, frame_end_ms=frame_end_ms)
            self.frames += 1
            self.inference_ema = cost if self.frames == 1 else self.inference_ema * 0.96 + cost * 0.04
            if self.memory is not None:
                self.memory.tick(self.inference, frame_end_ms)
            if event is not None:
                self.reporter.event(event, round(self.inference.last_event_audio_ms), cost,
                                    self.inference.last_session_state)
                if self.memory is not None:
                    self.memory.observe(event, self.inference.last_event_audio_ms,
                                        self.reporter.sequence, self.inference)
            elif self.inference.decoder.last_drop is not None:
                self.reporter.drop(*self.inference.decoder.last_drop)
        self._status()
        return True


def run_reference_loopback(model: RuntimeModel, reporter: UdpReporter,
                           device_index: int | None, template_path: Path,
                           self_instrument: str | None = None,
                           calibration_path: Path | None = None, *,
                           joint_calibrated_echo: bool = False,
                           heard_memory: Path | None = None) -> int:
    import pyaudiowpatch as pyaudio
    from .audio_capture import CallbackCapture

    if joint_calibrated_echo and calibration_path is None:
        raise ValueError("joint timing requires an independent own-only calibration profile")

    bank = TemplateBank.load(template_path)
    calibration = None
    if calibration_path is not None:
        from .self_calibration import SelfCalibration
        calibration = SelfCalibration.load(calibration_path)
    own_instrument = (INSTRUMENTS.index(self_instrument) if self_instrument else
                      calibration.instrument_index if calibration is not None else INSTRUMENTS.index(model.instrument))
    if calibration is not None:
        calibration.validate(bank, instrument_index=own_instrument)
    with pyaudio.PyAudio() as audio:
        device = (audio.get_default_wasapi_loopback() if device_index is None
                  else audio.get_device_info_by_index(device_index))
        if not device.get("isLoopbackDevice"):
            raise ValueError("selected device is not a loopback output")
        rate = int(round(float(device["defaultSampleRate"])))
        channels = int(device["maxInputChannels"])
        endpoint_status = validate_calibration_endpoint(calibration, device, rate, channels)
        if calibration is not None:
            print("Own calibration endpoint: " + json.dumps(endpoint_status, ensure_ascii=True),
                  file=sys.stderr, flush=True)
        inference = FollowerInference(model, acoustic_bank=bank, self_calibration=calibration,
                                      echo_config=EchoConfig(calibrated_joint_timing=joint_calibrated_echo))
        with CallbackCapture(audio, device, max_packets=8) as capture:
            # READY must mean the stream is open and its clock is anchored.
            # Sending it before __enter__ allowed PLAY to precede capture.
            reporter.ready(model, str(device["name"]), rate)
            memory = None
            if heard_memory is not None:
                from .heard_melody import HeardMelodyMemory
                from .predictive_memory import HeardMemoryController
                memory = HeardMemoryController(
                    HeardMelodyMemory(heard_memory, instrument=model.instrument), reporter)
            pump = ReferenceCapturePump(capture, inference, reporter, rate, own_instrument, memory=memory)
            try:
                while True:
                    pump.step()
            finally:
                if memory is not None:
                    memory.close()
