"""Offline control/timing/reset checks for the opt-in acoustic runtime."""
from __future__ import annotations

import argparse
import json
import socket
import time
from unittest.mock import patch
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .runtime import FollowerInference, UdpReporter, load_runtime_manifest, run_loopback


def check_udp() -> dict:
    receiver = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    receiver.bind(("127.0.0.1", 0))
    receiver.settimeout(1.0)
    reporter = UdpReporter("127.0.0.1", receiver.getsockname()[1], "reference-test", 0)
    try:
        reporter.status(0, 0, 0.0)
        _, address = receiver.recvfrom(1024)
        timestamp = time.perf_counter_ns() / 1_000_000
        receiver.sendto(f"DML1|reference-test|PLAY|9|90|32|{timestamp}".encode(), address)
        suppressed, _ = reporter.poll_commands()
        command = reporter.drain_output_commands()
        assert not np.any(suppressed) and command == [(9, timestamp, 90.0)]
        receiver.sendto(b"DML1|reference-test|PLAY|9|90|32", address)
        reporter.poll_commands()
        legacy = reporter.drain_output_commands()
        assert len(legacy) == 1 and abs(legacy[0][1] - timestamp) < 1000
        receiver.sendto(b"DML1|wrong-token|PLAY|9|90|32", address)
        receiver.sendto(b"DML1|reference-test|PLAY|9|nan|32", address)
        reporter.poll_commands()
        assert reporter.drain_output_commands() == []
        reporter.status(1, 2, 3.0, rms=0.02, timing_quality="adc", dropped=4,
                        echo_matched=5, echo_unmatched=6)
        message, _ = receiver.recvfrom(1024)
        assert message.decode().split("|")[3:] == ["1", "2", "3", "20000", "adc", "4", "5", "6"]
        reporter.status(1, 2, 3, rms=.02, echo_probe_deferred=7, echo_probe_dropped=4)
        message, _ = receiver.recvfrom(1024)
        assert message.decode().split("|")[11:] == ["7", "4"]
        return {"timestamp_preserved": True, "legacy_supported": True,
                "invalid_commands_rejected": True, "status_extensions": True,
                "PLAY_never_creates_mask": True, "probe_telemetry": True}
    finally:
        reporter.socket.close()
        receiver.close()


def check_stale_commands() -> dict:
    class Commands:
        def __init__(self, messages):
            self.messages = list(messages)

        def recvfrom(self, size):
            if self.messages:
                return self.messages.pop(0), ("127.0.0.1", 9000)
            raise BlockingIOError

    reporter = UdpReporter("127.0.0.1", 9000, "clock-test", 0)
    reporter.socket.close()
    messages = [f"DML1|clock-test|PLAY|9|90|32|{stamp}".encode()
                for stamp in ("nan", "inf", "bad", "7000", "10100")]
    # A still-valid but old PLAY retains its original clock and must not start
    # a fresh pitch mask. Timestamp-free legacy clients still use receipt time.
    messages += [b"DML1|clock-test|PLAY|12|90|32|9500", b"DML1|clock-test|PLAY|5|90|32"]
    reporter.socket = Commands(messages)
    with patch("tools.follower_ml.runtime.time.perf_counter_ns", return_value=10_000_000_000), \
            patch("tools.follower_ml.runtime.time.monotonic", return_value=10.0):
        mask, _ = reporter.poll_commands()
    assert reporter.invalid_output_commands == 5
    assert reporter.drain_output_commands() == [(12, 9500.0, 90.0), (5, 10000.0, 90.0)]
    assert not np.any(mask)
    return {"invalid_explicit_timestamps_dropped": 5, "stale_valid_timestamp_preserved": True,
            "old_play_does_not_renew_pitch_guard": True, "timestamp_free_legacy_supported": True}


def check_joint_launch() -> dict:
    # Check the adapter boundary without creating a model or an audio device.
    for bank, profile in ((None, None), (Path("bank.npz"), None), (None, Path("own.json"))):
        try:
            run_loopback(None, None, None, bank, self_calibration=profile, joint_calibrated_echo=True)
        except ValueError as error:
            assert "requires" in str(error)
        else:
            raise AssertionError("joint mode accepted missing own reference inputs")
    with patch("tools.follower_ml.reference_capture.run_reference_loopback", return_value=7) as adapter:
        assert run_loopback(None, None, None, Path("bank.npz"), "Lyre", Path("own.json"), True) == 7
        assert adapter.call_args.kwargs == {"joint_calibrated_echo": True, "heard_memory": None}
        run_loopback(None, None, None, Path("bank.npz"), "Lyre", Path("own.json"))
        assert adapter.call_args.kwargs == {"joint_calibrated_echo": False, "heard_memory": None}
        run_loopback(None, None, None, Path("bank.npz"), heard_memory=Path("memory.sqlite3"))
        assert adapter.call_args.kwargs["heard_memory"] == Path("memory.sqlite3")
    return {"missing_profile_or_bank_rejected": True, "explicit_opt_in_forwarded": True,
            "default_remains_off": True, "audio_not_opened": True}


