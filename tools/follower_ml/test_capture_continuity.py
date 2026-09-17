"""Replay real timbre samples through callback bytes, resampling and ONNX.

No audio device, socket, or keyboard is used. The future-ADC case reproduces
the observed WASAPI metadata (input_buffer_adc_time = current_time + 10 ms),
including callback jitter; the audio itself remains sample-contiguous.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .audio_capture import CapturePacketBuffer
from .reference_capture import ReferenceCapturePump
from .runtime import FollowerInference, load_runtime_manifest


class RecordingBuffer(CapturePacketBuffer):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.qualities = Counter()
        self.discontinuities = 0
        self.last_packet_end = None
        self.maximum_sample_jump_ms = 0.0

    def get(self, timeout=None):
        packet = super().get(timeout)
        self.qualities[packet.timing_quality] += 1
        self.discontinuities += int(packet.discontinuity)
        if self.last_packet_end is not None:
            self.maximum_sample_jump_ms = max(self.maximum_sample_jump_ms,
                                             abs(packet.start_ms - self.last_packet_end))
        self.last_packet_end = packet.end_ms
        return packet


class RecordingInference(FollowerInference):
    def __init__(self, *args, **kwargs):
        self.resets = 0
        super().__init__(*args, **kwargs)

    def reset_stream(self):
        self.resets += 1
        super().reset_stream()


class MemoryReporter:
    def __init__(self):
        self.events = []

    def poll_commands(self):
        return None, None

    def drain_output_commands(self):
        return []

    def event(self, event, audio_ms, cost, state):
        self.events.append({"note": int(event[1]), "audio_ms": float(audio_ms)})

    def drop(self, *args):
        pass

    def status(self, *args, **kwargs):
        pass


def run_case(bank, model, rate, channels, timing_mode):
    notes = (0, 7, 14)
    waveform = np.zeros(16 * 16000, np.float32)
    for index, note in enumerate(notes):
        reference = bank.reference_waveform(2, note)
        start = int((.4 + index * 5.0) * 16000)
        waveform[start:start + len(reference)] += reference * .6
    # The identical source waveform is repeated at 48k. The real runtime FIR
    # performs its normal 48k->16k conversion (including its state and phase).
    if rate == 48000:
        waveform = np.repeat(waveform, 3)
    buffer = RecordingBuffer(rate, channels, input_latency_ms=10)
    # Actual device log values are intentionally retained, not a new clock
    # origin chosen to make its implausibly future ADC field pass validation.
    stream_origin = 82572.7764802
    audio_origin = stream_origin * 1000 - 10
    buffer.set_clock_anchor(stream_origin, stream_origin * 1000 - .00005, .0002)
    inference = RecordingInference(model, acoustic_bank=bank)
    reporter = MemoryReporter()
    pump = ReferenceCapturePump(buffer, inference, reporter, rate, 0, clock=lambda: 0.0)
    hop = rate // 100
    for index, start in enumerate(range(0, len(waveform), hop)):
        jitter_ms = (0.0, 1.1, -.8, .2)[index % 4]
        current = stream_origin + index * .01 + jitter_ms / 1000
        if timing_mode == "valid_adc":
            timing = {"input_buffer_adc_time": stream_origin - .01 + index * .01,
                      "current_time": current}
        elif timing_mode == "future_adc":
            timing = {"input_buffer_adc_time": current + .01, "current_time": current}
        elif timing_mode == "foreign_adc":
            timing = {"input_buffer_adc_time": current + 1000, "current_time": current}
        else:
            timing = {"input_buffer_adc_time": 0, "current_time": current}
        segment = waveform[start:start + hop]
        interleaved = (segment[:, None] if channels == 1 else
                       np.column_stack((segment * .8, segment * 1.2)))
        assert buffer.enqueue(interleaved.astype(np.float32).tobytes(), hop, timing, 0,
                              current * 1000 + .0172)
        assert pump.step(0)
    events = [{**event, "relative_ms": round(event["audio_ms"] - audio_origin, 4)}
              for event in reporter.events]
    return {"rate": rate, "channels": channels, "timing_mode": timing_mode,
            "packets": pump.packets, "frames": pump.frames, "model_resets": inference.resets,
            "discontinuities": buffer.discontinuities, "dropped": pump.dropped,
            "timing_qualities": dict(buffer.qualities),
            "maximum_sample_jump_ms": buffer.maximum_sample_jump_ms,
            "events": events, "expected_notes": list(notes),
            "passed": inference.resets == 0 and buffer.discontinuities == 0
                      and [event["note"] for event in events] == list(notes)
                      and buffer.maximum_sample_jump_ms < .001}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--record-only", action="store_true",
                        help="record the failing baseline without asserting expected recovery")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    bank_path = root / "artifacts/f4-optimization-20260915/acoustic_templates.npz"
    manifest = root / "Domiso/follower_runtime/models/manifest.json"
    bank = TemplateBank.load(bank_path)
    model = load_runtime_manifest(manifest, "Lyre")
    cases = [run_case(bank, model, rate, channels, mode)
             for rate, channels in ((16000, 1), (48000, 1), (48000, 2))
             for mode in ("valid_adc", "future_adc")]
    cases.extend(run_case(bank, model, 48000, 2, mode)
                 for mode in ("foreign_adc", "missing_adc"))
    sources = [root / "tools/follower_ml" / name for name in
               ("audio_capture.py", "reference_capture.py", "runtime.py", "acoustic_frontend.py")]
    sources += [bank_path, model.path]
    report = {"scope": "hardware-free real callback byte queue -> FIR -> reference inference -> ONNX",
              "audio_device_opened": False, "game_keys_sent": False,
              "source_sha256": {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in sources},
              "cases": cases, "passed": sum(case["passed"] for case in cases), "total": len(cases)}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"passed": report["passed"], "total": report["total"],
                      "cases": [{key: case[key] for key in ("rate", "channels", "timing_mode", "model_resets", "events", "passed")}
                                for case in cases]}, indent=2))
    if not args.record_only:
        assert report["passed"] == report["total"], "callback continuity regression; see report"
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
