from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import torch
from torch import Tensor
from torch.utils.data import Dataset

from .common import HOP_SAMPLES, INSTRUMENTS, NOTE_COUNT, SAMPLE_RATE, load_manifest


@dataclass(frozen=True)
class NoteAsset:
    samples: np.ndarray
    onset: int
    active_end: int


class AssetBank:
    def __init__(self, root: Path) -> None:
        manifest = load_manifest(root)
        self.root = root
        self.assets: dict[tuple[int, int], NoteAsset] = {}
        for record in manifest["assets"]:
            samples = np.load(root / record["npy"]).astype(np.float32, copy=False)
            key = (int(record["instrument_index"]), int(record["note_index"]))
            self.assets[key] = NoteAsset(
                samples=samples,
                onset=int(record["onset_sample"]),
                active_end=int(record["active_end_sample"]),
            )
        expected = len(INSTRUMENTS) * NOTE_COUNT
        if len(self.assets) != expected:
            raise ValueError(f"expected {expected} assets, found {len(self.assets)}")

    def get(self, instrument: int, note: int) -> NoteAsset:
        return self.assets[(instrument, note)]


def _soft_onset(target: np.ndarray, frame: int, note: int) -> None:
    if 0 <= frame < target.shape[0]:
        target[frame, note] = 1.0
    if frame - 1 >= 0:
        target[frame - 1, note] = max(target[frame - 1, note], 0.18)
    if frame + 1 < target.shape[0]:
        target[frame + 1, note] = max(target[frame + 1, note], 0.30)


