"""Bounded two-source timing hypotheses for an independently calibrated render.

Own amplitude is fixed at its measured value. A nonnegative peer coefficient
is a nuisance parameter used only to align own audio; this module never removes
the peer signal or emits a note. A one-pitch hypothesis cannot prove ownership
of identical coincident waveforms, or replace independent volume validation.
"""
from __future__ import annotations

import numpy as np


class _TemplateWindow:
    def __init__(self, waveform: np.ndarray, length: int):
        self.length = length
        self.waveform = np.zeros(length, np.float32)
        count = min(length, len(waveform))
        self.waveform[:count] = waveform[:count]
        self.prefix_energy = np.cumsum(np.square(self.waveform, dtype=np.float64))
        self.fft_length = 1 << (2 * length - 1).bit_length()
        self.spectrum = np.conjugate(np.fft.rfft(self.waveform.astype(np.float64), self.fft_length))

    def dots(self, observed: np.ndarray, shifts: np.ndarray) -> np.ndarray:
        # Linear correlation at nonnegative lags. Padding to >=2N-1 avoids
        # circular wraparound, including for long decaying sample tails.
        values = np.fft.irfft(np.fft.rfft(np.asarray(observed, dtype=np.float64), self.fft_length) * self.spectrum,
                             self.fft_length)
        return values[shifts]

    def energies(self, shifts: np.ndarray) -> np.ndarray:
        return np.maximum(1e-12, self.prefix_energy[self.length - shifts - 1])

    def render(self, shift: int) -> np.ndarray:
        output = np.zeros(self.length, np.float32)
        output[shift:] = self.waveform[:self.length - shift]
        return output


def fit_joint_timing(observed: np.ndarray, own_waveform: np.ndarray, peer_waveform: np.ndarray,
                     own_shifts: np.ndarray, peer_shifts: np.ndarray, nominal: int,
                     *, prior_weight: float = .001) -> dict | None:
    """Find a bounded fixed-own + positive-peer explanation of captured audio.

    Six local own-only minima plus the calibrated-delay hypothesis seed at
    most three coordinate-descent steps. FFT kernels are reused within a fit;
    no unbounded audio cache or future samples are involved. The result is a
    hypothesis and diagnostics, not a match decision or an error probability.
    """
    observed = np.asarray(observed, dtype=np.float32)
    if observed.ndim != 1 or not len(observed) or not np.isfinite(observed).all():
        raise ValueError("joint timing requires finite mono captured samples")
    for shifts in (own_shifts, peer_shifts):
        if (not len(shifts) or not np.issubdtype(shifts.dtype, np.integer)
                or np.any(shifts < 0) or np.any(shifts >= len(observed))):
            raise ValueError("joint timing shifts must lie inside the captured window")
    if not np.isfinite(prior_weight) or prior_weight < 0:
        raise ValueError("invalid joint timing prior")
    own = _TemplateWindow(own_waveform, len(observed))
    peer = _TemplateWindow(peer_waveform, len(observed))
    own_dots, own_energy = own.dots(observed, own_shifts), own.energies(own_shifts)
    peer_energy = peer.energies(peer_shifts)
    data_energy = float(observed @ observed)
    own_cost = data_energy + own_energy - 2 * own_dots
    radius = max(1, int(np.max(abs(own_shifts - nominal))))
    prior = prior_weight * own_energy * ((own_shifts - nominal) / radius) ** 2
    local = np.flatnonzero((own_cost <= np.r_[np.inf, own_cost[:-1]])
                          & (own_cost <= np.r_[own_cost[1:], np.inf]))
    seeds = list(local[np.argsort((own_cost + prior)[local])[:6]])
    seeds.extend((int(np.argmin(abs(own_shifts - nominal))), int(np.argmin(own_cost + prior))))
    best = None
    for seed in sorted(set(seeds)):
        own_index = seed
        for iteration in range(3):
            own_signal = own.render(int(own_shifts[own_index]))
            residual = observed - own_signal
            peer_dots = peer.dots(residual, peer_shifts)
            gains = np.clip(peer_dots / peer_energy, 0.0, 4.0)
            peer_cost = float(residual @ residual) + gains * gains * peer_energy - 2 * gains * peer_dots
            peer_index = int(np.argmin(peer_cost))
            peer_gain = float(gains[peer_index])
            peer_signal = peer.render(int(peer_shifts[peer_index])) * peer_gain
            cleaned = observed - peer_signal
            dots = own.dots(cleaned, own_shifts)
            values = float(cleaned @ cleaned) + own_energy - 2 * dots + prior
            updated = int(np.argmin(values))
            if updated == own_index or iteration == 2:
                error = observed - own_signal - peer_signal
                residual_energy = float(error @ error)
                cost = residual_energy + float(prior[own_index])
                if best is None or cost < best["cost"]:
                    norm = max(float(cleaned @ cleaned), 1e-12)
                    dot, energy = float(cleaned @ own_signal), float(own_signal @ own_signal)
                    best = {"cost": cost, "own_shift": int(own_shifts[own_index]),
                            "peer_shift": int(peer_shifts[peer_index]), "peer_gain": peer_gain,
                            "correlation": dot / np.sqrt(max(1e-12, energy * norm)),
                            "projection": dot / max(energy, 1e-12), "own_energy": energy,
                            "residual_energy": residual_energy, "data_energy": data_energy}
                break
            own_index = updated
    if best is not None:
        # Coordinate descent can stop one sample away on each source while
        # neither coordinate alone improves. Check a tiny joint neighbourhood
        # to preserve phase alignment without a large two-dimensional search.
        own_near = np.intersect1d(own_shifts, np.arange(best["own_shift"] - 2, best["own_shift"] + 3))
        peer_near = np.intersect1d(peer_shifts, np.arange(best["peer_shift"] - 2, best["peer_shift"] + 3))
        own_signals = np.stack([own.render(int(shift)) for shift in own_near]).astype(np.float64)
        peer_signals = np.stack([peer.render(int(shift)) for shift in peer_near]).astype(np.float64)
        own_energies = np.sum(own_signals ** 2, axis=1)
        peer_energies = np.sum(peer_signals ** 2, axis=1)
        dots = peer_signals @ observed
        cross = own_signals @ peer_signals.T
        gains = np.clip((dots[None, :] - cross) / np.maximum(peer_energies[None, :], 1e-12), 0, 4)
        prior_near = prior_weight * own_energies * ((own_near - nominal) / radius) ** 2
        costs = (data_energy + own_energies[:, None] - 2 * (own_signals @ observed)[:, None]
                 + gains ** 2 * peer_energies[None, :] - 2 * gains * (dots[None, :] - cross)
                 + prior_near[:, None])
        row, column = np.unravel_index(int(np.argmin(costs)), costs.shape)
        if float(costs[row, column]) < best["cost"]:
            own_signal = own_signals[row]
            peer_gain = float(gains[row, column])
            cleaned = observed - peer_signals[column] * peer_gain
            error = cleaned - own_signal
            energy = float(own_energies[row])
            dot = float(cleaned @ own_signal)
            best = {"cost": float(error @ error) + float(prior_near[row]),
                    "own_shift": int(own_near[row]), "peer_shift": int(peer_near[column]),
                    "peer_gain": peer_gain,
                    "correlation": dot / np.sqrt(max(1e-12, energy * float(cleaned @ cleaned))),
                    "projection": dot / max(energy, 1e-12), "own_energy": energy,
                    "residual_energy": float(error @ error), "data_energy": data_energy}
    return best
