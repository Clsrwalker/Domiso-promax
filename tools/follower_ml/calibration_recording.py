"""Own-only loopback acquisition with explicit, timestamped manual notes.

Importing this module never opens audio, installs keyboard hooks, or sends keys.
The optional CLI observes 21 keys by polling only while an explicitly supplied
game PID is foreground. It ends on focus loss; it never plays a calibration
sequence. WAV amplitude is preserved, because normalization destroys gain
calibration. The user's own-only declaration is metadata, not source separation.

Manual opt-in workflow (these examples are not run automatically):
  python -m tools.follower_ml.calibration_recording --game-pid 1234 --instrument Lyre --own-only --output artifacts/my-own-calibration
  python -m tools.follower_ml.self_calibration artifacts/my-own-calibration/recording.wav artifacts/my-own-calibration/annotations.json artifacts/my-own-profile.json --bank artifacts/f4-optimization-20260915/acoustic_templates.npz --require-all-notes

Replace 1234 with the intended game process ID. Select the same own instrument
and playback endpoint that will be used for F4. Set the endpoint to 48 or 16 kHz.
After CAPTURE_READY, wait 0.2 seconds, play each of the 21 keys twice in isolation,
leave at least 5.9 seconds between attacks, and wait 5.5 seconds after the last.
F8 or foreground loss ends recording. The default 360 seconds accommodates all
42 takes. --keys overrides the default low-to-high zxcvbnmasdfghjqwertyu mapping.
The builder's --require-all-notes rejects incomplete instrument profiles.

Known limits: manual key polling has measured uncertainty, rather than an exact
game render timestamp. Trial consistency and audio-clock quality are checked;
failed takes must be recorded again. Other players, music, volume/EQ changes and
device changes are not source-separated or automatically corrected. No real-game
capture is claimed by the synthetic test suite. Profiles are loaded explicitly.
"""
from __future__ import annotations

import argparse
from collections import Counter
from dataclasses import dataclass
import json
import math
from pathlib import Path
import time
import wave

import numpy as np

from .audio_capture import AudioPacket
from .common import INSTRUMENTS, NOTE_COUNT, SAMPLE_RATE


@dataclass(frozen=True)
class RecordingConfig:
    pre_ms: float = 200.0
    post_ms: float = 5500.0
    max_seconds: float = 360.0
    clip_level: float = 0.995
    max_note_uncertainty_ms: float = 10.0
    max_clock_uncertainty_ms: float = 2.0
    max_events: int = 4096
    max_packets: int = 100000

    def __post_init__(self) -> None:
        values = (self.pre_ms, self.post_ms, self.max_seconds, self.clip_level,
                  self.max_note_uncertainty_ms, self.max_clock_uncertainty_ms)
        if not all(math.isfinite(value) for value in values):
            raise ValueError("recording limits must be finite")
        if self.pre_ms < 50 or self.post_ms < 100 or self.max_seconds <= 0 or not 0 < self.clip_level <= 1 or self.max_note_uncertainty_ms < 0 or self.max_clock_uncertainty_ms < 0:
            raise ValueError("invalid recording limits")
        if any(isinstance(value, bool) or not isinstance(value, int) or value <= 0
               for value in (self.max_events, self.max_packets)):
            raise ValueError("invalid recording count limits")


class RecordingLimitReached(RuntimeError):
    pass