class SyntheticFollowerDataset(Dataset[tuple[Tensor, dict[str, Tensor]]]):
    """Deterministic-on-index synthetic peer performances from real note samples."""

    def __init__(
        self,
        asset_root: Path,
        *,
        length: int,
        frames: int = 192,
        seed: int = 20260819,
        split: str = "train",
        augment: bool = True,
        forced_instrument: int | None = None,
    ) -> None:
        self.bank = AssetBank(asset_root)
        self.length = int(length)
        self.frames = int(frames)
        self.samples = self.frames * HOP_SAMPLES
        split_offset = {"train": 0, "validation": 10_000_000, "test": 20_000_000}[split]
        self.seed = int(seed) + split_offset
        self.base_seed = self.seed
        self.split = split
        self.augment = bool(augment)
        self.forced_instrument = forced_instrument

    def set_epoch(self, epoch: int) -> None:
        if self.split == "train":
            self.seed = self.base_seed + int(epoch) * 1_000_003

    def __len__(self) -> int:
        return self.length

    def _rng(self, index: int) -> np.random.Generator:
        return np.random.default_rng(self.seed + index * 7919)

    def __getitem__(self, index: int) -> tuple[Tensor, dict[str, Tensor]]:
        rng = self._rng(index)
        instrument = (
            int(self.forced_instrument)
            if self.forced_instrument is not None
            else int(rng.integers(0, len(INSTRUMENTS)))
        )
        audio = np.zeros(self.samples, dtype=np.float32)
        onset = np.zeros((self.frames, NOTE_COUNT), dtype=np.float32)
        acoustic_onset = np.zeros((self.frames, NOTE_COUNT), dtype=np.float32)
        active = np.zeros_like(onset)
        retrigger = np.zeros_like(onset)
        melody = np.zeros_like(onset)
        active_until = np.zeros(NOTE_COUNT, dtype=np.int64)

        # A random-walk primary voice supplies musically coherent training phrases.
        note = int(rng.integers(2, NOTE_COUNT - 2))
        event_sample = int(rng.integers(HOP_SAMPLES, HOP_SAMPLES * 5))
        events: list[tuple[int, list[int], int]] = []
        while event_sample < self.samples - HOP_SAMPLES * 3:
            melody_note = note
            chord = [melody_note]
            if rng.random() < 0.24:
                for interval in rng.choice(np.asarray([-7, -5, -4, -3, 3, 4, 5, 7]), size=int(rng.integers(1, 3)), replace=False):
                    candidate = melody_note + int(interval)
                    if 0 <= candidate < NOTE_COUNT and candidate not in chord:
                        chord.append(candidate)
            events.append((event_sample, chord, melody_note))
            step = int(rng.choice(np.asarray([-5, -4, -3, -2, -1, 0, 0, 1, 1, 2, 3, 4, 5])))
            note = int(np.clip(note + step, 0, NOTE_COUNT - 1))
            if rng.random() < 0.10:
                note = int(rng.integers(0, NOTE_COUNT))
            gap_ms = float(rng.choice(np.asarray([55, 70, 85, 105, 125, 150, 180, 220, 280, 360])))
            gap_ms *= float(rng.uniform(0.88, 1.12))
            event_sample += max(HOP_SAMPLES * 4, int(round(gap_ms * SAMPLE_RATE / 1000.0)))

        for event_sample, notes, melody_note in events:
            event_frame = min(self.frames - 1, event_sample // HOP_SAMPLES)
            # A right-aligned 40ms pitch window needs 20..30ms of the new attack
            # to resolve neighbouring low notes. Preserve the acoustic time
            # separately so evaluation can report actual algorithmic latency.
            decision_frame = min(self.frames - 1, event_frame + 2)
            for chord_index, played_note in enumerate(notes):
                asset = self.bank.get(instrument, played_note)
                source_start = 0
                destination_start = event_sample - asset.onset
                if destination_start < 0:
                    source_start = -destination_start
                    destination_start = 0
                available = min(self.samples - destination_start, asset.samples.size - source_start)
                if available <= 0:
                    continue
                gain = float(rng.uniform(0.35, 1.0))
                if chord_index > 0:
                    gain *= float(rng.uniform(0.45, 0.78))
                audio[destination_start : destination_start + available] += (
                    asset.samples[source_start : source_start + available] * gain
                )
                acoustic_onset[event_frame, played_note] = 1.0
                _soft_onset(onset, decision_frame, played_note)
                if active_until[played_note] > event_frame:
                    _soft_onset(retrigger, decision_frame, played_note)
                active_end_sample = destination_start + max(0, asset.active_end - source_start)
                active_end_frame = min(self.frames, int(np.ceil(active_end_sample / HOP_SAMPLES)))
                active[event_frame:active_end_frame, played_note] = 1.0
                active_until[played_note] = max(active_until[played_note], active_end_frame)
            _soft_onset(melody, decision_frame, melody_note)

        if self.augment:
            self._augment(audio, rng)
        targets = {
            "onset": torch.from_numpy(onset),
            "acoustic_onset": torch.from_numpy(acoustic_onset),
            "active": torch.from_numpy(active),
            "retrigger": torch.from_numpy(retrigger),
            "melody": torch.from_numpy(melody),
            "instrument": torch.tensor(instrument, dtype=torch.long),
        }
        return torch.from_numpy(audio), targets

    @staticmethod
    def _augment(audio: np.ndarray, rng: np.random.Generator) -> None:
        # Short reflections approximate game/room reverb while retaining labels.
        dry = audio.copy()
        for _ in range(int(rng.integers(0, 4))):
            delay = int(rng.uniform(0.012, 0.095) * SAMPLE_RATE)
            if delay < audio.size:
                audio[delay:] += dry[:-delay] * float(rng.uniform(0.04, 0.24))
        noise_level = float(10.0 ** rng.uniform(-4.0, -2.1))
        noise = rng.standard_normal(audio.size).astype(np.float32)
        # A tiny one-pole filter makes the noise less synthetic and more BGM-like.
        for sample in range(1, noise.size):
            noise[sample] = noise[sample] * 0.62 + noise[sample - 1] * 0.38
        audio += noise * noise_level
        for _ in range(int(rng.integers(0, 4))):
            start = int(rng.integers(0, max(1, audio.size - 160)))
            width = int(rng.integers(20, 160))
            end = min(audio.size, start + width)
            audio[start:end] += np.hanning((end - start) * 2)[: end - start].astype(np.float32) * float(rng.uniform(-0.06, 0.06))
        audio *= float(rng.uniform(0.22, 0.95))
        drive = float(rng.uniform(0.8, 1.8))
        audio[:] = np.tanh(audio * drive) / max(1.0, drive * 0.82)
