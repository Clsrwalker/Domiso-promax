"""Causal acoustic evidence for the F4 melody follower (NumPy only).

This is an independent implementation of positive spectral flux and phase
prediction error, informed by the established onset descriptors documented in
aubio's official source: https://github.com/aubio/aubio/blob/master/src/spectral/specdesc.c
It does not embed or require aubio. Nonnegative spectral template fitting adds
game-instrument evidence; neither an onset nor a template match identifies the
player who produced the sound. The caller must still handle its own playback.

All windows end at the current input sample. There is no lookahead, audio I/O,
keyboard output, torch, or model dependency in this module.
"""

from __future__ import annotations

import argparse
import json
from dataclasses import dataclass
from pathlib import Path

import numpy as np

from .common import HOP_SAMPLES, INSTRUMENTS, NOTE_COUNT, SAMPLE_RATE


WINDOW_SAMPLES = 640
FFT_SIZE = 1024
SPECTRAL_BINS = FFT_SIZE // 2 + 1
BANK_FORMAT = 1


def _spectrum(samples: np.ndarray, end: int) -> np.ndarray:
    frame = np.zeros(WINDOW_SAMPLES, dtype=np.float32)
    start = max(0, end - WINDOW_SAMPLES)
    available = samples[start : min(end, len(samples))]
    if len(available):
        frame[-len(available) :] = available
    frame -= frame.mean()
    return np.abs(np.fft.rfft(frame * np.hanning(WINDOW_SAMPLES), FFT_SIZE)).astype(np.float32)


@dataclass(frozen=True)
class AcousticConfig:
    nnls_iterations: int = 16
    minimum_rms: float = 0.0003
    minimum_flux: float = 0.12
    adaptive_flux_ratio: float = 1.55
    adaptive_flux_offset: float = 0.025
    onset_refractory_ms: float = 40.0


@dataclass(frozen=True)
class AcousticEvidence:
    """Advisory measurements, not MIDI events or calibrated probabilities.

    note_confidence sums to one when sound is present. note_novelty compares
    nonnegative activation growth with the preceding frame; 0 means no growth.
    sample_end is the end of the received audio, never the inference wall clock.
    Arrays belong to this result and will not be overwritten by later pushes.
    """

    onset: bool
    onset_strength: float
    complex_novelty: float
    rms: float
    note_activation: np.ndarray
    note_confidence: np.ndarray
    note_novelty: np.ndarray
    spectral_fit: float
    sample_end: int
    magnitude: np.ndarray