def check_memory_commands() -> dict:
    class Commands:
        def __init__(self, messages):
            self.messages = list(messages)

        def recvfrom(self, size):
            if self.messages:
                return self.messages.pop(0).encode(), ("127.0.0.1", 9000)
            raise BlockingIOError

    reporter = UdpReporter("127.0.0.1", 9000, "memory-test", 0)
    reporter.socket.close()
    reporter.socket = Commands([
        "DML1|memory-test|MEMORY_CTL|1|1|1|1|9950",
        "DML1|memory-test|MEMORY_CTL|2|1|1|1|9000",  # stale control cannot renew focus
        "DML1|memory-test|MEMORY_CTL|3|1|1|1|10100",  # future
        "DML1|memory-test|MEMORY_CTL|3|1|1|1|nan",
        "DML1|memory-test|MEMORY_CTL|4|2|1|1|9950",
        "DML1|wrong|MEMORY_CTL|5|1|1|1|9950",
        "DML1|memory-test|PLAY|9|90|-1000042|9990",
    ])
    with patch("tools.follower_ml.runtime.time.perf_counter_ns", return_value=10_000_000_000):
        mask, _ = reporter.poll_commands()
    assert reporter.drain_memory_controls() == [(1, True, True, True)]
    assert reporter.drain_prediction_commands() == [(9, 9990., 42)]
    assert reporter.drain_output_commands() == [(9, 9990., 90.)]
    assert not np.any(mask)
    assert reporter.drain_memory_controls() == reporter.drain_prediction_commands() == []
    return {"stale_future_invalid_wrong_token_control_rejected": True,
            "prediction_id_separate_from_acoustic_evidence": True, "PLAY_creates_no_mask": True}


def check_reset(bank: TemplateBank, manifest: Path) -> dict:
    model = load_runtime_manifest(manifest, "HarmonicKey")
    follower = FollowerInference(model, acoustic_bank=bank)
    note = bank.reference_waveform(0, 9)
    for frame in range(20):
        follower.push(note[frame * 160:(frame + 1) * 160], frame_end_ms=(frame + 1) * 10)
    follower.note_output(9, 200, 90, 1)
    follower.echo_probe_deferred = 3
    follower.echo_probe_dropped = 2
    follower.reset_stream()
    assert follower.echo.references == [] and follower.echo.peer_references == []
    assert follower._pending_echo_events == [] and follower._audio_history == []
    assert not np.any(follower._shadow_suppressed_until)
    assert not follower.echo.provisional_tails
    assert follower.echo_probe_deferred == follower.echo_probe_dropped == 0
    assert not np.any(follower.hidden) and not np.any(follower._shadow.hidden)
    fresh = FollowerInference(model, acoustic_bank=bank)
    # Adapter gap recovery replays the original command. Without its actual
    # other-instrument sound, this must not reinstate a mask or extra waiting.
    follower.note_output(9, 9990, 210, 1)
    events = []
    for frame in range(30):
        hop = np.zeros(160, np.float32) if frame < 5 else note[(frame - 5) * 160:(frame - 4) * 160]
        a, _ = follower.push(hop, frame_end_ms=10000 + (frame + 1) * 10)
        b, _ = fresh.push(hop, frame_end_ms=10000 + (frame + 1) * 10)
        assert a == b, (frame, a, b)
        if a is not None:
            events.append({"frame": frame, "note": a[1]})
    assert events
    return {"reset_matches_fresh_stream": True, "restored_silent_PLAY_matches_no_PLAY": True,
            "probe_state_and_counters_cleared": True, "events": events}


def check_delayed_learning(bank: TemplateBank, manifest: Path) -> dict:
    """Verification delay must not become a tempo change in phrase memory."""
    follower = FollowerInference(load_runtime_manifest(manifest, "HarmonicKey"), acoustic_bank=bank)
    captured_times = []
    observe = follower.memory.observe

    def record(note, timestamp, confidence, attack):
        captured_times.append(timestamp)
        return observe(note, timestamp, confidence, attack)

    follower.memory.observe = record
    silence = np.zeros(160, np.float32)
    follower.push(silence, frame_end_ms=10010.0)
    follower.push(silence, frame_end_ms=10020.0)
    event = (1 << 9, 9, .9, .9, 1 << 9, (9,), (.9,), .9, 0)
    # Release an already verified event twenty milliseconds after its captured
    # decision time, as the echo verification queue does during live following.
    follower._ready_echo_events.append((10010.0, event))
    emitted, _ = follower.push(silence, frame_end_ms=10030.0)
    assert emitted == event and follower.last_event_audio_ms == 10010.0
    assert captured_times == [0.0], captured_times
    follower.reset_stream()
    assert follower._stream_first_end_ms is None
    return {"queued_event_uses_capture_time": True, "memory_time_ms": captured_times[0]}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bank", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    bank = TemplateBank.load(args.bank)
    result = {"udp": check_udp(), "stale_commands": check_stale_commands(), "joint_launch": check_joint_launch(),
              "memory_commands": check_memory_commands(),
              "reset": check_reset(bank, args.manifest),
              "delayed_learning": check_delayed_learning(bank, args.manifest)}
    payload = json.dumps(result, indent=2)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(payload + "\n", encoding="utf-8")
    print(payload)


if __name__ == "__main__":
    main()
