from __future__ import annotations

import hashlib
import json
import subprocess
from dataclasses import asdict, dataclass
from pathlib import Path

import numpy as np


SAMPLE_RATE = 16_000
HOP_SAMPLES = 160
FRAME_MS = HOP_SAMPLES * 1000.0 / SAMPLE_RATE
NOTE_COUNT = 21
INSTRUMENTS = ("HarmonicKey", "LeapingSpiritPiano", "Lyre")
NOTE_FREQUENCIES = np.asarray(
    [
        130.8128,
        146.8324,
        164.8138,
        174.6141,
        195.9977,
        220.0000,
        246.9417,
        261.6256,
        293.6648,
        329.6276,
        349.2282,
        391.9954,
        440.0000,
        493.8833,
        523.2511,
        587.3295,
        659.2551,
        698.4565,
        783.9909,
        880.0000,
        987.7666,
    ],
    dtype=np.float32,
)


def file_number_to_note_index(file_number: int) -> int:
    """Map Specy/genshin-music's high/middle/low file order to Domiso 0..20."""
    if not 0 <= file_number < NOTE_COUNT:
        raise ValueError(f"invalid source note number: {file_number}")
    if file_number <= 6:
        return file_number + 14
    if file_number <= 13:
        return file_number
    return file_number - 14


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def decode_audio_ffmpeg(path: Path, sample_rate: int = SAMPLE_RATE) -> np.ndarray:
    command = [
        "ffmpeg",
        "-v",
        "error",
        "-i",
        str(path),
        "-ac",
        "1",
        "-ar",
        str(sample_rate),
        "-f",
        "f32le",
        "pipe:1",
    ]
    result = subprocess.run(command, check=True, capture_output=True)
    return np.frombuffer(result.stdout, dtype="<f4").astype(np.float32, copy=True)


def robust_onset_sample(samples: np.ndarray) -> int:
    """Find a stable acoustic start while ignoring MP3 pre-echo and tiny DC noise."""
    if samples.size < 1:
        return 0
    absolute = np.abs(samples)
    peak = float(np.max(absolute))
    if peak <= 1e-7:
        return 0
    threshold = max(peak * 0.018, 2e-4)
    above = absolute >= threshold
    # Require several samples in a short neighbourhood, not one MP3 artifact.
    votes = np.convolve(above.astype(np.int16), np.ones(32, dtype=np.int16), mode="same")
    candidates = np.flatnonzero(votes >= 5)
    return max(0, int(candidates[0]) - 16) if candidates.size else 0


def active_end_sample(samples: np.ndarray, onset: int) -> int:
    if samples.size <= onset:
        return onset
    power = np.square(samples.astype(np.float64))
    window = 320
    kernel = np.ones(window, dtype=np.float64) / window
    rms = np.sqrt(np.convolve(power, kernel, mode="same"))
    peak = float(np.max(rms[onset:]))
    if peak <= 1e-7:
        return onset
    active = np.flatnonzero(rms[onset:] >= max(peak * 0.018, 1e-4))
    if not active.size:
        return onset
    return min(samples.size, onset + int(active[-1]) + window // 2)


@dataclass(frozen=True)
class AssetRecord:
    instrument: str
    instrument_index: int
    note_index: int
    source_file_number: int
    source_sha256: str
    sample_rate: int
    sample_count: int
    onset_sample: int
    active_end_sample: int
    npy: str


def prepare_assets(source_root: Path, output_root: Path) -> list[AssetRecord]:
    audio_root = source_root / "public" / "assets" / "audio" / "genshin"
    output_root.mkdir(parents=True, exist_ok=True)
    records: list[AssetRecord] = []
    for instrument_index, instrument in enumerate(INSTRUMENTS):
        instrument_root = output_root / instrument
        instrument_root.mkdir(parents=True, exist_ok=True)
        for file_number in range(NOTE_COUNT):
            source = audio_root / instrument / f"{file_number}.mp3"
            if not source.is_file():
                raise FileNotFoundError(source)
            note_index = file_number_to_note_index(file_number)
            decoded = decode_audio_ffmpeg(source)
            onset = robust_onset_sample(decoded)
            active_end = active_end_sample(decoded, onset)
            # Preserve a little pre-attack context for MP3 pre-echo augmentation.
            trim_start = max(0, onset - int(0.015 * SAMPLE_RATE))
            trimmed = decoded[trim_start:].copy()
            onset -= trim_start
            active_end -= trim_start
            peak = float(np.max(np.abs(trimmed))) if trimmed.size else 0.0
            if peak > 1e-7:
                trimmed /= peak
            relative = Path(instrument) / f"{note_index:02d}.npy"
            np.save(output_root / relative, trimmed.astype(np.float32))
            records.append(
                AssetRecord(
                    instrument=instrument,
                    instrument_index=instrument_index,
                    note_index=note_index,
                    source_file_number=file_number,
                    source_sha256=sha256_file(source),
                    sample_rate=SAMPLE_RATE,
                    sample_count=int(trimmed.size),
                    onset_sample=int(onset),
                    active_end_sample=int(min(trimmed.size, active_end)),
                    npy=relative.as_posix(),
                )
            )
    records.sort(key=lambda record: (record.instrument_index, record.note_index))
    manifest = {
        "format": 1,
        "sample_rate": SAMPLE_RATE,
        "instruments": list(INSTRUMENTS),
        "note_frequencies": NOTE_FREQUENCIES.tolist(),
        "assets": [asdict(record) for record in records],
    }
    (output_root / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    return records


def load_manifest(asset_root: Path) -> dict:
    return json.loads((asset_root / "manifest.json").read_text(encoding="utf-8"))

