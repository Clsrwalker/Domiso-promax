"""Offline reference-cancellation checks; never opens capture or emits keys."""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .common import HOP_SAMPLES, SAMPLE_RATE
from .echo_reference import OutputEchoTracker


def run(bank: TemplateBank) -> dict:
    checks = []
    for instrument in range(3):
        for delay_ms in (15.0, 35.0, 77.0625):
            note = 9
            reference = bank.reference_waveform(instrument, note)
            length = 16000
            waveform = np.zeros(length, np.float32)
            own_onset = round((100.0 + delay_ms) * 16)
            count = min(reference.size, length - own_onset)
            waveform[own_onset:own_onset + count] += reference[:count] * 0.4
            # A later same-note peer strike must survive gain estimation. The
            # fitted reference is frozen before this independent strike.
            peer = np.zeros_like(waveform)
            peer_onset = round((100.0 + delay_ms + 180.0) * 16)
            count = min(reference.size, length - peer_onset)
            peer[peer_onset:peer_onset + count] = reference[:count] * 0.3
            waveform += peer
            tracker = OutputEchoTracker(bank, instrument)
            residual = []
            for offset in range(0, length, HOP_SAMPLES):
                if offset == 1600:
                    tracker.note_output(note, 100.0, 210.0)
                evidence = tracker.push(waveform[offset:offset + HOP_SAMPLES], (offset + HOP_SAMPLES) / 16)
                residual.append(evidence.residual)
            residual = np.concatenate(residual)
            # Skip acquisition; cancellation may only use evidence already heard.
            start = own_onset + round(80 * 16)
            error = float(np.linalg.norm(residual[start:] - peer[start:]) / max(1e-8, np.linalg.norm(peer[start:])))
            assert tracker.matched_total == 1, (instrument, delay_ms, "reference not matched")
            assert abs(tracker.last_delay_ms - delay_ms) <= 0.125, (instrument, delay_ms, tracker.last_delay_ms)
            assert error < 0.03, (instrument, delay_ms, error)
            checks.append({"instrument": instrument, "delay_ms": delay_ms,
                           "estimated_delay_ms": tracker.last_delay_ms,
                           "peer_preservation_relative_error": error})

    # A command is not proof that its predicted sound appeared. Unrelated audio
    # must not be destructively cancelled just because that command was sent.
    tracker = OutputEchoTracker(bank, 0)
    tracker.note_output(3, 0.0, 210.0)
    rng = np.random.default_rng(641)
    for frame in range(40):
        hop = rng.normal(0, 0.02, HOP_SAMPLES).astype(np.float32)
        result = tracker.push(hop, (frame + 1) * 10.0)
        np.testing.assert_array_equal(result.residual, hop)
        assert not np.any(result.suppressed) and not result.acoustic_candidate
    assert tracker.matched_total == 0
    return {"matched_reference_cases": checks, "unrelated_audio_unchanged": True,
            "scope": "Same source waveforms with gain/delay changes, plus independent same-note peer and noise; not a real-game AEC test."}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bank", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = run(TemplateBank.load(args.bank))
    payload = json.dumps(result, indent=2)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(payload + "\n", encoding="utf-8")
    print(payload)


if __name__ == "__main__":
    main()