@dataclass
class TemplateBank:
    """Attack/sustain dictionaries plus playback references in a portable NPZ.

    templates: (instrument, FFT bin, 2 * note), unit-norm weighted magnitudes.
    weights: (instrument, FFT bin), fixed spectral whitening per instrument.
    reference_audio: (instrument, note, sample), source waveforms padded with 0.
    The references are instrument samples, not measured game-output references;
    an echo estimator must calibrate their delay/gain and acknowledge mismatch.
    """

    templates: np.ndarray
    weights: np.ndarray
    reference_audio: np.ndarray
    reference_lengths: np.ndarray
    metadata: dict

    @classmethod
    def from_assets(cls, root: Path | str) -> "TemplateBank":
        root = Path(root)
        manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8-sig"))
        if int(manifest["sample_rate"]) != SAMPLE_RATE:
            raise ValueError(f"template assets must be {SAMPLE_RATE} Hz")
        raw = np.zeros((len(INSTRUMENTS), SPECTRAL_BINS, NOTE_COUNT * 2), dtype=np.float32)
        refs: dict[tuple[int, int], np.ndarray] = {}
        # Include the zero-padded attack frames actually encountered by the
        # causal runtime, rather than training on future-centred FFT windows.
        attack_ends = (320, 480, 640, 800, 960)
        sustain_ends = (1280, 1920, 2880, 4160)
        for asset in manifest["assets"]:
            instrument = INSTRUMENTS.index(asset["instrument"])
            note = int(asset["note_index"])
            if not 0 <= note < NOTE_COUNT or (instrument, note) in refs:
                raise ValueError("template manifest has invalid or duplicate note")
            audio = np.load(root / asset["npy"], allow_pickle=False).astype(np.float32)
            audio = audio[int(asset.get("onset_sample", 0)) :]
            if audio.ndim != 1 or not np.isfinite(audio).all() or not np.any(audio):
                raise ValueError(f"invalid note reference: {asset['npy']}")
            refs[instrument, note] = audio
            for variant, ends in enumerate((attack_ends, sustain_ends)):
                frames = np.stack([_spectrum(audio, end) for end in ends])
                frames /= np.maximum(np.linalg.norm(frames, axis=1, keepdims=True), 1e-8)
                raw[instrument, :, variant * NOTE_COUNT + note] = frames.mean(axis=0)
        if len(refs) != len(INSTRUMENTS) * NOTE_COUNT:
            raise ValueError("all 63 instrument-note assets are required")
        # Suppress low-information bins while preventing loud shared harmonics
        # from overwhelming weaker identifying partials. These fixed weights
        # remain identical between construction and streaming inference.
        weights = 1.0 / np.sqrt(np.maximum(raw.mean(axis=2), 0.008))
        frequencies = np.fft.rfftfreq(FFT_SIZE, 1.0 / SAMPLE_RATE)
        weights[:, frequencies < 65] = 0.0
        templates = raw * weights[:, :, None]
        templates /= np.maximum(np.linalg.norm(templates, axis=1, keepdims=True), 1e-8)
        references = np.zeros((len(INSTRUMENTS), NOTE_COUNT, max(map(len, refs.values()))), np.float32)
        lengths = np.zeros((len(INSTRUMENTS), NOTE_COUNT), dtype=np.int32)
        for (instrument, note), audio in refs.items():
            references[instrument, note, : len(audio)] = audio
            lengths[instrument, note] = len(audio)
        return cls(templates, weights.astype(np.float32), references, lengths, {
            "format": BANK_FORMAT,
            "sample_rate": SAMPLE_RATE,
            "window_samples": WINDOW_SAMPLES,
            "fft_size": FFT_SIZE,
            "instruments": list(INSTRUMENTS),
            "source": "Specy/genshin-music instrument samples, MIT; same assets as follower training",
            "source_sha256": [item.get("source_sha256", "") for item in manifest["assets"]],
            "reference_onset": "sample 0; trimmed using source manifest onset_sample",
        })

    def reference_waveform(self, instrument_index: int, note: int) -> np.ndarray:
        """Return the original-length mono reference, acoustic onset at sample 0.

        This is a read-only view of the stored source audio; trim it further in
        the caller if an echo estimator only needs the first second.
        """
        if not 0 <= instrument_index < len(INSTRUMENTS) or not 0 <= note < NOTE_COUNT:
            raise ValueError("invalid reference instrument or note")
        audio = self.reference_audio[instrument_index, note, : self.reference_lengths[instrument_index, note]].view()
        audio.flags.writeable = False
        return audio

    def save(self, path: Path | str) -> None:
        path = Path(path)
        path.parent.mkdir(parents=True, exist_ok=True)
        np.savez_compressed(path, templates=self.templates, weights=self.weights,
                            reference_audio=self.reference_audio, reference_lengths=self.reference_lengths,
                            metadata=np.asarray(json.dumps(self.metadata, sort_keys=True)))

    @classmethod
    def load(cls, path: Path | str) -> "TemplateBank":
        with np.load(path, allow_pickle=False) as data:
            metadata = json.loads(str(data["metadata"].item()))
            expected = {"format": BANK_FORMAT, "sample_rate": SAMPLE_RATE,
                        "window_samples": WINDOW_SAMPLES, "fft_size": FFT_SIZE,
                        "instruments": list(INSTRUMENTS)}
            if any(metadata.get(key) != value for key, value in expected.items()):
                raise ValueError("incompatible acoustic template bank")
            bank = cls(data["templates"].astype(np.float32), data["weights"].astype(np.float32),
                       data["reference_audio"].astype(np.float32), data["reference_lengths"].astype(np.int32), metadata)
        if bank.templates.shape != (len(INSTRUMENTS), SPECTRAL_BINS, NOTE_COUNT * 2):
            raise ValueError("invalid template dictionary shape")
        if bank.weights.shape != (len(INSTRUMENTS), SPECTRAL_BINS):
            raise ValueError("invalid template weights shape")
        if bank.reference_audio.ndim != 3 or bank.reference_audio.shape[:2] != (len(INSTRUMENTS), NOTE_COUNT):
            raise ValueError("invalid reference audio shape")
        if bank.reference_lengths.shape != (len(INSTRUMENTS), NOTE_COUNT):
            raise ValueError("invalid reference lengths shape")
        arrays = (bank.templates, bank.weights, bank.reference_audio)
        if not all(np.isfinite(array).all() for array in arrays):
            raise ValueError("non-finite template bank values")
        if np.any(bank.templates < 0) or np.any(bank.weights < 0):
            raise ValueError("negative template magnitude or weight")
        if np.any(bank.reference_lengths <= 0) or np.any(bank.reference_lengths > bank.reference_audio.shape[2]):
            raise ValueError("invalid reference length")
        return bank


