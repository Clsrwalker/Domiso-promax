"""Check real UDP fields and AHK audio diagnostics without audio, keys or sockets."""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace

from run_midi_direct_self_test import functions, unquoted

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from follower_ml.runtime import UdpReporter  # noqa: E402


def protocol_messages() -> dict[str, str]:
    class Sink:
        payload = ""

        def sendto(self, payload: bytes, address: tuple[str, int]) -> None:
            self.payload = payload.decode("ascii")

    # Do not instantiate UdpReporter: its constructor opens a UDP socket.
    reporter = UdpReporter.__new__(UdpReporter)
    reporter.socket = Sink()
    reporter.token, reporter.instrument_index, reporter.sequence = "test", 2, 0
    reporter.address = ("127.0.0.1", 0)
    result = {}
    reporter.ready(SimpleNamespace(sha256="a" * 64), "test device", 48000)
    result["ready"] = reporter.socket.payload
    assert result["ready"].split("|")[3:6] == ["2", "48000", "a" * 16]
    reporter.status(302, 298, 854, rms=.09214, timing_quality="callback_latency_estimate",
                    dropped=0, echo_matched=3, echo_unmatched=4)
    result["audio"] = reporter.socket.payload
    reporter.status(302, 298, 854, rms=.09214, timing_quality="callback_latency_estimate",
                    dropped=0, echo_matched=3, echo_unmatched=4,
                    echo_probe_deferred=7, echo_probe_dropped=2)
    result["probe"] = reporter.socket.payload
    assert result["probe"].split("|")[11:] == ["7", "2"]
    reporter.status(302, 298, 854)
    result["legacy"] = reporter.socket.payload
    session = dict(bpm=120, bpm_confidence=.8, predicted_note=10,
                   prediction_confidence=.7, prediction_order=2, learned_events=18,
                   rejected_events=2, repeat_hits=3, cluster_drops=4, hold_ms=175,
                   prior_applied=0, rapid_drops=5, separated_events=6)
    reporter.event((1 << 9, 9, .8, .9, 1 << 9, [9], [.8], .2, 0), 6100, 854, session)
    result["event"] = reporter.socket.payload
    reporter.event((1 << 9, 9, .1, .2, 1 << 9, [9], [.1], .01, 0), 6200, 854, session)
    result["weak_event"] = reporter.socket.payload
    return result


