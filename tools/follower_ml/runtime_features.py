from __future__ import annotations

import numpy as np

from .common import HOP_SAMPLES, NOTE_FREQUENCIES, SAMPLE_RATE


WINDOW_SAMPLES = 640
FFT_SIZE = 1024
MEL_BINS = 80
PARTIALS = (1.0, 2.0, 3.0, 4.0)
PARTIAL_WEIGHTS = (1.0, 0.55, 0.32, 0.20)
FEATURE_DIM = MEL_BINS + len(NOTE_FREQUENCIES) * 2 + 2


def _hz_to_mel(value: np.ndarray | float) -> np.ndarray:
    return 2595.0 * np.log10(1.0 + np.asarray(value) / 700.0)


def _mel_to_hz(value: np.ndarray | float) -> np.ndarray:
    return 700.0 * (np.power(10.0, np.asarray(value) / 2595.0) - 1.0)


def _make_mel_filter() -> np.ndarray:
    points = _mel_to_hz(
        np.linspace(float(_hz_to_mel(70.0)), float(_hz_to_mel(SAMPLE_RATE / 2.0)), MEL_BINS + 2)
    )
    bins = points * FFT_SIZE / SAMPLE_RATE
    frequencies = np.arange(FFT_SIZE // 2 + 1, dtype=np.float32)
    filters = np.zeros((MEL_BINS, frequencies.size), dtype=np.float32)
    for index in range(MEL_BINS):
        left, centre, right = bins[index : index + 3]
        filters[index] = np.maximum(
            0.0,
            np.minimum(
                (frequencies - left) / max(1e-6, centre - left),
                (right - frequencies) / max(1e-6, right - centre),
            ),
        )
    filters /= np.maximum(filters.sum(axis=1, keepdims=True), 1e-6)
    return filters


def _make_harmonic_kernels() -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    positions = np.arange(WINDOW_SAMPLES, dtype=np.float32)
    window = np.hanning(WINDOW_SAMPLES).astype(np.float32)
    frequencies = np.asarray(
        [float(note * partial) for note in NOTE_FREQUENCIES for partial in PARTIALS],
        dtype=np.float32,
    )
    angles = 2.0 * np.pi * frequencies[:, None] * positions[None, :] / SAMPLE_RATE
    cosine = np.cos(angles).astype(np.float32) * window[None, :]
    sine = np.sin(angles).astype(np.float32) * window[None, :]
    weights = np.tile(np.asarray(PARTIAL_WEIGHTS, dtype=np.float32), len(NOTE_FREQUENCIES))
    return cosine, sine, weights


class StreamingNumpyFeatureExtractor:
    """Dependency-light copy of the exactly matched training front-end."""

    def __init__(self) -> None:
        self.window = np.hanning(WINDOW_SAMPLES).astype(np.float32)
        self.mel_filter = _make_mel_filter()
        self.harmonic_cosine, self.harmonic_sine, self.harmonic_weights = _make_harmonic_kernels()
        self.buffer = np.zeros(WINDOW_SAMPLES, dtype=np.float32)
        self.previous_harmonic = np.zeros(len(NOTE_FREQUENCIES), dtype=np.float32)
        self.previous_rms = np.float32(0.0)

    def reset(self) -> None:
        self.buffer.fill(0.0)
        self.previous_harmonic.fill(0.0)
        self.previous_rms = np.float32(0.0)

    def push(self, hop: np.ndarray) -> np.ndarray:
        hop = np.asarray(hop, dtype=np.float32)
        if hop.shape != (HOP_SAMPLES,):
            raise ValueError(f"expected {HOP_SAMPLES} samples, got {hop.shape}")
        self.buffer[:-HOP_SAMPLES] = self.buffer[HOP_SAMPLES:]
        self.buffer[-HOP_SAMPLES:] = hop
        frame = self.buffer - np.mean(self.buffer)
        magnitude = np.abs(np.fft.rfft(frame * self.window, n=FFT_SIZE)).astype(np.float32)
        power = np.square(magnitude)
        mel = np.log1p((self.mel_filter @ power) * 18.0)
        real = self.harmonic_cosine @ frame
        imaginary = self.harmonic_sine @ frame
        partial_power = (np.square(real) + np.square(imaginary)) * self.harmonic_weights
        harmonic = np.log1p(
            partial_power.reshape(len(NOTE_FREQUENCIES), len(PARTIALS)).sum(axis=-1) * 0.02
        )
        harmonic_flux = np.maximum(0.0, harmonic - self.previous_harmonic)
        rms = np.sqrt(np.mean(np.square(frame), dtype=np.float64) + 1e-8)
        log_rms = np.float32(np.log1p(rms * 120.0))
        rms_flux = np.float32(max(0.0, log_rms - self.previous_rms))
        self.previous_harmonic = harmonic
        self.previous_rms = log_rms
        return np.concatenate((mel, harmonic, harmonic_flux, [log_rms, rms_flux])).astype(np.float32)