class StreamingAcousticFrontEnd:
    def __init__(self, bank: TemplateBank, instrument_index: int = 0,
                 config: AcousticConfig | None = None) -> None:
        if not 0 <= instrument_index < len(INSTRUMENTS):
            raise ValueError("instrument_index must be 0, 1, or 2")
        self.config = config or AcousticConfig()
        if self.config.nnls_iterations < 1:
            raise ValueError("nnls_iterations must be positive")
        self.bank = bank
        self.instrument_index = instrument_index
        self.dictionary = np.ascontiguousarray(bank.templates[instrument_index])
        self.dictionary_transpose = np.ascontiguousarray(self.dictionary.T)
        self.weights = bank.weights[instrument_index]
        self.gram = self.dictionary_transpose @ self.dictionary
        self.step = 1.0 / max(float(np.linalg.norm(self.gram, ord=2)), 1e-8)
        self.window = np.hanning(WINDOW_SAMPLES).astype(np.float32)
        self.reset()

    def reset(self) -> None:
        self.buffer = np.zeros(WINDOW_SAMPLES, np.float32)
        self.previous_magnitude = np.zeros(SPECTRAL_BINS, np.float32)
        self.previous_phase = np.zeros(SPECTRAL_BINS, np.float32)
        self.previous_phase_delta = np.zeros(SPECTRAL_BINS, np.float32)
        self.previous_activation = np.zeros(NOTE_COUNT, np.float32)
        self.coefficients = np.zeros(NOTE_COUNT * 2, np.float32)
        self.flux_baseline = 0.0
        self.sample_end = 0
        self.last_onset_sample = -SAMPLE_RATE

    def push(self, hop: np.ndarray) -> AcousticEvidence:
        hop = np.asarray(hop, dtype=np.float32)
        if hop.shape != (HOP_SAMPLES,) or not np.isfinite(hop).all():
            raise ValueError(f"expected {HOP_SAMPLES} finite mono samples")
        self.buffer[:-HOP_SAMPLES] = self.buffer[HOP_SAMPLES:]
        self.buffer[-HOP_SAMPLES:] = hop
        self.sample_end += HOP_SAMPLES
        frame = self.buffer - self.buffer.mean()
        spectrum = np.fft.rfft(frame * self.window, FFT_SIZE)
        magnitude = np.abs(spectrum).astype(np.float32)
        phase = np.angle(spectrum).astype(np.float32)
        rms = float(np.sqrt(np.mean(np.square(frame), dtype=np.float64)))
        # Sum relative positive spectral change. Dividing by current energy
        # permits repeated strikes over a ringing tail without a silence gate.
        weighted = magnitude * self.weights
        previous = self.previous_magnitude * self.weights
        flux = float(np.maximum(weighted - previous, 0).sum() / max(weighted.sum(), 1e-8))
        predicted = self.previous_magnitude * np.exp(1j * (self.previous_phase + self.previous_phase_delta))
        complex_novelty = float(np.sum(np.abs(spectrum - predicted) * self.weights) / max(weighted.sum(), 1e-8))
        cross = self.dictionary_transpose @ weighted
        # Projected accelerated gradient solves min ||D a - magnitude||^2,
        # a >= 0. Warm starting is causal; no negative cancellation of notes.
        coefficients = self.coefficients.copy()
        extrapolated = coefficients.copy()
        momentum = 1.0
        for _ in range(self.config.nnls_iterations):
            updated = np.maximum(0, extrapolated + self.step * (cross - self.gram @ extrapolated))
            next_momentum = (1 + np.sqrt(1 + 4 * momentum * momentum)) / 2
            extrapolated = updated + ((momentum - 1) / next_momentum) * (updated - coefficients)
            coefficients = updated
            momentum = next_momentum
        activation = coefficients.reshape(2, NOTE_COUNT).sum(axis=0)
        confidence = activation / max(float(activation.sum()), 1e-8)
        # Use a floor proportional to the loudest note, so weak numerical
        # leakage cannot look like infinitely strong new-note evidence.
        novelty = np.maximum(0, activation - self.previous_activation) / np.maximum(
            activation, max(float(activation.max()) * 0.15, 1e-6)
        )
        residual = weighted - self.dictionary @ coefficients
        fit = float(np.clip(1 - np.linalg.norm(residual) / max(np.linalg.norm(weighted), 1e-8), 0, 1))
        threshold = max(self.config.minimum_flux,
                        self.flux_baseline * self.config.adaptive_flux_ratio + self.config.adaptive_flux_offset)
        refractory = round(self.config.onset_refractory_ms * SAMPLE_RATE / 1000)
        onset = (rms >= self.config.minimum_rms and flux >= threshold
                 and self.sample_end - self.last_onset_sample >= refractory)
        if onset:
            self.last_onset_sample = self.sample_end
        # A transient cannot instantly raise its own threshold. Slow adaptation
        # handles modulation without requiring silence before a new note.
        self.flux_baseline = self.flux_baseline * 0.9 + min(flux, 0.3) * 0.1
        self.previous_phase_delta = np.angle(np.exp(1j * (phase - self.previous_phase))).astype(np.float32)
        self.previous_phase = phase
        self.previous_magnitude = magnitude
        self.previous_activation = activation
        self.coefficients = coefficients
        if rms < self.config.minimum_rms:
            confidence = np.zeros(NOTE_COUNT, np.float32)
            novelty = np.zeros(NOTE_COUNT, np.float32)
        return AcousticEvidence(bool(onset), flux, complex_novelty, rms, activation.copy(),
                                confidence.copy(), novelty.copy(), fit, self.sample_end, magnitude.copy())


def main() -> int:
    parser = argparse.ArgumentParser(description="Build a dependency-light game timbre template bank.")
    parser.add_argument("assets", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    bank = TemplateBank.from_assets(args.assets)
    bank.save(args.output)
    print(f"wrote {args.output}: {bank.templates.shape[0]} instruments, {NOTE_COUNT} notes each")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
