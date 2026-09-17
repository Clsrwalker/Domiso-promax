from __future__ import annotations

import math

import numpy as np
import torch
import torch.nn.functional as F
from torch import Tensor, nn

from .common import HOP_SAMPLES, NOTE_FREQUENCIES, SAMPLE_RATE


WINDOW_SAMPLES = 640  # 40 ms, always right-aligned: no future samples.
FFT_SIZE = 1024
MEL_BINS = 80
PARTIALS = (1.0, 2.0, 3.0, 4.0)
PARTIAL_WEIGHTS = (1.0, 0.55, 0.32, 0.20)
FEATURE_DIM = MEL_BINS + len(NOTE_FREQUENCIES) * 2 + 2


def hz_to_mel(value: np.ndarray | float) -> np.ndarray:
    return 2595.0 * np.log10(1.0 + np.asarray(value) / 700.0)


def mel_to_hz(value: np.ndarray | float) -> np.ndarray:
    return 700.0 * (np.power(10.0, np.asarray(value) / 2595.0) - 1.0)


def make_mel_filter() -> np.ndarray:
    minimum = float(hz_to_mel(70.0))
    maximum = float(hz_to_mel(SAMPLE_RATE / 2.0))
    points = mel_to_hz(np.linspace(minimum, maximum, MEL_BINS + 2))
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


def make_harmonic_filter() -> np.ndarray:
    frequencies = np.arange(FFT_SIZE // 2 + 1, dtype=np.float32) * SAMPLE_RATE / FFT_SIZE
    filters = np.zeros((len(NOTE_FREQUENCIES), frequencies.size), dtype=np.float32)
    for note_index, fundamental in enumerate(NOTE_FREQUENCIES):
        for partial, weight in zip(PARTIALS, PARTIAL_WEIGHTS):
            target = float(fundamental * partial)
            if target >= SAMPLE_RATE / 2.0:
                continue
            # A narrow triangular bank retains more pitch detail than mel bins.
            width = max(7.0, target * 0.012)
            filters[note_index] += weight * np.maximum(0.0, 1.0 - np.abs(frequencies - target) / width)
    filters /= np.maximum(filters.sum(axis=1, keepdims=True), 1e-6)
    return filters


def make_harmonic_kernels() -> tuple[np.ndarray, np.ndarray, np.ndarray]:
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


class CausalFeatureExtractor(nn.Module):
    """Torch feature front-end with exact frame parity for training and replay."""

    def __init__(self) -> None:
        super().__init__()
        self.register_buffer("window", torch.hann_window(WINDOW_SAMPLES, periodic=False))
        self.register_buffer("mel_filter", torch.from_numpy(make_mel_filter()))
        cosine, sine, weights = make_harmonic_kernels()
        self.register_buffer("harmonic_cosine", torch.from_numpy(cosine))
        self.register_buffer("harmonic_sine", torch.from_numpy(sine))
        self.register_buffer("harmonic_weights", torch.from_numpy(weights))

    def forward(self, waveform: Tensor) -> Tensor:
        if waveform.ndim != 2:
            raise ValueError(f"expected [batch,samples], got {tuple(waveform.shape)}")
        # Left padding makes frame N end at sample (N+1)*hop. No right/future pad.
        padded = F.pad(waveform, (WINDOW_SAMPLES - HOP_SAMPLES, 0))
        frames = padded.unfold(1, WINDOW_SAMPLES, HOP_SAMPLES)
        frames = frames - frames.mean(dim=-1, keepdim=True)
        spectrum = torch.fft.rfft(frames * self.window, n=FFT_SIZE, dim=-1)
        magnitude = spectrum.abs()
        power = magnitude.square()
        mel = torch.log1p(torch.matmul(power, self.mel_filter.t()) * 18.0)
        real = torch.matmul(frames, self.harmonic_cosine.t())
        imaginary = torch.matmul(frames, self.harmonic_sine.t())
        partial_power = (real.square() + imaginary.square()) * self.harmonic_weights
        harmonic_power = partial_power.reshape(*partial_power.shape[:-1], len(NOTE_FREQUENCIES), len(PARTIALS)).sum(dim=-1)
        harmonic = torch.log1p(harmonic_power * 0.02)
        previous_harmonic = F.pad(harmonic[:, :-1], (0, 0, 1, 0))
        harmonic_flux = torch.relu(harmonic - previous_harmonic)
        rms = torch.sqrt(torch.mean(frames.square(), dim=-1) + 1e-8)
        log_rms = torch.log1p(rms * 120.0).unsqueeze(-1)
        previous_rms = F.pad(log_rms[:, :-1], (0, 0, 1, 0))
        rms_flux = torch.relu(log_rms - previous_rms)
        return torch.cat((mel, harmonic, harmonic_flux, log_rms, rms_flux), dim=-1)


class StreamingNumpyFeatureExtractor:
    """Reference streaming implementation used to verify the runtime front-end."""

    def __init__(self) -> None:
        self.window = np.hanning(WINDOW_SAMPLES).astype(np.float32)
        self.mel_filter = make_mel_filter()
        self.harmonic_cosine, self.harmonic_sine, self.harmonic_weights = make_harmonic_kernels()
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
        harmonic = np.log1p(partial_power.reshape(len(NOTE_FREQUENCIES), len(PARTIALS)).sum(axis=-1) * 0.02)
        harmonic_flux = np.maximum(0.0, harmonic - self.previous_harmonic)
        rms = np.sqrt(np.mean(np.square(frame), dtype=np.float64) + 1e-8)
        log_rms = np.float32(np.log1p(rms * 120.0))
        rms_flux = np.float32(max(0.0, log_rms - self.previous_rms))
        self.previous_harmonic = harmonic
        self.previous_rms = log_rms
        return np.concatenate(
            (mel, harmonic, harmonic_flux, [log_rms, rms_flux])
        ).astype(np.float32)


def assert_feature_parity(waveform: np.ndarray, atol: float = 2e-4) -> float:
    sample_count = waveform.size - waveform.size % HOP_SAMPLES
    waveform = waveform[:sample_count].astype(np.float32, copy=False)
    torch_features = (
        CausalFeatureExtractor()(torch.from_numpy(waveform).unsqueeze(0))[0].detach().numpy()
    )
    stream = StreamingNumpyFeatureExtractor()
    numpy_features = np.stack(
        [stream.push(waveform[index : index + HOP_SAMPLES]) for index in range(0, sample_count, HOP_SAMPLES)]
    )
    error = float(np.max(np.abs(torch_features - numpy_features)))
    if not math.isfinite(error) or error > atol:
        raise AssertionError(f"feature parity error {error:.6g} exceeds {atol}")
    return error
