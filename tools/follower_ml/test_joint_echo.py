"""Numerical and known-mixture checks for the bounded joint timing solver."""
from __future__ import annotations

import argparse
import json
import time
from pathlib import Path

import numpy as np

from .acoustic_frontend import TemplateBank
from .joint_echo import _TemplateWindow, fit_joint_timing


def run(bank: TemplateBank) -> dict:
    rng = np.random.default_rng(2717)
    correlation_errors = []
    for length in (409, 1024, 1893, 2400):
        observed = rng.normal(0, .04, length).astype(np.float32)
        waveform = rng.normal(0, .02, length - 80).astype(np.float32)
        kernel = _TemplateWindow(waveform, length)
        shifts = np.arange(length)
        actual = kernel.dots(observed, shifts)
        expected = np.correlate(observed.astype(np.float64), kernel.waveform.astype(np.float64),
                                "full")[length - 1:]
        error = float(np.max(np.abs(actual - expected)))
        assert error < 1e-10, error
        correlation_errors.append(error)
    records = []
    timings = []
    for instrument in range(3):
        own = bank.reference_waveform(instrument, 9) * .65
        for label, own_start, peer_start, peer_instrument in (
            ("near20", 1152, 832, instrument),
            ("coincident", 1152, 1152, instrument),
            ("different_instrument", 1152, 1152, (instrument + 1) % 3),
            ("jitter", 1169, 832, instrument),
        ):
            length = 2000
            peer = bank.reference_waveform(peer_instrument, 9)
            own_kernel, peer_kernel = _TemplateWindow(own, length), _TemplateWindow(peer, length)
            observed = own_kernel.render(own_start) + .55 * peer_kernel.render(peer_start)
            own_shifts = np.arange(960, 1345)
            peer_shifts = np.arange(1601)
            start = time.perf_counter_ns()
            result = fit_joint_timing(observed, own, peer, own_shifts, peer_shifts, 1152)
            timings.append((time.perf_counter_ns() - start) / 1e6)
            assert abs(result["own_shift"] - own_start) <= 2, (instrument, label, result)
            assert abs(result["projection"] - 1) < .02, (instrument, label, result)
            assert result["residual_energy"] / result["own_energy"] < .001, (instrument, label, result)
            records.append({"instrument": instrument, "case": label, "own_shift_error_samples": result["own_shift"] - own_start,
                            "relative_fit_energy": result["residual_energy"] / result["own_energy"]})
    return {"scope": "FFT numerical identity and known isolated two-source mixtures; not end-to-end game accuracy",
            "checks_passed": True, "correlation_max_error": max(correlation_errors),
            "known_mixtures": records, "fit_ms_mean": float(np.mean(timings)),
            "fit_ms_max": max(timings)}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bank", required=True, type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    report = run(TemplateBank.load(args.bank))
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({key: value for key, value in report.items() if key != "known_mixtures"}))


if __name__ == "__main__":
    main()
