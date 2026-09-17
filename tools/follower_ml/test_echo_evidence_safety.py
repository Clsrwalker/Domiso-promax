"""Hardware-free guards for evidence-only PLAY handling and joint hypotheses."""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np

from .echo_reference import EchoConfig, OutputEchoTracker, RenderReference


class PairBank:
    def __init__(self, correlation=0.0):
        rng = np.random.default_rng(465)
        first = rng.normal(size=160)
        first -= first.mean()
        first /= np.linalg.norm(first)
        second = rng.normal(size=160)
        second -= second.mean()
        second -= (first @ second) * first
        second /= np.linalg.norm(second)
        self.own = first.astype(np.float32)
        self.peer = (first * correlation + second * np.sqrt(1 - correlation**2)).astype(np.float32)

    def reference_waveform(self, instrument_index, note):
        return self.own if instrument_index == 0 else self.peer


def prepare(bank, observed):
    tracker = OutputEchoTracker(bank, 1)
    tracker.note_output(9, 0, 90, 0)
    tracker.history = np.asarray(observed, np.float32).copy()
    tracker.last_end_ms = 10.0
    return tracker


def joint_separation():
    bank = PairBank()
    positive = prepare(bank, bank.own * .65 + bank.peer * .7)
    assert positive.try_joint_candidate(12, 10)
    reference = positive.references[0]
    assert not reference.matched
    assert abs(reference.provisional_gain - .65) < 1e-5
    residual, mask = positive.residual_at(positive.history, 10)
    assert np.array_equal(residual, positive.history) and not mask.any()
    assert positive.matched_total == 0 and not positive.peer_references
    # Rereading an existing probe cannot extend its deadline.
    deadline = reference.provisional_until_ms
    assert not positive.try_joint_candidate(12, 20)
    positive.has_acoustic_candidate(20)
    assert reference.provisional_until_ms == deadline
    assert not positive.has_acoustic_candidate(deadline + 1)
    positive.reset()
    assert not positive.references and not positive.provisional_tails

    for correlation in (0.0, .99, 1.0):
        bank = PairBank(correlation)
        peer_only = prepare(bank, bank.peer * .65)
        assert not peer_only.try_joint_candidate(12, 10)
        if correlation == .99:
            # A drifted single peer is 99.8% explained by its own template.
            # Positive pair gains are not independent evidence for own sound.
            drifted = prepare(bank, bank.peer + .4 * bank.own)
            assert not drifted.try_joint_candidate(12, 10)
    bank = PairBank()
    calibrated = prepare(bank, bank.own + .7 * bank.peer)
    calibrated.references[0].calibrated = True
    calibrated.references[0].expected_delay_ms = 0.0
    assert calibrated.try_joint_candidate(12, 10)
    assert calibrated.references[0].provisional_gain == 1.0
    stale_volume = prepare(bank, bank.own * 1.4 + .7 * bank.peer)
    stale_volume.references[0].calibrated = True
    stale_volume.references[0].expected_delay_ms = 0.0
    assert not stale_volume.try_joint_candidate(12, 10)
    return "joint requires improvement over best single source; collinear/drift controls rejected"


def silent_command():
    bank = PairBank()
    tracker = OutputEchoTracker(bank, 1)
    tracker.note_output(9, 0, 500, 0)
    for end in range(10, 201, 10):
        evidence = tracker.push(np.zeros(160, np.float32), end)
        assert not evidence.acoustic_candidate and not evidence.suppressed.any()
        assert evidence.removed_rms == 0
    assert not tracker.references and tracker.unmatched_total == 1
    return "silent PLAY has no mask, provisional wait or subtraction"


def historical_tail_retention():
    bank = PairBank()
    tracker = OutputEchoTracker(bank, 1, EchoConfig(history_ms=300))
    old = RenderReference(9, 0, 90, bank.own, onset_ms=10, gain=.65, matched=True)
    tracker.references.append(old)
    tracker.last_end_ms = 10.0
    tracker.history = np.zeros(160, np.float32)
    for end in (20, 30, 40):
        evidence = tracker.push(np.zeros(160, np.float32), end)
    # The waveform ended at 20ms. It no longer subtracts or counts as live own
    # sound, but fitting historical audio must still explain its old samples.
    assert old in tracker.references
    assert evidence.matched_references == 0 and evidence.removed_rms == 0
    assert not evidence.suppressed.any() and not evidence.acoustic_candidate
    future = RenderReference(12, 30, 90, bank.peer)
    explained = tracker._without_background(bank.own.copy() * .65, 10, future)
    assert np.max(np.abs(explained)) < 1e-7
    for end in range(50, 341, 10):
        tracker.push(np.zeros(160, np.float32), end)
    assert not tracker.references
    return "ended waveform retained only while fitting history can still contain its tail"


def causal_confirmation():
    bank = PairBank()
    tracker = prepare(bank, bank.own * .65 + bank.peer * .7)
    assert tracker.try_joint_candidate(12, 10)
    reference = tracker.references[0]
    # A short joint hypothesis is not a full match, even if checked repeatedly.
    for _ in range(5):
        tracker._fit(reference, 10)
    assert not reference.matched and tracker.matched_total == 0
    frozen_gain = reference.provisional_gain
    tracker.observe_peer(12, 10)
    tracker.observe_peer(12, 10)
    assert len(tracker.peer_references) == 1
    assert reference.provisional_gain == frozen_gain
    return "short hypothesis neither confirms itself nor duplicates tentative peer identity"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    checks = [test() for test in (joint_separation, silent_command,
                                  historical_tail_retention, causal_confirmation)]
    report = {"ok": True, "checks": checks, "audio_opened": False, "keys_sent": False}
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