class OwnOnlyRecording:
    """Single-consumer collector using the same absolute QPC-ms audio clock.

    Call capture_opened only after the real stream has successfully started,
    then arm explicitly. note_down always journals its original timestamp,
    even before arming; pre-ready events are rejected rather than retimestamped.
    AudioPacket arrays are copied. Hardware access belongs to the caller.
    """

    def __init__(self, sample_rate: int, instrument: str, *, own_only: bool,
                 config: RecordingConfig | None = None, metadata: dict | None = None) -> None:
        if isinstance(sample_rate, bool) or int(sample_rate) != sample_rate or not 8000 <= sample_rate <= 192000:
            raise ValueError("invalid sample rate")
        if instrument not in INSTRUMENTS:
            raise ValueError("select an explicit own instrument")
        if own_only is not True:
            raise ValueError("an explicit own-only recording declaration is required")
        self.sample_rate = int(sample_rate)
        self.instrument = instrument
        self.config = config or RecordingConfig()
        self.metadata = dict(metadata or {})
        self.opened_ms: float | None = None
        self.armed_ms: float | None = None
        self.origin_ms: float | None = None
        self.finished_ms: float | None = None
        self.events: list[dict] = []
        self.packets: list[dict] = []
        self.breaks: list[tuple[float, float, str]] = []
        self._chunks: list[tuple[int, np.ndarray]] = []
        self._end_sample = 0
        self._last_packet_end_ms: float | None = None
        self._last_note_ms = -math.inf
        self._received_packets = 0

    @staticmethod
    def _time(value: float) -> float:
        value = float(value)
        if not math.isfinite(value):
            raise ValueError("timestamp must be finite absolute QPC milliseconds")
        return value

    def capture_opened(self, opened_ms: float) -> None:
        if self.opened_ms is not None or self.finished_ms is not None:
            raise RuntimeError("capture session is single-use")
        self.opened_ms = self._time(opened_ms)

    def arm(self, armed_ms: float) -> None:
        armed_ms = self._time(armed_ms)
        if self.opened_ms is None or armed_ms < self.opened_ms or self.finished_ms is not None:
            raise RuntimeError("capture must be opened before arming")
        self.armed_ms = armed_ms

    def disarm(self, timestamp_ms: float, reason: str = "disarmed") -> None:
        timestamp_ms = self._time(timestamp_ms)
        self.breaks.append((timestamp_ms, timestamp_ms, str(reason)))
        self.armed_ms = None

    def note_down(self, note: int, sent_ms: float, *, uncertainty_ms: float = 0.0,
                  timestamp_kind: str = "explicit_notification") -> int:
        if len(self.events) >= self.config.max_events:
            raise RecordingLimitReached("maximum note journal size reached")
        if isinstance(note, bool) or int(note) != note or not 0 <= note < NOTE_COUNT:
            raise ValueError("note must be a Domiso index from 0 through 20")
        sent_ms, uncertainty_ms = self._time(sent_ms), float(uncertainty_ms)
        if not math.isfinite(uncertainty_ms) or uncertainty_ms < 0:
            raise ValueError("invalid note timestamp uncertainty")
        reason = ""
        if self.finished_ms is not None:
            reason = "after_finish"
        elif self.opened_ms is None or self.armed_ms is None or sent_ms < self.armed_ms:
            reason = "not_armed"
        elif sent_ms < self._last_note_ms:
            reason = "non_monotonic_note"
        elif uncertainty_ms > self.config.max_note_uncertainty_ms:
            reason = "uncertain_note_timestamp"
        self._last_note_ms = max(self._last_note_ms, sent_ms)
        event = {"sequence": len(self.events) + 1, "note": int(note), "sent_ms": sent_ms,
                 "uncertainty_ms": uncertainty_ms, "timestamp_kind": str(timestamp_kind),
                 "rejection": reason}
        self.events.append(event)
        return event["sequence"]

    def consume(self, packet: AudioPacket) -> None:
        if self.opened_ms is None or self.finished_ms is not None:
            raise RuntimeError("capture is not open")
        if self._received_packets >= self.config.max_packets:
            raise RecordingLimitReached("maximum packet journal size reached")
        self._received_packets += 1
        if packet.sample_rate != self.sample_rate:
            raise ValueError("sample-rate changes require a new calibration session")
        samples = np.asarray(packet.samples, dtype=np.float32)
        if samples.ndim != 1 or samples.size == 0:
            raise ValueError("expected a nonempty mono audio packet")
        start = self._time(packet.start_ms)
        end = start + samples.size * 1000.0 / self.sample_rate
        if self.origin_ms is None:
            self.origin_ms = start
        first = round((start - self.origin_ms) * self.sample_rate / 1000.0)
        last = first + samples.size
        max_samples = math.ceil(self.config.max_seconds * self.sample_rate)
        if first < 0:
            self.breaks.append((start, end, "out_of_order_audio"))
            return
        if last > max_samples:
            raise RecordingLimitReached("maximum bounded recording duration reached")
        # A one-sample rounding difference is not a missing buffer. Larger
        # discontinuities retain their real timeline and invalidate trials.
        if abs(first - self._end_sample) <= 1:
            first = self._end_sample
            last = first + samples.size
        elif first != self._end_sample:
            expected_ms = self.origin_ms + self._end_sample * 1000.0 / self.sample_rate
            self.breaks.append((min(expected_ms, start), max(expected_ms, start), "audio_gap_or_overlap"))
        bad = bool(packet.discontinuity or packet.dropped_packets or (packet.status_flags & 3))
        if bad:
            previous = self._last_packet_end_ms if self._last_packet_end_ms is not None else start
            self.breaks.append((min(previous, start), end, "capture_discontinuity"))
        if (packet.timing_quality != "portaudio_adc" or packet.clock_uncertainty_ms is None
                or not math.isfinite(packet.clock_uncertainty_ms)
                or packet.clock_uncertainty_ms < 0
                or packet.clock_uncertainty_ms > self.config.max_clock_uncertainty_ms):
            self.breaks.append((start, end, "uncertain_capture_clock"))
        if not np.isfinite(samples).all():
            self.breaks.append((start, end, "nonfinite_audio"))
            samples = np.nan_to_num(samples, copy=True, nan=0.0, posinf=0.0, neginf=0.0)
        self._chunks.append((first, samples.copy()))
        self._end_sample = max(self._end_sample, last)
        self._last_packet_end_ms = end
        self.packets.append({"start_ms": start, "end_ms": end, "first_sample": first,
                             "samples": int(samples.size), "timing_quality": packet.timing_quality,
                             "clock_uncertainty_ms": (packet.clock_uncertainty_ms if packet.clock_uncertainty_ms is not None
                                                      and math.isfinite(packet.clock_uncertainty_ms)
                                                      and packet.clock_uncertainty_ms >= 0 else None),
                             "callback_ms": packet.callback_ms, "discontinuity": bad,
                             "dropped_packets": packet.dropped_packets, "status_flags": packet.status_flags})

    def finish(self, finished_ms: float) -> None:
        finished_ms = self._time(finished_ms)
        if self.opened_ms is None or self.finished_ms is not None or finished_ms < self.opened_ms:
            raise RuntimeError("only an opened, unfinished session can finish")
        self.finished_ms = finished_ms
        self.armed_ms = None

    def audio(self) -> np.ndarray:
        result = np.zeros(self._end_sample, dtype=np.float32)
        for first, samples in self._chunks:
            result[first:first + samples.size] = samples
        return result

    @property
    def wav_origin_ms(self) -> float | None:
        if self.origin_ms is None:
            return None
        # Match ReferenceCapturePump's effective sample clock. The causal FIR
        # produces y[2] at raw time (2-31)/48000, not at raw sample zero.
        return self.origin_ms + ((2 - 31) * 1000.0 / self.sample_rate if self.sample_rate == 48000 else 0.0)

    def export_audio(self) -> np.ndarray:
        """Use the identical 16/48 kHz signal path as the live follower.

        Unsupported rates fail explicitly: high-quality offline resampling
        alone would still differ from the live runtime's interpolation path.
        """
        audio = self.audio()
        if self.sample_rate == SAMPLE_RATE:
            return audio
        if self.sample_rate != 48000:
            raise ValueError("calibration requires a 16000 or 48000 Hz capture endpoint to match the live signal path")
        positions = np.arange(63, dtype=np.float64) - 31.0
        taps = .30 * np.sinc(.30 * positions) * np.hamming(63)
        taps = (taps / np.sum(taps)).astype(np.float32)
        joined = np.concatenate((np.zeros(62, dtype=np.float32), audio))
        return np.convolve(joined, taps, mode="valid")[2::3].astype(np.float32)

    def annotations(self) -> dict:
        audio = self.audio()
        origin = self.origin_ms
        wav_origin = self.wav_origin_ms
        valid, rejected = [], []
        recording_end = (origin + len(audio) * 1000.0 / self.sample_rate) if origin is not None else -math.inf
        if self.sample_rate == 48000 and wav_origin is not None:
            recording_end = wav_origin + (len(audio) // 3) * 1000.0 / SAMPLE_RATE
        for event in self.events:
            play = event["sent_ms"]
            start, end = play - self.config.pre_ms, play + self.config.post_ms
            reason = event["rejection"]
            if not reason and (origin is None or start < origin or end > recording_end):
                reason = "truncated_window"
            if not reason and any(start <= b and end >= a for a, b, _ in self.breaks):
                reason = "window_crosses_discontinuity"
            if not reason:
                # Guard against both simultaneous notes and a previous attack
                # whose requested isolated tail still overlaps this trial.
                for other in self.events:
                    if other is event:
                        continue
                    other_start = other["sent_ms"] - self.config.pre_ms
                    other_end = other["sent_ms"] + self.config.post_ms
                    if start < other_end and end > other_start:
                        reason = "overlapping_note_windows"
                        break
            if not reason:
                first = max(0, round((start - origin) * self.sample_rate / 1000.0))
                last = min(len(audio), round((end - origin) * self.sample_rate / 1000.0))
                segment = audio[first:last]
                if not segment.size or np.max(np.abs(segment)) >= self.config.clip_level:
                    reason = "clipped_window"
                elif float(np.max(np.abs(segment))) < 1e-5:
                    reason = "silent_window"
            relative = {"note": event["note"], "play_ms": play - wav_origin if wav_origin is not None else None,
                        "window_start_ms": start - wav_origin if wav_origin is not None else None,
                        "window_end_ms": end - wav_origin if wav_origin is not None else None}
            if reason:
                rejected.append({**relative, "sequence": event["sequence"], "sent_ms": play, "reason": reason})
            else:
                valid.append(relative)
        counts = Counter(trial["note"] for trial in valid)
        return {"format": 1, "sample_clock": "wav_relative_ms", "instrument": self.instrument,
                "instrument_index": INSTRUMENTS.index(self.instrument), "own_only": True,
                "own_only_is_user_declared": True, "wav": "recording.wav", "sample_rate": SAMPLE_RATE,
                "capture_sample_rate": self.sample_rate,
                "origin_qpc_ms": wav_origin, "capture_origin_qpc_ms": origin, "capture_opened_ms": self.opened_ms,
                "amplitude_normalized": False, "trials": valid, "rejected_trials": rejected,
                "accepted_per_note": {str(note): counts[note] for note in sorted(counts)},
                "minimum_trials_met": bool(counts) and all(count >= 2 for count in counts.values()),
                "notes_with_two_trials": [note for note in sorted(counts) if counts[note] >= 2],
                "metadata": {**self.metadata, "capture_sample_rate": self.sample_rate,
                             "sample_clock": "wav_relative_ms", "absolute_clock": "QPC_perf_counter_ms",
                             "timing_qualities": sorted({packet["timing_quality"] for packet in self.packets}),
                             "unknown_clock_uncertainty_packets": sum(packet["clock_uncertainty_ms"] is None for packet in self.packets),
                             "maximum_clock_uncertainty_ms": max((packet["clock_uncertainty_ms"] for packet in self.packets
                                                                  if packet["clock_uncertainty_ms"] is not None), default=None),
                             "note_timestamp_kinds": sorted({event["timestamp_kind"] for event in self.events})},
                "recording_config": self.config.__dict__}

    def save(self, directory: Path | str) -> dict:
        """Save useful raw evidence even when there are too few valid trials.

        The profile builder must refuse minimum_trials_met=False. Existing
        recording files are never silently replaced.
        """
        if self.finished_ms is None:
            raise RuntimeError("finish capture before saving")
        directory = Path(directory)
        directory.mkdir(parents=True, exist_ok=True)
        names = ("recording.wav", "annotations.json", "note_events.jsonl", "audio_packets.jsonl")
        if any((directory / name).exists() for name in names):
            raise FileExistsError("choose a new calibration recording directory")
        if self.origin_ms is None or not self._chunks:
            raise ValueError("no audio packets were captured")
        report = self.annotations()
        audio = self.export_audio()
        report["resampling"] = {"method": "runtime_fir63_hamming_phase2" if self.sample_rate != SAMPLE_RATE else "none",
                                "input_rate": self.sample_rate, "output_rate": SAMPLE_RATE,
                                "sample_zero_offset_ms": self.wav_origin_ms - self.origin_ms}
        report["metadata"]["resampling"] = report["resampling"]
        pcm = np.rint(np.clip(audio, -1.0, 1.0) * 32767.0).astype("<i2")
        with wave.open(str(directory / "recording.wav"), "wb") as stream:
            stream.setnchannels(1); stream.setsampwidth(2); stream.setframerate(SAMPLE_RATE)
            stream.writeframes(pcm.tobytes())
        (directory / "annotations.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        for name, rows in (("note_events.jsonl", self.events), ("audio_packets.jsonl", self.packets)):
            (directory / name).write_text("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows), encoding="utf-8")
        return report


def _manual_record(args: argparse.Namespace) -> int:
    """Explicit Windows-only acquisition. This function is not used by tests."""
    import ctypes
    import os
    import queue
    from ctypes import wintypes

    if os.name != "nt":
        raise RuntimeError("manual foreground recording requires Windows")
    if args.game_pid <= 0 or not args.own_only:
        raise ValueError("--game-pid and --own-only are required")
    keys = args.keys.lower().replace(",", "").replace(" ", "")
    if len(keys) != NOTE_COUNT or len(set(keys)) != NOTE_COUNT or not keys.isascii() or not keys.isalpha():
        raise ValueError("--keys must contain 21 unique ASCII letter keys, ordered low to high")
    user32 = ctypes.WinDLL("user32", use_last_error=True)
    user32.GetForegroundWindow.restype = wintypes.HWND
    user32.GetWindowThreadProcessId.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.DWORD))
    user32.GetAsyncKeyState.argtypes = (ctypes.c_int,)
    user32.GetAsyncKeyState.restype = ctypes.c_short
    def foreground_matches() -> bool:
        pid = wintypes.DWORD()
        user32.GetWindowThreadProcessId(user32.GetForegroundWindow(), ctypes.byref(pid))
        return pid.value == args.game_pid
    print("Recording is armed only after the specified game is foreground and capture is open.", flush=True)
    spacing_seconds = (200 + args.post_ms) / 1000 + .2
    print(f"Play only your selected instrument, no peer/background music. Repeat each of 21 notes at least twice, with {spacing_seconds:.1f} s or more between attacks. Wait {args.post_ms / 1000:.1f} s after the last note, then F8 or leaving the game ends recording.", flush=True)
    deadline = time.monotonic() + args.wait_seconds
    while not foreground_matches():
        if time.monotonic() >= deadline:
            raise RuntimeError("specified game did not become foreground; audio was not opened")
        time.sleep(.05)
    # Neither dependency import nor device opening happens without the explicit
    # foreground PID check above. No SendInput/SendEvent or keyboard hook exists.
    import pyaudiowpatch as pyaudio
    from .audio_capture import CallbackCapture
    config = RecordingConfig(post_ms=args.post_ms, max_seconds=args.seconds)
    session = None
    with pyaudio.PyAudio() as manager:
        device = manager.get_default_wasapi_loopback() if args.device_index is None else manager.get_device_info_by_index(args.device_index)
        if int(round(float(device["defaultSampleRate"]))) not in (SAMPLE_RATE, 48000):
            raise ValueError("set the Windows playback endpoint to 48000 or 16000 Hz before calibration")
        if not foreground_matches():
            raise RuntimeError("game lost foreground before audio opening")
        with CallbackCapture(manager, device, max_packets=64) as capture:
            opened = time.perf_counter_ns() / 1_000_000.0
            session = OwnOnlyRecording(capture.sample_rate, args.instrument, own_only=True, config=config,
                metadata={"device_name": str(device["name"]), "device_index": int(device["index"]),
                          "channels_averaged": capture.channels, "game_pid": args.game_pid,
                          "key_order_low_to_high": keys, "timestamp_source": "foreground_key_poll", "poll_ms": 2.0})
            session.capture_opened(opened)
            if not foreground_matches():
                raise RuntimeError("game lost foreground before capture arming")
            previous = [bool(user32.GetAsyncKeyState(ord(key.upper())) & 0x8000) for key in keys]
            session.arm(opened)
            print("CAPTURE_READY — wait 0.2 s of quiet, then play isolated notes. This process will not send keys.", flush=True)
            last_poll = opened
            try:
                while time.perf_counter_ns() / 1_000_000.0 - opened < args.seconds * 1000:
                    now = time.perf_counter_ns() / 1_000_000.0
                    if not foreground_matches() or user32.GetAsyncKeyState(0x77) & 0x8000:
                        session.disarm(now, "focus_lost_or_F8")
                        break
                    current = [bool(user32.GetAsyncKeyState(ord(key.upper())) & 0x8000) for key in keys]
                    for note, down in enumerate(current):
                        if down and not previous[note]:
                            session.note_down(note, now, uncertainty_ms=max(0.0, now-last_poll), timestamp_kind="manual_key_poll_observed")
                    previous, last_poll = current, now
                    try:
                        session.consume(capture.get(timeout=.002))
                    except queue.Empty:
                        pass
                    except RecordingLimitReached:
                        break
            except KeyboardInterrupt:
                session.disarm(time.perf_counter_ns() / 1_000_000.0, "interrupted")
            finally:
                session.finish(time.perf_counter_ns() / 1_000_000.0)
    report = session.save(args.output)
    print(json.dumps({"directory": str(args.output.resolve()), "accepted_trials": len(report["trials"]),
                      "rejected_trials": len(report["rejected_trials"]), "accepted_per_note": report["accepted_per_note"]}, ensure_ascii=False), flush=True)
    return 0 if report["minimum_trials_met"] else 2


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game-pid", type=int, required=True, help="record only while this game process is foreground")
    parser.add_argument("--instrument", choices=INSTRUMENTS, required=True, help="your own instrument, not the followed player's instrument")
    parser.add_argument("--own-only", action="store_true", required=True, help="explicitly declare that no peer or background music is present")
    parser.add_argument("--output", type=Path, required=True, help="new recording directory")
    parser.add_argument("--keys", default="zxcvbnmasdfghjqwertyu", help="21 manual keys ordered low to high")
    parser.add_argument("--device-index", type=int)
    parser.add_argument("--seconds", type=float, default=360.0)
    parser.add_argument("--wait-seconds", type=float, default=45.0)
    parser.add_argument("--post-ms", type=float, default=5500.0)
    args = parser.parse_args(argv)
    if not math.isfinite(args.seconds) or not 3 <= args.seconds <= 600 or not math.isfinite(args.wait_seconds) or not 0 < args.wait_seconds <= 300:
        parser.error("recording seconds must be 3–600; foreground wait seconds must be 0–300")
    if not math.isfinite(args.post_ms) or not 100 <= args.post_ms <= 10000:
        parser.error("post-ms must be 100–10000")
    try:
        return _manual_record(args)
    except (OSError, ValueError, RuntimeError) as error:
        print(f"Calibration recording did not complete: {error}")
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
