"""Offline, own-only measured playback references for experimental F4.

No microphone, game, keyboard, or online mixture fitting is used here. The
caller must explicitly attest that recordings contain only its own instrument.
Signal checks can reject poor/ambiguous trials, but cannot prove that attestation.

Waveforms retain recorded absolute amplitude, colouration, and measured tails.
The delay is the PLAY-to-detected-acoustic-onset interval. Onset means the first
noise-qualified attack sample, not an unknowable hardware timestamp. The same
sample is waveform[0]; moving this anchor therefore never introduces a phase
shift when delay and waveform are used together. Tiny subthreshold leading
samples are omitted, and this measurement limitation is stored in provenance.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Iterable

import numpy as np

from .common import INSTRUMENTS, NOTE_COUNT, SAMPLE_RATE


FORMAT = 1
SAMPLE_CLOCK = "wav_relative_ms"


class CalibrationError(ValueError):
    pass


@dataclass(frozen=True)
class CalibrationTrial:
    note: int
    play_ms: float
    window_start_ms: float
    window_end_ms: float


@dataclass(frozen=True)
class CalibrationConfig:
    min_repetitions: int = 2
    min_delay_ms: float = 0.0
    max_delay_ms: float = 200.0
    quiet_before_ms: float = 50.0
    quiet_after_ms: float = 80.0
    match_ms: float = 250.0
    max_alignment_ms: float = 5.0
    minimum_peak: float = 0.001
    maximum_background_rms: float = 0.001
    onset_relative_threshold: float = 0.002
    minimum_reference_correlation: float = 0.78
    minimum_repeat_correlation: float = 0.985
    maximum_gain_cv: float = 0.06
    maximum_delay_std_ms: float = 2.0
    maximum_delay_range_ms: float = 5.0


@dataclass(frozen=True)
class CalibrationNote:
    note: int
    waveform: np.ndarray
    delay_ms: float
    confidence: float
    repetitions: int
    delay_std_ms: float = 0.0
    gain_cv: float = 0.0
    onset_threshold: float = 0.0

    def __post_init__(self) -> None:
        waveform = np.asarray(self.waveform, dtype=np.float32).copy()
        waveform.flags.writeable = False
        object.__setattr__(self, "waveform", waveform)


def _waveform_hash(waveform: np.ndarray) -> str:
    return hashlib.sha256(np.ascontiguousarray(waveform, dtype="<f4").tobytes()).hexdigest()


def _json_path(path: Path | str) -> Path:
    path = Path(path)
    if path.suffix.lower() == ".json":
        return path
    return Path(str(path) + ".json")


@dataclass
class SelfCalibration:
    instrument_index: int
    notes: dict[int, CalibrationNote]
    metadata: dict
    sample_rate: int = SAMPLE_RATE

    def get(self, note: int) -> CalibrationNote | None:
        if not 0 <= note < NOTE_COUNT:
            raise CalibrationError("note must be 0..20")
        return self.notes.get(note)

    def validate(self, bank=None, *, sample_rate: int = SAMPLE_RATE,
                 instrument_index: int | None = None,
                 sample_clock: str = SAMPLE_CLOCK,
                 required_notes: Iterable[int] | None = None) -> None:
        if self.sample_rate != SAMPLE_RATE or sample_rate != SAMPLE_RATE:
            raise CalibrationError("self calibration requires the 16000 Hz inference sample clock")
        if self.metadata.get("sample_clock") != SAMPLE_CLOCK or sample_clock != SAMPLE_CLOCK:
            raise CalibrationError("calibration PLAY timestamps must use wav_relative_ms")
        if self.metadata.get("own_only") is not True:
            raise CalibrationError("calibration lacks explicit own-only provenance")
        if not 0 <= self.instrument_index < len(INSTRUMENTS):
            raise CalibrationError("invalid calibration instrument")
        if instrument_index is not None and instrument_index != self.instrument_index:
            raise CalibrationError("calibration instrument does not match selected own instrument")
        if not self.notes:
            raise CalibrationError("calibration contains no usable notes")
        if required_notes is not None:
            missing = set(required_notes) - set(self.notes)
            if missing:
                raise CalibrationError(f"calibration is missing notes {sorted(missing)}")
        reference_hashes = self.metadata.get("reference_sha256", {})
        for note, record in self.notes.items():
            if note != record.note or not 0 <= note < NOTE_COUNT:
                raise CalibrationError("invalid calibration note mapping")
            waveform = record.waveform
            if waveform.ndim != 1 or waveform.size < 160 or not np.isfinite(waveform).all():
                raise CalibrationError(f"note {note}: invalid recorded waveform")
            if np.max(np.abs(waveform)) < 0.001:
                raise CalibrationError(f"note {note}: silent recorded waveform")
            values = (record.delay_ms, record.confidence, record.delay_std_ms, record.gain_cv, record.onset_threshold)
            if not all(np.isfinite(value) for value in values):
                raise CalibrationError(f"note {note}: invalid measurement")
            if not 0 <= record.delay_ms <= 2000 or not 0 < record.confidence <= 1:
                raise CalibrationError(f"note {note}: out-of-range measurement")
            if record.repetitions < 2 or record.delay_std_ms < 0 or record.gain_cv < 0:
                raise CalibrationError(f"note {note}: insufficient or invalid repeats")
            expected = reference_hashes.get(str(note))
            if not isinstance(expected, str) or len(expected) != 64:
                raise CalibrationError(f"note {note}: missing source reference fingerprint")
            if bank is not None and _waveform_hash(bank.reference_waveform(self.instrument_index, note)) != expected:
                raise CalibrationError(f"note {note}: source bank does not match calibration")
        for key in ("recording_sha256", "annotation_sha256"):
            if not isinstance(self.metadata.get(key), str) or len(self.metadata[key]) != 64:
                raise CalibrationError(f"missing provenance hash: {key}")

    def save(self, path: Path | str) -> Path:
        """Save prefix.json + prefix.npz; accepts either prefix or *.json."""
        self.validate()
        path = _json_path(path)
        path.parent.mkdir(parents=True, exist_ok=True)
        payload = path.with_suffix(".npz")
        np.savez_compressed(payload, **{f"note_{note:02d}": record.waveform for note, record in self.notes.items()})
        manifest = {"format": FORMAT, "sample_rate": self.sample_rate,
                    "instrument_index": self.instrument_index, "instrument": INSTRUMENTS[self.instrument_index],
                    "npz_file": payload.name, "npz_sha256": hashlib.sha256(payload.read_bytes()).hexdigest(),
                    "metadata": self.metadata,
                    "notes": [{key: value for key, value in asdict(record).items() if key != "waveform"}
                              for _, record in sorted(self.notes.items())]}
        path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        return path

    @classmethod
    def load(cls, path: Path | str) -> "SelfCalibration":
        path = _json_path(path)
        manifest = json.loads(path.read_text(encoding="utf-8-sig"))
        if manifest.get("format") != FORMAT:
            raise CalibrationError("unsupported self calibration format")
        filename = manifest.get("npz_file", "")
        if not filename or Path(filename).name != filename:
            raise CalibrationError("calibration payload must be a sibling NPZ filename")
        payload = path.parent / filename
        if hashlib.sha256(payload.read_bytes()).hexdigest() != manifest.get("npz_sha256"):
            raise CalibrationError("calibration payload checksum mismatch")
        records = {}
        with np.load(payload, allow_pickle=False) as data:
            for item in manifest["notes"]:
                note = int(item["note"])
                if note in records:
                    raise CalibrationError("duplicate calibration note")
                records[note] = CalibrationNote(waveform=data[f"note_{note:02d}"], **item)
        profile = cls(int(manifest["instrument_index"]), records, manifest["metadata"], int(manifest["sample_rate"]))
        profile.validate()
        if manifest.get("instrument") != INSTRUMENTS[profile.instrument_index]:
            raise CalibrationError("instrument name/index mismatch")
        return profile


def _best_match(observed: np.ndarray, expected: np.ndarray, max_lag: int,
                length: int) -> tuple[int, float]:
    """Observed begins max_lag samples before the candidate anchor."""
    length = min(length, len(expected), len(observed) - 2 * max_lag)
    if length < 160:
        raise CalibrationError("not enough attack samples for reference validation")
    reference = expected[:length].astype(np.float64)
    signal = observed[: length + 2 * max_lag].astype(np.float64)
    dots = np.correlate(signal, reference, mode="valid")
    cumulative = np.r_[0.0, np.cumsum(np.square(signal))]
    energy = cumulative[length:] - cumulative[:-length]
    scores = dots / np.sqrt(np.maximum(energy * np.dot(reference, reference), 1e-20))
    best = int(np.argmax(scores))
    return best - max_lag, float(scores[best])


def build_calibration(samples: np.ndarray, sample_rate: int, instrument_index: int,
                      trials: Iterable[CalibrationTrial | dict], bank, *, own_only: bool,
                      metadata: dict | None = None, config: CalibrationConfig | None = None,
                      required_notes: Iterable[int] | None = None) -> SelfCalibration:
    """Measure isolated trials; raises on any bad trial instead of cherry-picking.

    PLAY and window times are relative to sample 0 of this recording, in ms.
    Notes not in the schedule remain missing, so inference can use its explicit
    fallback. Pass required_notes=range(21) when a complete instrument is needed.
    """
    cfg = config or CalibrationConfig()
    if own_only is not True:
        raise CalibrationError("explicit own_only=True is required; duet recordings are not calibration")
    if sample_rate != SAMPLE_RATE or not 0 <= instrument_index < len(INSTRUMENTS):
        raise CalibrationError("expected 16000 Hz and an instrument index 0..2")
    if cfg.min_repetitions < 2 or cfg.min_delay_ms < 0 or cfg.max_delay_ms <= cfg.min_delay_ms:
        raise CalibrationError("invalid repeat count or render delay bounds")
    audio = np.asarray(samples, dtype=np.float32)
    if audio.ndim != 1 or audio.size == 0 or not np.isfinite(audio).all():
        raise CalibrationError("expected finite nonempty mono recording")
    if np.max(np.abs(audio)) >= .9999:
        raise CalibrationError("recording is clipped or lacks headroom")
    schedule = [item if isinstance(item, CalibrationTrial) else CalibrationTrial(**item) for item in trials]
    if not schedule:
        raise CalibrationError("no calibration trials")
    schedule.sort(key=lambda item: item.window_start_ms)
    previous_end = 0.0
    groups: dict[int, list[dict]] = {}
    source_hashes = {}
    match_length = round(cfg.match_ms * sample_rate / 1000)
    max_lag = round(cfg.max_alignment_ms * sample_rate / 1000)
    quiet_after = round(cfg.quiet_after_ms * sample_rate / 1000)
    to_sample = lambda value: round(value * sample_rate / 1000)
    for index, trial in enumerate(schedule):
        values = (trial.play_ms, trial.window_start_ms, trial.window_end_ms)
        if not all(np.isfinite(value) for value in values) or not 0 <= trial.note < NOTE_COUNT:
            raise CalibrationError(f"trial {index}: invalid note or clock")
        if (trial.window_start_ms < previous_end or trial.play_ms - trial.window_start_ms < cfg.quiet_before_ms
                or trial.window_end_ms <= trial.play_ms or to_sample(trial.window_end_ms) > len(audio)):
            raise CalibrationError(f"trial {index}: overlapping, missing quiet prelude, or truncated window")
        previous_end = trial.window_end_ms
        start = to_sample(trial.window_start_ms)
        play = to_sample(trial.play_ms)
        end = to_sample(trial.window_end_ms)
        reference = np.asarray(bank.reference_waveform(instrument_index, trial.note), dtype=np.float32)
        source_hashes[str(trial.note)] = _waveform_hash(reference)
        prelude = audio[start:play]
        noise_rms = float(np.sqrt(np.mean(np.square(prelude), dtype=np.float64)))
        noise_peak = float(np.max(np.abs(prelude)))
        if noise_rms > cfg.maximum_background_rms:
            raise CalibrationError(f"trial {index}: prelude contains sound/background")
        search_start = play + to_sample(cfg.min_delay_ms)
        search_end = min(end, play + to_sample(cfg.max_delay_ms + 30.0))
        search = np.abs(audio[search_start:search_end])
        peak = float(np.max(np.abs(audio[play:end])))
        if peak < cfg.minimum_peak or search.size < 32:
            raise CalibrationError(f"trial {index}: missing or silent rendered note")
        threshold = max(2e-5, noise_peak * 4, peak * cfg.onset_relative_threshold)
        hits = search > threshold
        # Require several positive observations, not one isolated noise spike.
        starts = np.flatnonzero(hits & (np.convolve(hits.astype(np.int16), np.ones(16, np.int16), "same") >= 3))
        if not starts.size:
            raise CalibrationError(f"trial {index}: no unambiguous acoustic start")
        onset = search_start + int(starts[0])
        delay_ms = (onset - play) * 1000.0 / sample_rate
        if not cfg.min_delay_ms <= delay_ms <= cfg.max_delay_ms:
            raise CalibrationError(f"trial {index}: acoustic onset outside render delay bounds")
        if onset - max_lag < start or onset + len(reference) + quiet_after > end:
            raise CalibrationError(f"trial {index}: incomplete reference-length note/tail window")
        tail_floor = max(2e-5, noise_rms * 6, peak * .0005)
        trailing_rms = float(np.sqrt(np.mean(np.square(audio[end - quiet_after : end]), dtype=np.float64)))
        if trailing_rms > tail_floor:
            raise CalibrationError(f"trial {index}: tail is truncated or another sound is present")
        match_audio = audio[onset - max_lag : onset + match_length + max_lag]
        _, reference_match = _best_match(match_audio, reference, max_lag, match_length)
        if reference_match < cfg.minimum_reference_correlation:
            raise CalibrationError(f"trial {index}: wrong/ambiguous note or excessive reference mismatch ({reference_match:.3f})")
        active = np.flatnonzero(np.abs(audio[onset:end]) > tail_floor)
        if not active.size:
            raise CalibrationError(f"trial {index}: empty note")
        wave_end = max(onset + len(reference), onset + int(active[-1]) + 1 + to_sample(20))
        if wave_end > end - quiet_after:
            raise CalibrationError(f"trial {index}: insufficient quiet space after the measured tail")
        groups.setdefault(trial.note, []).append({"onset": onset, "play": play, "end": wave_end,
                                                "window_end": end, "threshold": threshold,
                                                "reference_match": reference_match})
    notes = {}
    trial_diagnostics = {}
    for note, records in groups.items():
        if len(records) < cfg.min_repetitions:
            raise CalibrationError(f"note {note}: at least {cfg.min_repetitions} isolated repeats are required")
        first = records[0]
        alignment_reference = audio[first["onset"] : first["end"]]
        correlations = [1.0]
        for record in records[1:]:
            observed = audio[record["onset"] - max_lag : record["onset"] + match_length + max_lag]
            delta, similarity = _best_match(observed, alignment_reference, max_lag, match_length)
            if similarity < cfg.minimum_repeat_correlation or abs(delta) == max_lag:
                raise CalibrationError(f"note {note}: repeated waveform/phase is unstable ({similarity:.3f})")
            record["onset"] += delta
            correlations.append(similarity)
        length = max(record["end"] - record["onset"] for record in records)
        measured = []
        delays = []
        for record in records:
            if record["onset"] + length > record["window_end"] - quiet_after:
                raise CalibrationError(f"note {note}: aligned tail is truncated")
            measured.append(audio[record["onset"] : record["onset"] + length])
            delays.append((record["onset"] - record["play"]) * 1000.0 / sample_rate)
        matrix = np.stack(measured)
        energies = np.sqrt(np.mean(np.square(matrix), axis=1, dtype=np.float64))
        gain_cv = float(np.std(energies) / max(float(np.mean(energies)), 1e-12))
        delay_std = float(np.std(delays))
        if gain_cv > cfg.maximum_gain_cv:
            raise CalibrationError(f"note {note}: recorded absolute gain is unstable (CV {gain_cv:.3f})")
        if delay_std > cfg.maximum_delay_std_ms or np.ptp(delays) > cfg.maximum_delay_range_ms:
            raise CalibrationError(f"note {note}: PLAY-to-audio delay is unstable ({delay_std:.3f} ms std)")
        # Check the whole measured tail too. A consistent attack followed by a
        # different/overlapping note cannot silently enter an averaged template.
        template = np.mean(matrix, axis=0, dtype=np.float64).astype(np.float32)
        tail_similarities = matrix @ template / np.maximum(
            np.linalg.norm(matrix, axis=1) * np.linalg.norm(template), 1e-12)
        if float(np.min(tail_similarities)) < cfg.minimum_repeat_correlation:
            raise CalibrationError(f"note {note}: repeated tails contain inconsistent extra sound")
        confidence = min(min(correlations), min(record["reference_match"] for record in records))
        confidence *= max(.1, 1 - gain_cv) * max(.1, 1 - delay_std / (cfg.maximum_delay_std_ms * 2 + 1e-8))
        notes[note] = CalibrationNote(note, template, float(np.mean(delays)), float(min(1.0, confidence)),
                                      len(records), delay_std, gain_cv, max(record["threshold"] for record in records))
        trial_diagnostics[str(note)] = {"delays_ms": delays, "repeat_correlations": correlations,
                                       "reference_correlations": [record["reference_match"] for record in records]}
    annotations = [asdict(trial) for trial in schedule]
    provenance = {"sample_clock": SAMPLE_CLOCK, "own_only": True,
                  "recording_sha256": _waveform_hash(audio),
                  "annotation_sha256": hashlib.sha256(json.dumps(annotations, sort_keys=True).encode()).hexdigest(),
                  "reference_sha256": source_hashes, "config": asdict(cfg),
                  "trial_diagnostics": trial_diagnostics,
                  "onset_definition": "first noise-qualified recorded sample; waveform[0] and delay share that sample anchor",
                  "amplitude_policy": "recorded float32 scale; no peak normalization; no fitting from duet audio",
                  "confidence_definition": "quality score from offline consistency, not calibrated probability",
                  "source": metadata or {}}
    profile = SelfCalibration(instrument_index, notes, provenance)
    profile.validate(bank, required_notes=required_notes)
    return profile


def build_from_wav(wav_path: Path | str, annotations_path: Path | str, bank,
                   *, config: CalibrationConfig | None = None,
                   required_notes: Iterable[int] | None = None) -> SelfCalibration:
    from scipy.io import wavfile

    wav_path, annotations_path = Path(wav_path), Path(annotations_path)
    annotation = json.loads(annotations_path.read_text(encoding="utf-8-sig"))
    if annotation.get("sample_clock") != SAMPLE_CLOCK or annotation.get("own_only") is not True:
        raise CalibrationError("annotations must declare own_only and wav_relative_ms")
    recording_metadata = annotation.get("metadata", {})
    if not isinstance(recording_metadata, dict):
        raise CalibrationError("annotation metadata must be a JSON object")
    rate, raw = wavfile.read(wav_path)
    if np.issubdtype(raw.dtype, np.integer):
        if raw.dtype == np.uint8:
            audio = (raw.astype(np.float32) - 128) / 128
        else:
            audio = raw.astype(np.float32) / float(2 ** (np.iinfo(raw.dtype).bits - 1))
    else:
        audio = raw.astype(np.float32)
    if audio.ndim == 2:
        audio = audio.mean(axis=1, dtype=np.float32)
    return build_calibration(audio, rate, int(annotation["instrument_index"]), annotation["trials"], bank,
                             own_only=True, config=config, required_notes=required_notes,
                             metadata={"wav_file": wav_path.name, "wav_sha256": hashlib.sha256(wav_path.read_bytes()).hexdigest(),
                                       "annotations_file": annotations_path.name,
                                       "annotations_file_sha256": hashlib.sha256(annotations_path.read_bytes()).hexdigest(),
                                       # Keep capture declarations separate from hashes and
                                       # policies derived by this builder; never merge keys.
                                       "recording_metadata": recording_metadata,
                                       "channel_policy": "arithmetic mono mean, same as loopback capture"})


def main() -> int:
    from .acoustic_frontend import TemplateBank

    parser = argparse.ArgumentParser(description="Build an own-only measured reference profile offline.")
    parser.add_argument("wav", type=Path)
    parser.add_argument("annotations", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--bank", type=Path, required=True)
    parser.add_argument("--require-all-notes", action="store_true")
    args = parser.parse_args()
    profile = build_from_wav(args.wav, args.annotations, TemplateBank.load(args.bank),
                             required_notes=range(NOTE_COUNT) if args.require_all_notes else None)
    saved = profile.save(args.output)
    print(json.dumps({"profile": str(saved), "instrument": INSTRUMENTS[profile.instrument_index],
                      "notes": sorted(profile.notes), "sample_rate": profile.sample_rate}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
