"""Read-only F4 session audit. Key attempts are not proof of in-game sound."""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import statistics


def decode_log(data: bytes) -> str:
    if data.startswith((b"\xff\xfe", b"\xfe\xff")):
        return data.decode("utf-16", errors="replace")
    try:
        return data.decode("utf-8-sig")
    except UnicodeDecodeError:
        return data.decode("mbcs", errors="replace")


def audit(data: bytes) -> dict:
    text = decode_log(data)
    lines = text.splitlines()
    partial = bool(text and not text.endswith(("\n", "\r")))
    if partial:
        lines = lines[:-1]
    sessions, session = [], None
    engine = None
    reference_pattern = re.compile(
        r"F4 reference \| rms ([\d.]+) frames (\d+) timing (\S+) "
        r"dropped (\d+) matched (\d+) unmatched (\d+)"
        r"(?: probeDeferred (\d+) probeDropped (\d+))?"
    )
    for number, line in enumerate(lines, 1):
        if "F4 reference engine |" in line:
            engine = line
        if "F4 ML Melody Follow start |" in line:
            version = re.search(r"\| app (\S+)", line)
            session = {
                "start_line": number, "start": line,
                "version": version.group(1) if version else None,
                "reference_engine": engine,
                "loaded_score_ignored": "DIRECT | loaded score ignored" in line,
                "key_attempts": 0, "pitch_rewrites": [],
                "octave_history_drops": [], "follow_drops": Counter(),
                "decoder_drops": Counter(), "gate_drops": 0,
                "reference_statuses": 0, "reference": None,
                "reference_peak": {"matched": 0, "capture_dropped": 0,
                                   "probe_deferred": None, "probe_dropped": None},
                "latencies_ms": [], "focus_resets": 0, "errors": [],
                "forecast_attempts": 0, "forecast_confirms": 0,
                "forecast_fallbacks": Counter(), "forecast_cancels": Counter(),
                "last_memory_state": None,
            }
            sessions.append(session)
            engine = None
        if session is None:
            continue
        if "F4 MEMORY state |" in line:
            session["last_memory_state"] = {"line": number, "text": line}
        if "F4 TRACE forecastEmit |" in line:
            session["forecast_attempts"] += 1
        if "F4 TRACE forecastConfirm |" in line:
            session["forecast_confirms"] += 1
        for marker, field in (("forecastFallback", "forecast_fallbacks"), ("forecastCancel", "forecast_cancels")):
            if f"F4 TRACE {marker} |" in line:
                reason = re.search(r"reason (\S+)", line)
                session[field][reason[1] if reason else "unknown"] += 1
        if "F4 TRACE emit |" in line:
            session["key_attempts"] += 1
            pitches = re.search(r"heard (-?\d+) follow (-?\d+)", line)
            correction = re.search(r"corrected (\d+)", line)
            if (pitches and pitches[1] != pitches[2]) or (correction and int(correction[1])):
                session["pitch_rewrites"].append({"line": number, "text": line})
            latency = re.search(r"latency (\d+)ms", line)
            if latency:
                session["latencies_ms"].append(int(latency[1]))
        for marker, field in (("followDrop", "follow_drops"), ("decoderDrop", "decoder_drops")):
            match = re.search(r"F4 TRACE " + marker + r" \| reason (\S+)", line)
            if match:
                session[field][match[1]] += 1
                if marker == "followDrop" and match[1] == "octaveEcho":
                    session["octave_history_drops"].append({"line": number, "text": line})
        if "F4 TRACE gateDrop |" in line:
            session["gate_drops"] += 1
        if "F4 Piano focus loss reset |" in line:
            session["focus_resets"] += 1
        match = reference_pattern.search(line)
        if match:
            fields = match.groups()
            reference = {"line": number, "rms": float(fields[0]),
                         "frames": int(fields[1]), "timing": fields[2],
                         "capture_dropped": int(fields[3]), "matched": int(fields[4]),
                         "unmatched": int(fields[5]),
                         "probe_deferred": int(fields[6]) if fields[6] else None,
                         "probe_dropped": int(fields[7]) if fields[7] else None}
            session["reference_statuses"] += 1
            session["reference"] = reference
            for key in session["reference_peak"]:
                value = reference[key]
                if value is not None:
                    session["reference_peak"][key] = max(session["reference_peak"][key] or 0, value)
        if re.search(r"F4.*(?:ERROR|FAILED|failed|exception)", line):
            session["errors"].append({"line": number, "text": line})
        if "F4 Piano Follow stop |" in line:
            session["stop_line"] = number
            session["stop"] = line
            session = None
    for session in sessions:
        latencies = session.pop("latencies_ms")
        session["estimated_latency_ms"] = {
            "median": statistics.median(latencies), "max": max(latencies)
        } if latencies else None
        session["score_fix_evidence"] = (
            "regression_observed" if session["pitch_rewrites"] else
            "direct_mode_with_output" if session["loaded_score_ignored"] and session["key_attempts"] else
            "insufficient"
        )
        session["echo_evidence"] = (
            "legacy_octave_history_drop_observed" if session["octave_history_drops"] else
            "acoustic_probe_diagnostics_available" if session["reference_peak"]["probe_deferred"] is not None else
            "insufficient"
        )
        session["total_key_attempts"] = session["key_attempts"] + session["forecast_attempts"]
    return {
        "sha256": hashlib.sha256(data).hexdigest(), "complete_lines": len(lines),
        "partial_last_line_ignored": partial, "sessions": sessions,
        "limits": [
            "Key attempts do not confirm that the game accepted a key or produced sound.",
            "Echo counters show model evidence, not independent ground truth of sound ownership.",
            "Without reference audio, logs cannot establish missed notes, pitch accuracy, or real sound latency.",
            "No new-version session means the repair has not yet been verified in this log.",
        ],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = audit(args.log.read_bytes())
    result["source"] = str(args.log.resolve())
    encoded = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(encoded, encoding="utf-8")
    print(json.dumps({"sessions": len(result["sessions"]),
                      "key_attempts": sum(s["key_attempts"] for s in result["sessions"]),
                      "pitch_rewrites": sum(len(s["pitch_rewrites"]) for s in result["sessions"]),
                      "octave_history_drops": sum(len(s["octave_history_drops"]) for s in result["sessions"]),
                      "versions": sorted({s["version"] or "unknown" for s in result["sessions"]}),
                      "output": str(args.output) if args.output else None}))
    if not args.output:
        print(encoded)


if __name__ == "__main__":
    main()