HARNESS = r'''
#NoEnv
#NoTrayIcon
#SingleInstance Off
SetBatchLines, -1
failures := 0
assertions := 0
test_log := ""
test_tip := ""
ensemble_model_started := 1
ensemble_model_ready := 1
ensemble_follow_instrument := "lyre"
ensemble_follow_pending := []
ensemble_follow_last_note := -1
ensemble_follow_last_emit_note := -1
ensemble_follow_voice_a_note := -1
ensemble_follow_start_ms := 1000
ensemble_last_status_ms := 0
ensemble_model_reset_session_metrics()

audio := StrSplit("__AUDIO__", "|")
legacy := StrSplit("__LEGACY__", "|")
event := StrSplit("__EVENT__", "|")
weakEvent := StrSplit("__WEAK_EVENT__", "|")
check(ensemble_model_receive_status(audio, 6000), "current reporter STATUS accepted")
check(Abs(ensemble_model_audio_rms - 0.09214) < 0.0000001, "RMS field and scale")
check(ensemble_model_audio_frames = 298, "processed frame field")
check(ensemble_model_capture_packets = 302, "capture packet field")
check(ensemble_model_last_inference_us = 854, "inference timing field")
check(ensemble_model_event_count = 0, "audio status creates no note")
check(InStr(ensemble_model_audio_diagnostic(6500), "AUDIO RECEIVED"), "nonzero RMS without events is audio")
ensemble_follow_update_runtime_status(6500)
check(InStr(test_status, "AUDIO RECEIVED"), "production follow UI reports audio")
check(!InStr(test_status, "NO AUDIO INPUT"), "production follow UI avoids false silence")
check(test_tip = "", "no false silence notification")
check(InStr(test_log, "audioRms 0.092140") && InStr(test_log, "modelFrames 298"), "log has true RMS and frames")
check(!InStr(test_log, "signalPackets"), "model telemetry does not invent signal packet counts")

probeStatus := StrSplit("__PROBE__", "|")
check(ensemble_model_receive_status(probeStatus, 6100), "optional acoustic probe counters accepted")
check(ensemble_model_echo_probe_known && ensemble_model_echo_probe_deferred = 7
    && ensemble_model_echo_probe_dropped = 2, "acoustic deferrals and drops are distinct counters")
check(InStr(test_log, "matched 3 unmatched 4 probeDeferred 7 probeDropped 2"), "reference log distinguishes waveform match from acoustic probe")
check(InStr(ensemble_model_audio_summary(6150), "probeDeferred 7 probeDropped 2"), "status summary retains acoustic counters")
probeStatus[13] := "invalid"
ensemble_model_receive_status(probeStatus, 6200)
check(!ensemble_model_echo_probe_known && InStr(ensemble_model_audio_summary(6200), "probeDropped unknown"), "invalid optional evidence is unknown, not a confirmed zero")
ensemble_model_receive_status(audio, 6300)
check(!ensemble_model_echo_probe_known, "old STATUS remains compatible without acoustic counters")

ensemble_model_receive_status(audio, 12000)
check(InStr(ensemble_model_audio_diagnostic(12000), "no capture packets"), "heartbeat with stalled capture is not progress")
check(InStr(ensemble_model_audio_diagnostic(18000), "STATUS UNAVAILABLE"), "missing telemetry distinct from silence")
ensemble_model_reset_session_metrics()
silent := audio.Clone()
silent[7] := 0
ensemble_model_receive_status(silent, 6000)
check(InStr(ensemble_model_audio_diagnostic(6500), "endpoint is silent"), "real captured silence remains warning")
ensemble_last_status_ms := 0
ensemble_follow_update_runtime_status(6500)
check(InStr(test_status, "endpoint is silent") && InStr(test_tip, "no instrument audio"), "real silence still notifies")

ensemble_model_receive_status(audio, 7000)
silent[4] := 402
silent[5] := 398
ensemble_model_receive_status(silent, 7500)
check(InStr(ensemble_model_audio_diagnostic(7500), "AUDIO RECEIVED"), "short musical rest does not mean no audio")
silent[4] := 902
silent[5] := 898
ensemble_model_receive_status(silent, 12501)
check(InStr(ensemble_model_audio_diagnostic(12501), "endpoint is silent"), "sustained silence times out")
ensemble_model_reset_session_metrics()
ensemble_model_receive_status(legacy, 6000)
check(!ensemble_model_audio_rms_known, "legacy level is unknown")
check(ensemble_model_audio_diagnostic(6500) = "", "legacy missing RMS is not silence")
check(InStr(ensemble_model_audio_summary(6500), "audioRms unknown"), "legacy log labels unknown level")
bad := legacy.Clone()
bad[4] := "broken"
check(!ensemble_model_receive_status(bad, 7000), "malformed counter rejected")
check(ensemble_model_audio_status_ms = 6000, "bad status does not refresh telemetry")

ensemble_model_reset_session_metrics()
ensemble_model_receive_status(audio, 6000)
check(ensemble_model_receive_event(event, 6120), "actual reporter EVENT accepted")
check(ensemble_model_event_packet_count = 1 && ensemble_model_event_count = 1, "raw and accepted events separately counted")
check(test_match.note = 9 && test_match.selected[1] = 9, "event melody and mask mapping")
check(test_onset = 6080 && test_match.modelSequence = 1, "event clock and sequence mapping")
check(test_match.modelConfidence = .8 && test_match.modelAttack = .9, "event confidence and attack mapping")
check(test_match.sessionBpm = 120 && test_match.sessionHoldMs = 175, "event session fields mapping")
check(test_match.sessionRapidDrops = 5 && test_match.sessionSeparatedEvents = 6, "event trailing fields mapping")
check(ensemble_model_audio_diagnostic(6500) = "", "recognized notes restore regular status")
check(!ensemble_model_receive_event(weakEvent, 6220), "weak EVENT stays rejected")
check(ensemble_model_event_packet_count = 2 && ensemble_model_event_count = 1 && ensemble_model_gate_drop_count = 1, "received versus rejected observable")
ensemble_model_reset_session_metrics()
check(ensemble_model_audio_status_ms = 0 && ensemble_model_capture_packets = 0 && !ensemble_model_audio_rms_known, "session resets audio telemetry")
check(ensemble_model_event_packet_count = 0, "session resets raw event count")
check(!ensemble_model_echo_probe_known && ensemble_model_echo_probe_deferred = 0
    && ensemble_model_echo_probe_dropped = 0, "session resets acoustic probe telemetry")
ensemble_model_ready := 0
check(ensemble_model_audio_diagnostic(6500) = "", "startup is not silent input")

; The legacy detector still uses its original signal/energy diagnostics.
ensemble_model_started := 0
ensemble_last_status_ms := 0
ensemble_io_last_packet_ms := 6000
ensemble_io_last_signal_ms := 0
ensemble_follow_update_runtime_status(6500)
check(InStr(test_status, "endpoint is silent"), "legacy silence behavior preserved")

FileAppend, % "F4 status: " assertions " assertions, " failures " failures`n", *
ExitApp, % failures ? 1 : 0

check(condition, message)
{
    global assertions, failures
    assertions += 1
    if(!condition)
    {
        failures += 1
        FileAppend, % "FAIL: " message "`n", *
    }
}
log_write(message)
{
    global test_log
    test_log .= message "`n"
}
statubar_txt(message)
{
    global test_status
    test_status := message
}
ttm(message, duration)
{
    global test_tip
    test_tip := message
}
ensemble_piano_key_for_note(note)
{
    return "key" note
}
ensemble_follow_model_event(onset, match, strength)
{
    global test_match, test_onset
    test_match := match
    test_onset := onset
    return 1
}
__FUNCTIONS__
'''


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts/f4-status-diagnostics-20260916")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    paths = [ROOT / "Domiso" / name for name in ("EnsembleModel.ahk", "EnsembleFollow.ahk", "F4Memory.ahk")]
    available = {}
    for path in paths:
        available.update(functions(path.read_text(encoding="utf-8-sig")))
    names = ("ensemble_model_reset_session_metrics", "ensemble_model_reset_audio_metrics",
             "ensemble_model_receive_status", "ensemble_model_audio_diagnostic",
             "ensemble_model_audio_summary", "ensemble_model_receive_event",
             "ensemble_model_instrument_cli", "ensemble_follow_uses_loaded_score",
             "ensemble_follow_update_runtime_status", "f4_memory_accept_event")
    source = "\n\n".join(available[name] for name in names)
    if re.search(r"(?mi)^\s*(Send(?:Input|Event|Play|Raw)?|ControlSend|WinActivate|Run|RunWait)\b(?!\s*[:=(.])", unquoted(source)):
        raise ValueError("Unisolated system effect in diagnostic harness")
    harness = HARNESS.replace("__FUNCTIONS__", source)
    messages = protocol_messages()
    for name, message in messages.items():
        harness = harness.replace("__" + name.upper() + "__", message.replace('"', '""'))
    (out / "harness.ahk").write_text(harness, encoding="utf-8-sig")
    with tempfile.TemporaryDirectory(prefix="domiso-f4-status-") as tmp:
        script = Path(tmp) / "test.ahk"
        script.write_text(harness, encoding="utf-8-sig")
        result = subprocess.run([str(ROOT / "Domiso/ahk_compiler/AutoHotkeyU64.exe"),
                                 "/ErrorStdOut", str(script)], cwd=tmp,
                                capture_output=True, text=True, encoding="utf-8",
                                errors="replace", timeout=20)
    output = result.stdout + result.stderr
    match = re.search(r"F4 status: (\d+) assertions, (\d+) failures", output)
    record = dict(passed=result.returncode == 0 and bool(match) and match[2] == "0",
                  exit_code=result.returncode, assertions=int(match[1]) if match else 0,
                  failures=int(match[2]) if match else None,
                  scope="Real Python reporter serialization and production AHK receiver/status functions; output boundary stubbed; no audio, sockets, or keyboard",
                  source_sha256={str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
                                 for path in paths + [ROOT / "tools/follower_ml/runtime.py"]},
                  functions=list(names), protocol_messages=messages)
    (out / "result.log").write_text(output, encoding="utf-8")
    (out / "result.json").write_text(json.dumps(record, indent=2), encoding="utf-8")
    print(output, end="")
    return 0 if record["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
