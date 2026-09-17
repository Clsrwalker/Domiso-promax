#!/usr/bin/env python3
"""Behavioral and source-contract tests for the F4 unknown-song piano ensemble.

The small Python model is deliberately independent of AutoHotkey.  It defines
the safety and musical behavior that the production implementation must keep:
listen before joining, classify polyphonic harmony, play sparsely, and stop
whenever rhythm is lost. Ambiguous harmony may use one octave melody answer.
"""

from __future__ import annotations

import argparse
import math
import random
import re
from dataclasses import dataclass, field
from pathlib import Path
from statistics import median, pstdev


PITCH_CLASSES = (0, 2, 4, 5, 7, 9, 11)
CHORD_TONES: dict[str, tuple[int, int, int]] = {
    "C": (0, 4, 7),
    "Dm": (2, 5, 9),
    "Em": (4, 7, 11),
    "F": (5, 9, 0),
    "G": (7, 11, 2),
    "Am": (9, 0, 4),
    "Bdim": (11, 2, 5),
}
CHORD_ROOT_NOTE = {
    "C": 0,
    "Dm": 1,
    "Em": 2,
    "F": 3,
    "G": 4,
    "Am": 5,
    "Bdim": 6,
}
METER_TEMPLATES: dict[int, tuple[float, ...]] = {
    3: (1.00, 0.34, 0.34),
    4: (1.00, 0.31, 0.58, 0.31),
    6: (1.00, 0.24, 0.24, 0.76, 0.24, 0.24),
}


@dataclass(frozen=True)
class HarmonyGuess:
    name: str
    confidence: float
    margin: float
    scores: dict[str, float]


def rank_chords(chroma: list[float]) -> HarmonyGuess:
    """Rank diatonic triads from a polyphonic 12-bin chroma frame."""
    assert len(chroma) == 12
    energy = [max(0.0, float(value)) for value in chroma]
    total = sum(energy)
    if total <= 1e-12:
        return HarmonyGuess("", 0.0, 0.0, {})
    peak = max(energy)
    scores: dict[str, float] = {}
    for name, tones in CHORD_TONES.items():
        purity = sum(energy[pc] for pc in tones) / total
        coverage = sum(min(1.0, energy[pc] / peak) for pc in tones) / 3.0
        scores[name] = 0.72 * purity + 0.28 * coverage
    ordered = sorted(scores, key=scores.get, reverse=True)
    best, runner_up = ordered[:2]
    return HarmonyGuess(
        best,
        scores[best],
        scores[best] - scores[runner_up],
        scores,
    )


@dataclass(frozen=True)
class MeterGuess:
    meter: int
    pulse_ms: float
    phase: int
    confidence: float
    provisional: bool = False


def infer_meter(onsets_ms: list[float], strengths: list[float]) -> MeterGuess:
    """Infer 3/4, 4/4, or compound 6/8 from an accented pulse sequence."""
    assert len(onsets_ms) == len(strengths)
    assert len(onsets_ms) >= 12
    gaps = [right - left for left, right in zip(onsets_ms, onsets_ms[1:])]
    pulse_ms = median(gap for gap in gaps if gap > 0)
    peak = max(strengths)
    normalized = [max(0.0, value) / peak for value in strengths]
    best: tuple[float, int, int] | None = None
    for meter, template in METER_TEMPLATES.items():
        for phase in range(meter):
            squared_error = 0.0
            for index, strength in enumerate(normalized):
                expected = template[(index - phase) % meter]
                squared_error += (strength - expected) ** 2
            mse = squared_error / len(normalized)
            if best is None or mse < best[0]:
                best = (mse, meter, phase)
    assert best is not None
    mse, meter, phase = best
    return MeterGuess(meter, pulse_ms, phase, max(0.0, 1.0 - 1.8 * mse))


def infer_meter_with_provisional(
    onsets_ms: list[float], strengths: list[float]
) -> MeterGuess:
    """Mirror the safe meter fallback for a stable pulse without accents."""
    assert len(onsets_ms) == len(strengths)
    assert len(onsets_ms) >= 8
    pulse_ms = median(
        right - left for left, right in zip(onsets_ms, onsets_ms[1:])
        if right > left
    )
    peak = max(strengths)
    normalized = [max(0.0, value) / peak for value in strengths]
    if pstdev(normalized) < 0.105:
        return MeterGuess(4, pulse_ms, 0, 0.54, provisional=True)
    return infer_meter(onsets_ms, strengths)


@dataclass
class RollingHarmonyMemory:
    """Reference for one-note-at-a-time harmony with neutral quiet frames."""

    window_ms: float = 1700.0
    memory: list[float] = field(default_factory=lambda: [0.0] * 12)
    last_ms: float | None = None

    def observe(
        self, now_ms: float, pitch_class: int | None, evidence: float
    ) -> HarmonyGuess:
        delta_ms = 80.0 if self.last_ms is None else min(
            500.0, max(8.0, now_ms - self.last_ms)
        )
        decay = math.exp(-delta_ms / self.window_ms)
        self.memory = [value * decay for value in self.memory]
        if pitch_class is not None and evidence >= 0.12:
            weight = min(2.0, max(0.18, delta_ms / 80.0)) * min(
                1.0, max(0.12, evidence)
            )
            self.memory[pitch_class] = min(
                4.0, self.memory[pitch_class] + weight
            )
        self.last_ms = now_ms
        return rank_chords(self.memory)


def adaptive_beat_timeout_ms(
    beat_ms: float, meter: int, base_timeout_ms: float = 2200.0
) -> float:
    """Keep a learned beat through a sparse but valid whole-bar onset gap."""
    meter_beats = meter if meter > 0 else 4
    return max(base_timeout_ms, min(6500.0, beat_ms * meter_beats * 1.35))


def weighted_phase_error(
    errors_beats: list[float], weights: list[float]
) -> float:
    """Report weighted inlier error without dividing by alignment twice."""
    assert len(errors_beats) == len(weights) and errors_beats
    matched_weight = sum(weights)
    return sum(
        error * weight for error, weight in zip(errors_beats, weights)
    ) / max(0.001, matched_weight)


@dataclass
class BeatLockModel:
    """Reference for strict/provisional beat acquisition and lock hysteresis."""

    strict_confidence: float = 0.66
    provisional_confidence: float = 0.45
    max_phase_error: float = 0.16
    provisional_phase_error: float = 0.14
    strict_wins: int = 2
    provisional_wins: int = 8
    min_provisional_beat_ms: float = 330.0
    tempo_match_ratio: float = 0.06
    candidate_ms: float | None = None
    candidate_wins: int = 0
    locked: bool = False
    confirmed_ms: float | None = None
    confirmed_confidence: float = 0.0
    confirmed_phase_error: float = 1.0
    bad_observations: int = 0
    provisional: bool = False
    meter_locked: bool = False
    switches: int = 0

    def observe(
        self, beat_ms: float, confidence: float, phase_error: float
    ) -> bool:
        same_candidate = (
            self.candidate_ms is not None
            and abs(beat_ms - self.candidate_ms) / self.candidate_ms
            <= self.tempo_match_ratio
            and phase_error <= self.max_phase_error
        )
        if same_candidate:
            self.candidate_wins += 1
        else:
            self.candidate_ms = beat_ms
            self.candidate_wins = 1

        strict = (
            self.candidate_wins >= self.strict_wins
            and confidence >= self.strict_confidence
            and phase_error <= self.max_phase_error
        )
        provisional = (
            self.candidate_wins >= self.provisional_wins
            and confidence >= self.provisional_confidence
            and phase_error <= self.provisional_phase_error
            and beat_ms >= self.min_provisional_beat_ms
        )
        # A 250 ms candidate heard after a confirmed 500 ms clock is normally a
        # melody subdivision, not evidence that the accompaniment doubled to
        # 240 BPM.  A strict, high-confidence short beat can still acquire from
        # scratch; the protection applies only to replacement of a slower lock.
        subdivision_of_confirmed = (
            self.locked
            and self.confirmed_ms is not None
            and beat_ms < self.min_provisional_beat_ms
            and abs(beat_ms * 2.0 - self.confirmed_ms) / self.confirmed_ms
            <= self.tempo_match_ratio
        )
        if (strict or provisional) and not subdivision_of_confirmed:
            switching = (
                self.locked
                and self.confirmed_ms is not None
                and abs(beat_ms - self.confirmed_ms) / self.confirmed_ms
                > self.tempo_match_ratio
            )
            self.locked = True
            self.confirmed_ms = beat_ms
            self.confirmed_confidence = confidence
            self.confirmed_phase_error = phase_error
            self.bad_observations = 0
            self.provisional = provisional and not strict
            if switching:
                self.switches += 1
                self.meter_locked = False
        elif self.locked:
            self.bad_observations += 1
            # Observation noise does not revoke a confirmed clock.  The live
            # engine expires it only when its recency timeout is exceeded.
        return self.locked


@dataclass
class MeterLockModel:
    """A single competing meter observation cannot overwrite a confirmed grid."""

    meter: int = 4
    phase: int = 0
    confidence: float = 0.82
    locked: bool = True
    candidate: tuple[int, int] | None = None
    candidate_wins: int = 0
    replacement_wins: int = 3

    def observe(self, meter: int, phase: int, confidence: float) -> None:
        proposal = (meter, phase)
        if proposal == (self.meter, self.phase):
            self.candidate = proposal
            self.candidate_wins = self.replacement_wins
            self.confidence = confidence
            return
        if proposal == self.candidate:
            self.candidate_wins += 1
        else:
            self.candidate = proposal
            self.candidate_wins = 1
        if self.candidate_wins >= self.replacement_wins:
            self.meter = meter
            self.phase = phase
            self.confidence = confidence


@dataclass
class RetryableSlot:
    """A pre-grid context rest may retry, but an emit/at-grid rest commits."""

    committed: set[str] = field(default_factory=set)

    def plan(
        self, token: str, now_ms: float, due_ms: float, suppress: bool
    ) -> tuple[bool, str]:
        if token in self.committed:
            return False, "duplicate_slot"
        if suppress:
            if now_ms >= due_ms - 4.0:
                self.committed.add(token)
            return False, "context_suppressed"
        self.committed.add(token)
        return True, "emit"


def musical_slot_token(bar: int, phase: int, slot_role: str) -> str:
    """A slot identity follows musical role, never chord or chosen register."""
    return f"{bar}|{phase}|{slot_role}"


@dataclass(frozen=True)
class CueDecision:
    emit: bool
    slot_role: str
    action: str
    notes: tuple[int, ...]
    reason: str = ""


def upper_chord_tone(chord: str) -> int:
    """Return one chord tone above the seven-key bass register."""
    root = CHORD_ROOT_NOTE[chord]
    return root + 14


def slot_role_for_phase(
    *, phase: int, meter: int, join_cue_pending: bool,
    expanded: bool = False,
) -> str:
    """The pending join cue takes the next grid beat, independent of phase."""
    assert 0 <= phase < meter
    if join_cue_pending:
        return "join"
    if phase == 0:
        return "bass"
    if expanded and (
        (meter == 4 and phase == 2) or (meter == 6 and phase == 3)
    ):
        return "support"
    return "rest"


def plan_cue_slot(
    *, chord: str, slot_role: str, low_activity: float = 0.0,
    opponent_bass_active: bool = False,
) -> CueDecision:
    """Model the confirmed-chord cue and low-register substitution."""
    assert chord in CHORD_TONES
    assert slot_role in {"join", "bass", "support"}
    low_register_busy = opponent_bass_active or low_activity >= 0.56
    if slot_role == "join" or (slot_role == "bass" and low_register_busy):
        return CueDecision(True, slot_role, "upper", (upper_chord_tone(chord),))
    if slot_role == "bass":
        return CueDecision(
            True, slot_role, "bass", (CHORD_ROOT_NOTE[chord],)
        )
    return CueDecision(True, slot_role, "support", (upper_chord_tone(chord),))


def confirmed_harmony_can_emit(
    *, valid: bool, locked: bool, chord: str, displayed_confidence: float,
    displayed_margin: float,
) -> bool:
    """Confirmed harmony is the trust latch; diagnostics are not a second gate."""
    del displayed_confidence, displayed_margin
    return valid and locked and chord in CHORD_TONES


@dataclass
class FocusResetModel:
    """Release immediately on focus loss, but debounce destructive re-locking."""

    grace_ms: float = 250.0
    lost_since_ms: float | None = None
    reset_committed: bool = False
    resets: int = 0
    output_clears: int = 0

    def observe(self, now_ms: float, focused: bool) -> None:
        if focused:
            self.lost_since_ms = None
            self.reset_committed = False
            return
        self.output_clears += 1
        if self.lost_since_ms is None:
            self.lost_since_ms = now_ms
        if (
            not self.reset_committed
            and now_ms - self.lost_since_ms >= self.grace_ms
        ):
            self.resets += 1
            self.reset_committed = True


@dataclass
class ConfirmedHarmonyClock:
    """Only the confirmed chord, or a newly confirmed chord, refreshes TTL."""

    confirmed: str
    last_confirmed_ms: float
    required_wins: int = 2
    candidate: str = ""
    candidate_wins: int = 0

    def observe(self, now_ms: float, chord: str) -> bool:
        if chord == self.confirmed:
            self.candidate = chord
            self.candidate_wins = self.required_wins
            self.last_confirmed_ms = now_ms
            return True
        if chord == self.candidate:
            self.candidate_wins += 1
        else:
            self.candidate = chord
            self.candidate_wins = 1
        if self.candidate_wins < self.required_wins:
            return False
        self.confirmed = chord
        self.last_confirmed_ms = now_ms
        return True

    def expired(self, now_ms: float, timeout_ms: float) -> bool:
        return now_ms - self.last_confirmed_ms > timeout_ms


@dataclass
class SilentCaptureModel:
    """Reference for WASAPI AUDCLNT_BUFFERFLAGS_SILENT handling."""

    sample_rate: int = 48_000
    samples: list[float] = field(default_factory=lambda: [1.0] * 1152)
    evidence_ema: float = 0.8
    last_audio_ms: float | None = 1000.0

    def process_silent_packet(self, frame_count: int) -> None:
        frame_step = max(1, round(self.sample_rate / 12_000.0))
        zero_count = math.ceil(frame_count / frame_step)
        self.samples.extend([0.0] * zero_count)
        self.samples = self.samples[-1152:]
        self.evidence_ema *= 0.94


def no_audio_input_due(
    now_ms: float, start_ms: float, last_audio_ms: float | None
) -> bool:
    return (
        start_ms > 0
        and now_ms - start_ms > 5000.0
        and (last_audio_ms is None or now_ms - last_audio_ms > 5000.0)
    )


def capture_packet_start_ms(
    *, qpc_position: int, flags: int, frame_count: int,
    sample_rate: int, capture_now_ms: float
) -> float:
    packet_duration_ms = frame_count * 1000.0 / max(1, sample_rate)
    if qpc_position > 0 and not (flags & 0x4):
        raw_start_ms = qpc_position / 10_000.0
        raw_end_ms = raw_start_ms + packet_duration_ms
        if (
            raw_end_ms <= capture_now_ms + 5.0
            and raw_start_ms >= capture_now_ms - 5000.0
        ):
            return raw_start_ms
    return capture_now_ms - packet_duration_ms


def audio_signal_present(*, energy: float, peak: float) -> bool:
    return peak > 0.00001 or energy > 0.00001


def layered_audio_diagnostic(
    *, now_ms: float, start_ms: float,
    last_packet_ms: float | None, last_signal_ms: float | None,
    last_analyzable_ms: float | None,
) -> str | None:
    if start_ms <= 0 or now_ms - start_ms <= 5000.0:
        return None
    if last_packet_ms is None or now_ms - last_packet_ms > 5000.0:
        return "no capture packets"
    if last_signal_ms is None or now_ms - last_signal_ms > 5000.0:
        return "selected endpoint is silent"
    if last_analyzable_ms is None or now_ms - last_analyzable_ms > 5000.0:
        return "audio too quiet"
    return None


def output_probe_allowed(
    *, ensemble_active: bool, score_playing: bool,
    score_paused: bool, midi_playing: bool
) -> bool:
    return not (
        ensemble_active or score_playing or score_paused or midi_playing
    )


def synthetic_meter(
    meter: int, *, bars: int = 6, seed: int = 321
) -> tuple[list[float], list[float]]:
    """Generate an accented, slightly imperfect unknown-song pulse sequence."""
    rng = random.Random(seed + meter)
    pulse_ms = 250.0 if meter == 6 else 500.0
    template = METER_TEMPLATES[meter]
    onsets: list[float] = []
    strengths: list[float] = []
    for index in range(meter * bars):
        onsets.append(index * pulse_ms + rng.uniform(-3.0, 3.0))
        strengths.append(max(0.05, template[index % meter] + rng.uniform(-0.035, 0.035)))
    return onsets, strengths


@dataclass(frozen=True)
class BarFrame:
    bar: int
    meter: int
    chord: str
    beat_confidence: float = 0.86
    phase_error_beats: float = 0.04
    meter_confidence: float = 0.78
    chord_confidence: float = 0.82
    chord_margin: float = 0.24
    source_has_bass: bool = False
    melody_busy: bool = False


@dataclass(frozen=True)
class PlannedEvent:
    bar: int
    pulse: int
    notes: tuple[int, ...]
    chord: str
    reason: str


@dataclass
class SafeLiveEnsemble:
    """Reference state machine for a conservative unknown-song bass partner."""

    min_listen_bars: int = 1
    min_beat_confidence: float = 0.66
    max_phase_error_beats: float = 0.16
    min_meter_confidence: float = 0.50
    min_chord_confidence: float = 0.60
    min_chord_margin: float = 0.10
    state: str = "idle"
    trusted_bars: int = 0
    candidate_chord: str = ""
    candidate_count: int = 0
    active_chord: str = ""
    active_chord_bars: int = 0
    pending: list[PlannedEvent] = field(default_factory=list)
    emitted: list[PlannedEvent] = field(default_factory=list)

    def start(self) -> None:
        self.state = "listening"
        self.trusted_bars = 0
        self.candidate_chord = ""
        self.candidate_count = 0
        self.active_chord = ""
        self.active_chord_bars = 0
        self.pending.clear()

    def stop(self) -> None:
        self.start()
        self.state = "idle"

    def _reliable(self, frame: BarFrame) -> bool:
        return (
            frame.meter in METER_TEMPLATES
            and frame.beat_confidence >= self.min_beat_confidence
            and frame.phase_error_beats <= self.max_phase_error_beats
            and frame.meter_confidence >= self.min_meter_confidence
            and frame.chord in CHORD_TONES
            and frame.chord_confidence >= self.min_chord_confidence
            and frame.chord_margin >= self.min_chord_margin
        )

    def _silence_and_reset(self) -> None:
        self.state = "recovering"
        self.trusted_bars = 0
        self.candidate_chord = ""
        self.candidate_count = 0
        self.active_chord = ""
        self.active_chord_bars = 0
        self.pending.clear()

    @staticmethod
    def _notes(chord: str, add_fifth: bool = False) -> tuple[int, ...]:
        root = CHORD_ROOT_NOTE[chord]
        if not add_fifth:
            return (root,)
        fifth_pc = CHORD_TONES[chord][2]
        fifth = next(
            index for index in range(root + 1, 21)
            if PITCH_CLASSES[index % 7] == fifth_pc
        )
        return (root, fifth)

    @staticmethod
    def _mid_pulse(meter: int) -> int:
        return 3 if meter == 6 else 2

    def process_bar(self, frame: BarFrame) -> list[PlannedEvent]:
        """Plan one bar. No queued event survives a confidence failure."""
        self.pending.clear()
        if self.state == "idle":
            return []
        if not self._reliable(frame):
            self._silence_and_reset()
            return []

        if self.state == "recovering":
            self.state = "listening"
        self.trusted_bars += 1

        if frame.chord == self.candidate_chord:
            self.candidate_count += 1
        else:
            self.candidate_chord = frame.chord
            self.candidate_count = 1

        tentative_change = bool(
            self.active_chord and frame.chord != self.active_chord
        )
        chord_promoted = False
        if self.candidate_count >= 2 and frame.chord != self.active_chord:
            chord_promoted = True
            self.active_chord = frame.chord
            self.active_chord_bars = 1
        elif frame.chord == self.active_chord:
            self.active_chord_bars += 1

        if self.trusted_bars < self.min_listen_bars:
            self.state = "listening"
            return []
        if not self.active_chord:
            self.state = "beat_locked"
            return []
        if self.trusted_bars == self.min_listen_bars:
            self.state = "harmony_locked"
            return []
        if tentative_change and not chord_promoted:
            self.state = "harmony_locked"
            return []

        expanded = self.active_chord_bars >= 4
        self.state = "joining"
        if frame.source_has_bass:
            return []

        first_pulse = self._mid_pulse(frame.meter) if chord_promoted else 0
        first = PlannedEvent(
            frame.bar,
            first_pulse,
            self._notes(self.active_chord),
            self.active_chord,
            "confirmed-change" if chord_promoted else "downbeat-root",
        )
        self.pending.append(first)

        if (
            expanded
            and not frame.melody_busy
            and not chord_promoted
        ):
            self.pending.append(
                PlannedEvent(
                    frame.bar,
                    self._mid_pulse(frame.meter),
                    self._notes(self.active_chord, add_fifth=True),
                    self.active_chord,
                    "stable-support",
                )
            )

        planned = list(self.pending)
        self.emitted.extend(planned)
        self.pending.clear()
        return planned


def test_meter_sequences() -> None:
    for meter in (4, 3, 6):
        onsets, strengths = synthetic_meter(meter)
        guess = infer_meter(onsets, strengths)
        assert guess.meter == meter, (meter, guess)
        assert guess.confidence >= 0.90, guess
        expected_pulse = 250.0 if meter == 6 else 500.0
        assert math.isclose(guess.pulse_ms, expected_pulse, abs_tol=6.0), guess


def test_monophonic_arpeggio_with_quiet_frames() -> None:
    memory = RollingHarmonyMemory()
    now_ms = 1000.0
    guess: HarmonyGuess | None = None
    # Real game melodies expose one pitch at a time.  Every attack is followed
    # by an 80 ms frame with no usable spectral evidence.
    for pitch_class in (0, 4, 7, 0, 4, 7):
        guess = memory.observe(now_ms, pitch_class, 1.0)
        now_ms += 80.0
        guess = memory.observe(now_ms, None, 0.0)
        now_ms += 80.0

    assert guess is not None
    assert guess.name == "C", guess
    assert guess.confidence >= 0.80, guess
    assert guess.margin >= 0.10, guess

    # A short musical gap decays memory but must not manufacture a loss event.
    for _ in range(8):
        guess = memory.observe(now_ms, None, 0.0)
        now_ms += 80.0
    assert guess.name == "C", guess
    assert guess.margin >= 0.10, guess


def test_equal_strength_four_beat_provisional_meter() -> None:
    onsets = [index * 500.0 for index in range(20)]
    strengths = [1.0] * len(onsets)
    template_only = infer_meter(onsets, strengths)
    assert template_only.confidence < 0.50, template_only

    guess = infer_meter_with_provisional(onsets, strengths)
    assert guess.provisional, guess
    assert guess.meter == 4 and guess.phase == 0, guess
    assert guess.confidence >= 0.50, guess
    assert math.isclose(guess.pulse_ms, 500.0), guess


def test_sparse_onsets_keep_adaptive_beat_lock() -> None:
    timeout_ms = adaptive_beat_timeout_ms(500.0, 4)
    assert math.isclose(timeout_ms, 2700.0), timeout_ms
    sparse_onsets = [index * 2000.0 for index in range(7)]
    assert all(
        right - left < timeout_ms
        for left, right in zip(sparse_onsets, sparse_onsets[1:])
    ), (sparse_onsets, timeout_ms)
    assert timeout_ms < adaptive_beat_timeout_ms(1000.0, 4)


def test_field_provisional_beat_lock_and_strict_path() -> None:
    # Values copied from the v4.0.2 field trace.  Long-lived, low-coverage
    # candidates are useful rhythm evidence, but two observations are not.
    short = BeatLockModel()
    for _ in range(2):
        assert not short.observe(500.0, 0.487, 0.114)

    first_trace = BeatLockModel()
    for observation in range(1, 13):
        locked = first_trace.observe(500.0, 0.487, 0.114)
        assert locked is (observation >= 8), observation
    assert first_trace.candidate_wins == 12
    assert first_trace.provisional

    second_trace = BeatLockModel()
    for observation in range(1, 44):
        locked = second_trace.observe(500.0, 0.483, 0.103)
        assert locked is (observation >= 8), observation
    assert second_trace.candidate_wins == 43
    assert second_trace.provisional

    strict = BeatLockModel()
    assert not strict.observe(500.0, 0.66, 0.16)
    assert strict.observe(529.5, 0.66, 0.16)
    assert strict.candidate_wins == 2, "a 5.9% tempo change did not match"
    assert not strict.provisional

    outside_six_percent = BeatLockModel()
    assert not outside_six_percent.observe(500.0, 0.90, 0.03)
    assert not outside_six_percent.observe(530.5, 0.90, 0.03)
    assert outside_six_percent.candidate_wins == 1


def test_locked_beat_and_meter_ignore_transient_outliers() -> None:
    beat = BeatLockModel()
    assert not beat.observe(500.0, 0.92, 0.03)
    assert beat.observe(500.0, 0.91, 0.04)
    confirmed = (
        beat.confirmed_ms,
        beat.confirmed_confidence,
        beat.confirmed_phase_error,
    )
    assert beat.observe(690.0, 0.47, 0.24)
    assert beat.observe(360.0, 0.46, 0.22)
    assert beat.locked
    assert (
        beat.confirmed_ms,
        beat.confirmed_confidence,
        beat.confirmed_phase_error,
    ) == confirmed, "transient candidates overwrote the confirmed beat"

    meter = MeterLockModel()
    meter.observe(3, 1, 0.91)
    assert meter.locked
    assert (meter.meter, meter.phase, meter.confidence) == (4, 0, 0.82)


def test_confirmed_beat_rejects_half_period_subdivision() -> None:
    beat = BeatLockModel()
    assert not beat.observe(500.0, 0.92, 0.03)
    assert beat.observe(500.0, 0.91, 0.03)
    beat.meter_locked = True

    for _ in range(12):
        assert beat.observe(250.0, 0.94, 0.02)
    assert beat.confirmed_ms == 500.0
    assert beat.meter_locked, "a 240 BPM subdivision cleared the 120 BPM meter"
    assert beat.switches == 0


def test_short_provisional_beat_needs_strict_evidence() -> None:
    provisional = BeatLockModel()
    for _ in range(16):
        assert not provisional.observe(250.0, 0.49, 0.08)
    assert not provisional.locked

    strict = BeatLockModel()
    assert not strict.observe(250.0, 0.91, 0.03)
    assert strict.observe(250.0, 0.90, 0.03)
    assert strict.locked and strict.confirmed_ms == 250.0
    assert not strict.provisional


def test_phase_error_uses_matched_weight_denominator() -> None:
    errors = [0.09] * 8
    weights = [1.0] * 8
    corrected = weighted_phase_error(errors, weights)
    legacy_aligned_weight = sum(
        weight * (1.0 - error / 0.20)
        for error, weight in zip(errors, weights)
    )
    legacy = sum(
        error * weight for error, weight in zip(errors, weights)
    ) / legacy_aligned_weight
    assert math.isclose(corrected, 0.09, abs_tol=1e-12)
    assert math.isclose(legacy, 0.1636363636363636)
    assert corrected <= 0.16 < legacy


def test_suppressed_slot_retries_before_due() -> None:
    slots = RetryableSlot()
    token = musical_slot_token(12, 0, "bass")
    first = slots.plan(token, now_ms=950.0, due_ms=1000.0, suppress=True)
    assert first == (False, "context_suppressed")
    assert token not in slots.committed

    retry = slots.plan(token, now_ms=980.0, due_ms=1000.0, suppress=False)
    assert retry == (True, "emit")
    assert slots.plan(token, 984.0, 1000.0, False) == (
        False,
        "duplicate_slot",
    )

    # At the grid boundary a deliberate collision rest is final; it cannot
    # turn into a late note if the context changes afterward.
    final_rest = musical_slot_token(13, 0, "bass")
    assert slots.plan(final_rest, 996.0, 1000.0, True) == (
        False,
        "context_suppressed",
    )
    assert slots.plan(final_rest, 999.0, 1000.0, False) == (
        False,
        "duplicate_slot",
    )


def test_chord_change_cannot_duplicate_same_musical_slot() -> None:
    slots = RetryableSlot()
    c_token = musical_slot_token(24, 0, "bass")
    first = slots.plan(c_token, now_ms=950.0, due_ms=1000.0, suppress=False)
    assert first == (True, "emit")

    # Harmony changes from C to F while the already queued downbeat is pending.
    # The chord belongs to the plan payload, never to slot identity.
    f_token = musical_slot_token(24, 0, "bass")
    assert c_token == f_token
    assert "C" not in c_token and "F" not in f_token
    assert slots.plan(f_token, 975.0, 1000.0, False) == (
        False,
        "duplicate_slot",
    )
    assert len(slots.committed) == 1


def test_join_cue_can_emit_on_any_next_beat() -> None:
    for phase in range(4):
        slot_role = slot_role_for_phase(
            phase=phase, meter=4, join_cue_pending=True
        )
        decision = plan_cue_slot(chord="C", slot_role=slot_role)
        token = musical_slot_token(30, phase, decision.slot_role)
        assert decision.emit and decision.slot_role == "join"
        assert len(decision.notes) == 1
        assert PITCH_CLASSES[decision.notes[0] % 7] in CHORD_TONES["C"]
        assert token == f"30|{phase}|join"


def test_busy_low_register_substitutes_upper_chord_tone() -> None:
    decision = plan_cue_slot(
        chord="C",
        slot_role="bass",
        low_activity=0.626,
        opponent_bass_active=True,
    )
    assert decision.emit
    assert decision.action == "upper"
    assert decision.reason != "peer_bass_busy"
    assert len(decision.notes) == 1 and decision.notes[0] > 6
    assert PITCH_CLASSES[decision.notes[0] % 7] in CHORD_TONES["C"]

    # Register selection is payload, not slot identity.  A context update from
    # upper back to bass cannot enqueue the same downbeat twice.
    upper_token = musical_slot_token(31, 0, decision.slot_role)
    bass_decision = plan_cue_slot(chord="C", slot_role="bass")
    bass_token = musical_slot_token(31, 0, bass_decision.slot_role)
    assert upper_token == bass_token == "31|0|bass"
    slots = RetryableSlot()
    assert slots.plan(upper_token, 950.0, 1000.0, False) == (True, "emit")
    assert slots.plan(bass_token, 960.0, 1000.0, False) == (
        False,
        "duplicate_slot",
    )


def test_unconfirmed_chord_changes_do_not_refresh_ttl() -> None:
    clock = ConfirmedHarmonyClock("C", last_confirmed_ms=1000.0)
    for now_ms, candidate in zip(
        (1400.0, 1800.0, 2200.0, 2600.0, 3000.0, 3400.0),
        ("F", "G", "Am", "F", "G", "Am"),
    ):
        assert not clock.observe(now_ms, candidate)
        assert clock.confirmed == "C"
        assert clock.last_confirmed_ms == 1000.0
    assert clock.expired(4201.0, timeout_ms=3200.0)

    # Conversely, the actually confirmed chord remains allowed to refresh TTL.
    assert clock.observe(4300.0, "C")
    assert clock.last_confirmed_ms == 4300.0


def test_confirmed_harmony_ignores_diagnostic_rounding_dip() -> None:
    assert confirmed_harmony_can_emit(
        valid=True,
        locked=True,
        chord="C",
        displayed_confidence=0.599,
        displayed_margin=0.099,
    )
    assert not confirmed_harmony_can_emit(
        valid=True,
        locked=False,
        chord="C",
        displayed_confidence=0.99,
        displayed_margin=0.80,
    )


def test_silent_wasapi_packets_age_out_old_audio() -> None:
    capture = SilentCaptureModel()
    for _ in range(10):
        capture.process_silent_packet(frame_count=480)
    assert len(capture.samples) == 1152
    assert not any(capture.samples), "silent packets left stale pitched samples"
    assert capture.evidence_ema < 0.8
    assert capture.last_audio_ms == 1000.0
    assert no_audio_input_due(
        now_ms=6201.0,
        start_ms=100.0,
        last_audio_ms=capture.last_audio_ms,
    )


def test_recent_audio_suppresses_no_input_diagnostic() -> None:
    now_ms = 12_000.0
    start_ms = 1000.0
    assert not no_audio_input_due(
        now_ms=now_ms,
        start_ms=start_ms,
        last_audio_ms=now_ms - 80.0,
    )
    assert no_audio_input_due(
        now_ms=now_ms,
        start_ms=start_ms,
        last_audio_ms=now_ms - 5001.0,
    )


def test_layered_audio_presence_and_timestamp_fallback() -> None:
    assert capture_packet_start_ms(
        qpc_position=12_345_000,
        flags=0,
        frame_count=480,
        sample_rate=48_000,
        capture_now_ms=2000.0,
    ) == 1234.5
    assert capture_packet_start_ms(
        qpc_position=1000,
        flags=0x4,
        frame_count=480,
        sample_rate=48_000,
        capture_now_ms=2000.0,
    ) == 1990.0
    assert capture_packet_start_ms(
        qpc_position=22_200_000,
        flags=0,
        frame_count=480,
        sample_rate=48_000,
        capture_now_ms=2000.0,
    ) == 1990.0
    assert audio_signal_present(energy=0.0014512, peak=0.0019)
    assert not audio_signal_present(energy=0.0, peak=0.0)

    common = {"now_ms": 12_000.0, "start_ms": 1000.0}
    assert layered_audio_diagnostic(
        **common,
        last_packet_ms=11_990.0,
        last_signal_ms=11_980.0,
        last_analyzable_ms=11_970.0,
    ) is None
    assert layered_audio_diagnostic(
        **common,
        last_packet_ms=6999.0,
        last_signal_ms=11_980.0,
        last_analyzable_ms=11_970.0,
    ) == "no capture packets"
    assert layered_audio_diagnostic(
        **common,
        last_packet_ms=11_990.0,
        last_signal_ms=6999.0,
        last_analyzable_ms=11_970.0,
    ) == "selected endpoint is silent"
    assert layered_audio_diagnostic(
        **common,
        last_packet_ms=11_990.0,
        last_signal_ms=11_980.0,
        last_analyzable_ms=6999.0,
    ) == "audio too quiet"


def test_shift_f4_probe_blocks_playback_modes() -> None:
    assert output_probe_allowed(
        ensemble_active=False,
        score_playing=False,
        score_paused=False,
        midi_playing=False,
    )
    for blocked_flag in (
        "ensemble_active",
        "score_playing",
        "score_paused",
        "midi_playing",
    ):
        flags = {
            "ensemble_active": False,
            "score_playing": False,
            "score_paused": False,
            "midi_playing": False,
        }
        flags[blocked_flag] = True
        assert not output_probe_allowed(**flags), blocked_flag


def test_focus_loss_requires_250ms_before_state_reset() -> None:
    focus = FocusResetModel()
    focus.observe(0.0, True)
    focus.observe(8.0, False)
    focus.observe(16.0, True)
    assert focus.output_clears == 1
    assert focus.resets == 0, "one 8 ms WinActive false destroyed live locks"

    focus.observe(1000.0, False)
    focus.observe(1249.0, False)
    assert focus.resets == 0
    focus.observe(1250.0, False)
    assert focus.resets == 1
    focus.observe(1600.0, False)
    focus.observe(1700.0, True)
    assert focus.resets == 1, "sustained focus loss reset more than once"


def test_polyphonic_chord_candidates() -> None:
    rng = random.Random(3217)
    for expected, tones in CHORD_TONES.items():
        chroma = [rng.uniform(0.006, 0.025) for _ in range(12)]
        for energy, pc in zip((0.84, 1.00, 0.76), tones):
            chroma[pc] += energy
        guess = rank_chords(chroma)
        assert guess.name == expected, (expected, guess)
        assert guess.confidence >= 0.80, (expected, guess)
        assert guess.margin >= 0.18, (expected, guess)

    ambiguous = [0.0] * 12
    for pc in PITCH_CLASSES:
        ambiguous[pc] = 1.0
    guess = rank_chords(ambiguous)
    assert guess.confidence < 0.68 or guess.margin < 0.18, guess


def test_listen_then_sparse_density() -> None:
    for meter in (4, 3, 6):
        engine = SafeLiveEnsemble()
        engine.start()
        trace = [
            engine.process_bar(BarFrame(bar, meter, "C"))
            for bar in range(8)
        ]
        assert trace[0] == [], trace
        assert trace[1], f"{meter}: did not join after the listen window"
        for bar, events in enumerate(trace):
            max_onsets = 0 if bar < 1 else (2 if bar >= 4 else 1)
            assert len(events) <= max_onsets, (meter, bar, events)
            assert len({event.pulse for event in events}) == len(events)
            assert all(len(event.notes) <= 2 for event in events)
            assert all(0 <= event.pulse < meter for event in events)
            for event in events:
                assert all(
                    PITCH_CLASSES[note % 7] in CHORD_TONES[event.chord]
                    for note in event.notes
                ), event


def test_new_chord_is_not_chased_late() -> None:
    engine = SafeLiveEnsemble()
    engine.start()
    for bar in range(6):
        engine.process_bar(BarFrame(bar, 4, "C"))
    first_unknown = engine.process_bar(BarFrame(6, 4, "F"))
    confirmed = engine.process_bar(BarFrame(7, 4, "F"))
    assert first_unknown == [], first_unknown
    assert len(confirmed) == 1, confirmed
    assert confirmed[0].pulse == 2, confirmed
    assert confirmed[0].chord == "F"


def test_loss_is_silent_and_requires_reacquisition() -> None:
    engine = SafeLiveEnsemble()
    engine.start()
    for bar in range(6):
        engine.process_bar(BarFrame(bar, 4, "Am"))
    engine.pending.append(PlannedEvent(99, 0, (5,), "Am", "stale"))
    lost = engine.process_bar(
        BarFrame(
            6,
            4,
            "Am",
            beat_confidence=0.62,
            phase_error_beats=0.18,
        )
    )
    assert lost == []
    assert engine.state == "recovering"
    assert engine.pending == []

    weak_harmony = engine.process_bar(
        BarFrame(7, 4, "Am", chord_confidence=0.58, chord_margin=0.08)
    )
    assert weak_harmony == []
    assert engine.state == "recovering"

    first = engine.process_bar(BarFrame(8, 4, "Am"))
    second = engine.process_bar(BarFrame(9, 4, "Am"))
    assert first == []
    assert second, "output resumed without completing reacquisition"


def test_existing_bass_and_busy_melody_reduce_density() -> None:
    bass_engine = SafeLiveEnsemble()
    busy_engine = SafeLiveEnsemble()
    bass_engine.start()
    busy_engine.start()
    for bar in range(7):
        bass_events = bass_engine.process_bar(
            BarFrame(bar, 6, "G", source_has_bass=bar >= 2)
        )
        busy_events = busy_engine.process_bar(
            BarFrame(bar, 6, "G", melody_busy=bar >= 2)
        )
        if bar >= 2:
            assert bass_events == [], bass_events
            assert len(busy_events) <= 1, busy_events


def test_state_machine_contract() -> None:
    engine = SafeLiveEnsemble()
    assert engine.state == "idle"
    assert engine.process_bar(BarFrame(0, 4, "C")) == []
    engine.start()
    assert engine.state == "listening"
    assert engine.process_bar(BarFrame(0, 4, "C")) == []
    assert engine.state == "beat_locked"
    assert engine.process_bar(BarFrame(1, 4, "C"))
    assert engine.state == "joining"
    assert engine.process_bar(
        BarFrame(2, 4, "C", beat_confidence=0.62)
    ) == []
    assert engine.state == "recovering"
    engine.stop()
    assert engine.state == "idle"
    assert engine.pending == []

    beat_only = SafeLiveEnsemble()
    beat_only.start()
    beat_only.process_bar(BarFrame(0, 3, "C"))
    assert beat_only.process_bar(BarFrame(1, 3, "Dm")) == []
    assert beat_only.state == "beat_locked"


def function_block(source: str, name: str) -> str:
    match = re.search(rf"(?m)^{re.escape(name)}\([^\n]*\)\r?\n\{{", source)
    if not match:
        raise AssertionError(f"Missing function: {name}")
    start = match.start()
    brace = source.index("{", match.start())
    depth = 0
    for index in range(brace, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start : index + 1]
    raise AssertionError(f"Unclosed function: {name}")


def test_timbre_profile_bank(repo: Path) -> None:
    """Verify all compact profiles and their octave-correction behavior."""
    profile_path = repo / "Domiso" / "EnsembleTimbreProfiles.ahk"
    rows: list[tuple[str, int, str, list[float]]] = []
    for line in profile_path.read_text(encoding="utf-8-sig", errors="strict").splitlines():
        if not re.match(r"^[HPL]\|", line):
            continue
        instrument, note_text, phase, payload = line.split("|")
        values = [float(value) for value in payload.split(",")]
        assert len(values) == 42
        rows.append((instrument, int(note_text), phase, values))

    assert len(rows) == 126
    assert {row[0] for row in rows} == {"H", "P", "L"}
    assert {row[1] for row in rows} == set(range(21))
    assert {row[2] for row in rows} == {"A", "B"}
    assert len({(row[0], row[1], row[2]) for row in rows}) == 126

    normalized: list[tuple[int, list[float]]] = []
    for _, note, _, values in rows:
        norm = math.sqrt(sum(value * value for value in values))
        assert norm > 0
        normalized.append((note, [value / norm for value in values]))

    corrected = 0
    legacy_correct = 0
    for _, expected_note, _, values in rows:
        norm = math.sqrt(sum(value * value for value in values))
        observed = [value / norm for value in values]
        note_scores = [-1.0] * 21
        for note, profile in normalized:
            score = sum(left * right for left, right in zip(observed, profile))
            note_scores[note] = max(note_scores[note], score)
        corrected += max(range(21), key=note_scores.__getitem__) == expected_note

        powers = [
            values[index] ** 2 + 0.20 * values[index + 1] ** 2
            for index in range(0, 42, 2)
        ]
        threshold = max(powers) * 0.30
        legacy_note = max(index for index, power in enumerate(powers) if power >= threshold)
        legacy_correct += legacy_note == expected_note

    assert corrected == 126
    assert legacy_correct <= 90, "profile test no longer exercises octave errors"


def test_source_contract(repo: Path) -> None:
    """Check the production hook after the AHK implementation is installed."""
    domiso = repo / "Domiso"
    live_path = domiso / "EnsembleLive.ahk"
    assert live_path.is_file(), "Missing isolated unknown-song engine: EnsembleLive.ahk"
    live = live_path.read_text(encoding="utf-8-sig", errors="strict")
    ensemble = (domiso / "Ensemble.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    main = (domiso / "DoMiSo.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    timbre = (domiso / "EnsembleTimbre.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    follow = (domiso / "EnsembleFollow.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    score = (domiso / "EnsembleScore.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    follower = (domiso / "EnsembleFollower.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    gui = (domiso / "Gui.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    model_bridge = (domiso / "EnsembleModel.ahk").read_text(
        encoding="utf-8-sig", errors="strict"
    )
    model_runtime = (repo / "tools" / "follower_ml" / "runtime.py").read_text(
        encoding="utf-8-sig", errors="strict"
    )

    required_live = [
        "ensemble-live-v1.4",
        "ensemble_live_init(",
        "ensemble_live_start(",
        "ensemble_live_stop(",
        "ensemble_live_tick(",
        "ensemble_live_chroma_from_21(",
        "ensemble_live_chord_candidates()",
        "ensemble_live_score_chords(",
        "ensemble_live_observe_energies(",
        "ensemble_live_observe_chroma(",
        "ensemble_live_observe_beat_candidates(",
        "ensemble_live_observe_meter_candidates(",
        "ensemble_live_observe_timing(",
        "ensemble_live_arrangement_plan(",
        "ensemble_live_melody_fallback_ready(",
        "ensemble_live_melody_fallback_plan(",
        "ensemble_live_ack_plan(",
        "ensemble_live_snapshot(",
        "ensemble_live_snapshot_text(",
        "ensemble_live_self_test(",
        '"idle"',
        '"listening"',
        '"beat_locked"',
        '"harmony_locked"',
        '"joining"',
        '"recovering"',
        "ensemble_live_min_beat_confidence := 0.66",
        "ensemble_live_max_phase_error_beats := 0.16",
        "ensemble_live_min_meter_confidence := 0.50",
        "ensemble_live_min_chord_confidence := 0.60",
        "ensemble_live_min_chord_margin := 0.10",
        "ensemble_live_required_candidate_wins := 2",
        "ensemble_live_listen_bars := 1",
        "ensemble_live_fallback_listen_bars := 1",
        "ensemble_live_expand_bars := 4",
        "ensemble_live_harmony_memory_ms := 1700",
    ]
    for token in required_live:
        assert token in live, f"Missing live-ensemble contract: {token}"

    assert re.search(r"\b(3|\[3,\s*4,\s*6\])\b", live)
    assert "4" in live and "6" in live
    assert "Bdim" in live
    assert "ensemble_score_follow_" not in live
    assert "ensemble_score_accompaniment_plan" not in live

    assert "#Include EnsembleTimbreProfiles.ahk" in main
    assert "#Include EnsembleTimbre.ahk" in main
    assert "#Include EnsembleFollow.ahk" in main
    assert "ensemble_timbre_init()" in ensemble
    assert "ensemble_timbre_match(energies.timbreFeatures, nowMs)" in ensemble
    assert "timbreFeatures.Push(Sqrt(Max(0.0, fundamental)))" in ensemble
    assert "timbreFeatures.Push(Sqrt(Max(0.0, harmonic)))" in ensemble
    assert "if(IsObject(timbreMatch) && timbreMatch.reliable" in ensemble
    assert "if(singleLike)" in timbre
    assert "Loop, 4" in timbre
    assert "coefficient < firstCoefficient * 0.28" in timbre
    assert "polyphonicEvidence := selected.Length() > 1" in timbre
    assert "polyphonicEvidence ? 0.66 : 0.78" in timbre
    assert "ensemble_timbre_note_mask_factor" in timbre
    assert "ensemble_timbre_self_test()" in main
    assert "ensemble_follow_self_test()" in main
    assert "ensemble_score_sync_self_test()" in main
    assert "#Include DesktopUI.ahk" in gui
    desktop = (domiso / "DesktopUI.ahk").read_text(encoding="utf-8-sig")
    assert "跟读 · 谐律琴|跟读 · 跃动灵音|跟读 · 风物之诗琴|鼓 ASKL|手鼓 8 键" in desktop
    assert '"ensemble_select"' in desktop and "gfunc_ensemble_select" in desktop
    assert "#Include EnsembleModel.ahk" in main
    assert "ensemble_model_start()" in ensemble
    assert "ensemble_model_poll(nowMs)" in ensemble
    assert "ensemble_model_note_sent(noteIndex, durationMs, modelSequence)" in ensemble
    assert "ensemble_follow_model_event(onsetMs, match" in follow
    assert 'item.modelTrusted := match.HasKey("modelTrusted")' in follow
    assert 'ensemble_follow_model_candidate(match, voiceANote, 0.34)' in follow
    assert 'candidate_floor = self.threshold * 0.68' in model_runtime
    assert 'event[8] == 2' in model_runtime
    calibration = (domiso / "F4Calibration.ahk").read_text(encoding="utf-8-sig")
    release_version = (domiso / "version.txt").read_text(encoding="utf-8-sig").strip()
    follower_name = f"DomisoFollowerHost_v{release_version}.exe"
    assert f"FileInstall, follower_runtime\\{follower_name}" in calibration
    assert "ensemble_model_host_path := f4_packaged_host()" in model_bridge
    assert 'payload := "DML1|" ensemble_model_token "|PLAY|"' in model_bridge
    assert '"|GUIDE|" guideNote' in model_bridge
    assert (domiso / "follower_runtime" / follower_name).is_file()
    assert "#Include EnsembleScore.ahk" in main
    assert "#Include EnsembleFollower.ahk" in main

    plan_block = function_block(live, "ensemble_live_arrangement_plan")
    fallback_ready_block = function_block(
        live, "ensemble_live_melody_fallback_ready"
    )
    fallback_plan_block = function_block(
        live, "ensemble_live_melody_fallback_plan"
    )
    ack_plan_block = function_block(live, "ensemble_live_ack_plan")
    init_block = function_block(live, "ensemble_live_init")
    accumulate_block = function_block(live, "ensemble_live_accumulate_chroma")
    observe_chroma_block = function_block(live, "ensemble_live_observe_chroma")
    observe_beat_block = function_block(
        live, "ensemble_live_observe_beat_candidates"
    )
    observe_meter_block = function_block(
        live, "ensemble_live_observe_meter_candidates"
    )
    tick_block = function_block(live, "ensemble_live_tick")
    state_block = function_block(live, "ensemble_live_update_state")
    output_block = function_block(live, "ensemble_live_output_block_reason")
    assert '"rest"' in plan_block, "Arrangement has no explicit silent plan"

    # v1.4 keeps the strict two-win path, while provisional low-coverage timing
    # needs eight observations and may not acquire a <330 ms subdivision.
    for threshold in (
        "ensemble_live_provisional_beat_confidence := 0.45",
        "ensemble_live_provisional_beat_phase_error_beats := 0.14",
        "ensemble_live_provisional_beat_wins := 8",
        "ensemble_live_beat_match_tolerance := 0.06",
    ):
        assert threshold in init_block, f"Missing v1.4 beat threshold: {threshold}"
    min_provisional_match = re.search(
        r"(?P<name>ensemble_live_[A-Za-z0-9_]*(?:min[A-Za-z0-9_]*"
        r"provisional|provisional[A-Za-z0-9_]*min)[A-Za-z0-9_]*)"
        r"\s*:=\s*330(?:\.0)?\b",
        init_block,
        flags=re.IGNORECASE,
    )
    assert min_provisional_match, "v1.4 has no 330 ms provisional-beat floor"
    min_provisional_name = min_provisional_match.group("name")
    assert "<= ensemble_live_beat_match_tolerance" in observe_beat_block
    assert "ensemble_live_beat_candidate_count >= ensemble_live_provisional_beat_wins" in observe_beat_block
    assert "ensemble_live_beat_candidate_confidence" in observe_beat_block
    assert ">= ensemble_live_provisional_beat_confidence" in observe_beat_block
    assert "ensemble_live_beat_candidate_phase_error_beats" in observe_beat_block
    assert "<= ensemble_live_provisional_beat_phase_error_beats" in observe_beat_block
    strict_ready_block = observe_beat_block.split(
        "strictReady :=", maxsplit=1
    )[1].split("provisionalReady :=", maxsplit=1)[0]
    provisional_ready_block = observe_beat_block.split(
        "provisionalReady :=", maxsplit=1
    )[1].split("confirmedAlignedAnchor :=", maxsplit=1)[0]
    assert min_provisional_name not in strict_ready_block, (
        "330 ms floor incorrectly disables strict high-confidence short beats"
    )
    assert min_provisional_name in provisional_ready_block, (
        "provisional promotion does not enforce its 330 ms floor"
    )
    assert "subdivision" in observe_beat_block.lower(), (
        "confirmed beats have no half-period subdivision guard"
    )
    assert "ensemble_live_beat_locked := reliable ? 1 : 0" not in observe_beat_block
    promotion_start = observe_beat_block.find(
        "ensemble_live_beat_ms := ensemble_live_beat_candidate_ms"
    )
    assert promotion_start >= 0, "beat candidate has no confirmed promotion"
    beat_promotion = observe_beat_block[promotion_start:]
    for promotion_assignment in (
        "ensemble_live_beat_ms := ensemble_live_beat_candidate_ms",
        "ensemble_live_beat_anchor_ms := ensemble_live_beat_candidate_anchor_ms",
        "ensemble_live_beat_confidence := ensemble_live_beat_candidate_confidence",
        "ensemble_live_beat_phase_error_beats := ensemble_live_beat_candidate_phase_error_beats",
        "ensemble_live_beat_locked := 1",
    ):
        assert promotion_assignment in beat_promotion, (
            f"beat promotion does not commit candidate state: {promotion_assignment}"
        )

    # Once confirmed, one empty/noisy timing frame cannot revoke or overwrite
    # the public beat/meter; timeout is the authority for stale-lock loss.
    assert re.search(
        r"if\(!IsObject\(best\)\).*?if\(!ensemble_live_beat_locked\)",
        observe_beat_block,
        flags=re.DOTALL,
    ), "missing beat candidates immediately revoke an existing lock"
    assert "candidateReady :=" in observe_meter_block
    assert "ensemble_live_meter_candidate_count >= switchWins" in observe_meter_block
    assert "ensemble_live_meter_candidate_confidence >= ensemble_live_min_meter_confidence" in observe_meter_block
    meter_candidate_branch = re.search(
        r"if\(!matchesConfirmed\s*&&\s*candidateReady\)\s*\{(?P<body>.*?)\n\s*\}",
        observe_meter_block,
        flags=re.DOTALL,
    )
    assert meter_candidate_branch, "meter has no candidateReady promotion branch"
    meter_promotion = meter_candidate_branch.group("body")
    for promotion_assignment in (
        "ensemble_live_meter := ensemble_live_meter_candidate",
        "ensemble_live_downbeat_phase := ensemble_live_meter_candidate_phase",
        "ensemble_live_meter_confidence := ensemble_live_meter_candidate_confidence",
        "ensemble_live_meter_locked := 1",
    ):
        assert promotion_assignment in meter_promotion, (
            f"meter promotion bypasses candidate state: {promotion_assignment}"
        )
    assert observe_meter_block.count("ensemble_live_meter_locked := 1") == 1
    assert "ensemble_live_meter_locked := reliable ? 1 : 0" not in observe_meter_block

    for gate in (
        "ensemble_live_max_phase_error_beats",
        "ensemble_live_min_meter_confidence",
    ):
        assert gate in plan_block, f"Output plan does not enforce {gate}"
    for trust_block_name, trust_block in (
        ("state", state_block),
        ("plan", plan_block),
        ("safety reason", output_block),
    ):
        assert "ensemble_live_beat_locked" in trust_block
        assert "ensemble_live_min_beat_confidence" not in trust_block, (
            f"{trust_block_name} rejects a confirmed provisional beat by raw confidence"
        )
        assert "ensemble_live_min_chord_confidence" not in trust_block, (
            f"{trust_block_name} rejects confirmed harmony by displayed confidence"
        )
        assert "ensemble_live_min_chord_margin" not in trust_block, (
            f"{trust_block_name} rejects confirmed harmony by displayed margin"
        )

    # Short quiet/monophonic frames accumulate instead of erasing a confirmed
    # chord, while sustained absence still expires through adaptive timeouts.
    assert "ensemble_live_chroma_memory" in accumulate_block
    assert "evidence >= 0.12" in accumulate_block
    assert "Exp(-deltaMs / windowMs)" in accumulate_block
    assert "adaptiveBeatTimeout" in tick_block
    assert "ensemble_live_beat_ms * meterBeats * 1.35" in tick_block
    assert "adaptiveHarmonyTimeout" in tick_block

    # Plausible but changing new candidates must not extend the lifetime of an
    # unrelated confirmed chord.  The clock has exactly two refresh sites: the
    # same confirmed chord and promotion of a candidate that won confirmation.
    assert observe_chroma_block.count(
        "ensemble_live_last_harmony_ms := nowMs"
    ) == 2
    assert re.search(
        r"ensemble_live_chord_locked\s*&&\s*rawName\s*=\s*"
        r"ensemble_live_chord.*?ensemble_live_last_harmony_ms\s*:=\s*nowMs",
        observe_chroma_block,
        flags=re.DOTALL,
    )
    assert re.search(
        r"ensemble_live_chord_candidate_count\s*>=\s*"
        r"ensemble_live_required_candidate_wins\).*?"
        r"ensemble_live_last_harmony_ms\s*:=\s*nowMs",
        observe_chroma_block,
        flags=re.DOTALL,
    )

    # JOINING trusts the confirmed harmony latch.  The raw score thresholds are
    # acquisition rules and must not be re-applied to displayed .599 values.
    for gate in (
        "ensemble_live_beat_locked",
        "ensemble_live_meter_locked",
        "ensemble_live_harmony_valid",
        "ensemble_live_chord_locked",
        "ensemble_live_meter_confidence >= ensemble_live_min_meter_confidence",
        "ensemble_live_beat_phase_error_beats <= ensemble_live_max_phase_error_beats",
    ):
        assert gate in state_block, f"JOINING state omits final gate: {gate}"

    # The first JOINING cue owns any next beat.  It is selected before ordinary
    # downbeat/support roles, so joining mid-bar cannot wait another whole bar.
    assert 'slotRole := "join"' in plan_block
    assert 'slotRole := "bass"' in plan_block
    assert 'slotRole := "support"' in plan_block
    assert plan_block.index('slotRole := "join"') < plan_block.index(
        'slotRole := "bass"'
    )
    assert "ensemble_live_join_cue_pending := 0" not in plan_block, (
        "join cue is consumed before a queued key-down is acknowledged"
    )
    assert "ensemble_live_join_cue_pending := 0" in ack_plan_block

    # When harmony remains ambiguous, one full beat+meter-stable bar may answer
    # with exactly one octave-related melody note on a downbeat. It never guesses
    # a chord or expands into a multi-note voicing.
    assert "ensemble_live_state != \"beat_locked\"" in fallback_ready_block
    assert "ensemble_live_meter_locked" in fallback_ready_block
    assert "ensemble_live_fallback_listen_bars" in fallback_ready_block
    assert "phase != 0" in fallback_plan_block
    assert '"fallback_no_melody"' in fallback_plan_block
    assert "melodyNote + 7" in fallback_plan_block
    assert "melodyNote - 7" in fallback_plan_block
    assert '"action":"octave"' in fallback_plan_block
    assert '"noteIndices":notes' in fallback_plan_block
    assert "notes.Push(supportNote)" in fallback_plan_block
    assert "ensemble_live_melody_fallback_ready(nowMs)" in output_block

    # A busy low register substitutes one safe upper chord tone instead of
    # consuming every bass downbeat as peer_bass_busy silence.
    notes_block = function_block(live, "ensemble_live_notes_for_chord")
    assert 'action = "upper"' in notes_block
    assert 'action := "upper"' in plan_block
    assert 'restReason := "peer_bass_busy"' not in plan_block

    # A stale pre-grid context may retry before due; an emit or at-grid rest
    # consumes the token so a scheduler tick can never create a late duplicate.
    assert "if(nowMs >= dueMs - 4.0)" in plan_block
    assert plan_block.index("if(restReason != \"\")") < plan_block.index(
        "ensemble_live_last_slot_token := token"
    )
    token_assignment = re.search(
        r"(?m)^\s*token\s*:=\s*([^\r\n]+)", plan_block
    )
    assert token_assignment, "Arrangement does not define a musical slot token"
    token_expression = token_assignment.group(1).strip()
    assert token_expression == 'barIndex "|" phase "|" slotRole'
    assert "chord" not in token_expression.lower()
    assert "action" not in token_expression.lower()

    assert "#Include EnsembleLive.ahk" in main
    assert "ensemble_live_init()" in ensemble
    assert "ensemble_live_tick(" in ensemble
    start_block = function_block(ensemble, "ensemble_start")
    stop_block = function_block(ensemble, "ensemble_stop")
    audio_open_block = function_block(ensemble, "ensemble_audio_open")
    audio_tick_block = function_block(ensemble, "ensemble_audio_tick")
    packet_time_block = function_block(
        ensemble, "ensemble_capture_packet_start_ms"
    )
    signal_presence_block = function_block(
        ensemble, "ensemble_audio_signal_present"
    )
    silent_packet_block = function_block(
        ensemble, "ensemble_process_silent_audio_packet"
    )
    audio_packet_block = function_block(ensemble, "ensemble_process_audio_packet")
    clock_block = function_block(ensemble, "ensemble_clock_now_ms")
    onset_block = function_block(ensemble, "ensemble_handle_onset")
    piano_tick = function_block(ensemble, "ensemble_process_pending_piano")
    observe_block = function_block(ensemble, "ensemble_live_observe")
    score_period_block = function_block(ensemble, "ensemble_live_score_period")
    analysis_block = function_block(follow, "ensemble_follow_analyze")
    meter_block = function_block(ensemble, "ensemble_live_meter_candidates")
    schedule_block = function_block(follow, "ensemble_follow_schedule")
    emit_block = function_block(ensemble, "ensemble_live_io_emit")
    release_due_block = function_block(ensemble, "ensemble_live_io_release_due")
    release_all_block = function_block(ensemble, "ensemble_live_io_release_all")
    clear_block = function_block(ensemble, "ensemble_io_clear_output")
    extract_block = function_block(ensemble, "ensemble_live_extract_energies")
    cancel_release_block = function_block(
        ensemble, "ensemble_live_io_cancel_release_key"
    )
    self_mask_block = function_block(ensemble, "ensemble_live_apply_self_mask")
    output_probe_block = function_block(ensemble, "ensemble_piano_output_test")

    decide_block = function_block(follow, "ensemble_follow_decide")
    polyphonic_block = function_block(
        follow, "ensemble_follow_match_is_polyphonic"
    )
    chord_guide_block = function_block(
        follow, "ensemble_follow_chord_voice_a_candidate"
    )
    pending_block = function_block(follow, "ensemble_follow_new_pending")
    onset_follow_block = function_block(follow, "ensemble_follow_onset")
    model_event_block = function_block(follow, "ensemble_follow_model_event")
    follow_init_block = function_block(follow, "ensemble_follow_init")
    follow_start_block = function_block(follow, "ensemble_follow_start")
    uses_loaded_score_block = function_block(follow, "ensemble_follow_uses_loaded_score")
    audio_gate_block = function_block(follow, "ensemble_follow_audio_gate")
    renewed_attack_block = function_block(
        follow, "ensemble_follow_renewed_attack_shape"
    )
    directional_shape_block = function_block(
        follow, "ensemble_follow_directional_shape"
    )
    directional_probe_block = function_block(
        follow, "ensemble_follow_directional_probe"
    )
    echo_recover_block = function_block(
        follow, "ensemble_follow_echo_recover_match"
    )
    echo_recovery_shape_block = function_block(
        follow, "ensemble_follow_echo_recovery_shape"
    )
    voice_a_reference_block = function_block(
        follow, "ensemble_follow_voice_a_reference"
    )
    voice_a_hint_block = function_block(
        follow, "ensemble_follow_apply_voice_a_hint"
    )
    voice_a_due_block = function_block(
        follow, "ensemble_follow_voice_a_due"
    )
    uses_voice_a_block = function_block(
        follow, "ensemble_follow_uses_voice_a_group"
    )
    score_snapshot_block = function_block(
        score, "ensemble_score_snapshot_refresh"
    )
    prediction_groups_block = function_block(
        score, "ensemble_score_build_prediction_groups"
    )
    score_observe_block = function_block(
        follower, "ensemble_score_follow_observe"
    )
    score_seed_block = function_block(
        follower, "ensemble_score_follow_seed"
    )
    contour_seed_block = function_block(
        follower, "ensemble_score_follow_contour_seed"
    )
    predict_time_block = function_block(
        follower, "ensemble_score_follow_predict_time"
    )
    predict_live_time_block = function_block(
        follower, "ensemble_score_follow_predict_live_ms"
    )
    predictive_candidate_block = function_block(
        follow, "ensemble_follow_predict_candidate"
    )
    predictive_schedule_block = function_block(
        follow, "ensemble_follow_predict_schedule"
    )
    predictive_confirm_block = function_block(
        follow, "ensemble_follow_predict_confirm"
    )
    predictive_natural_block = function_block(
        follow, "ensemble_follow_predict_natural_confirm"
    )
    predictive_accept_block = function_block(
        follow, "ensemble_follow_predict_accepts_onset"
    )
    follow_status_block = function_block(
        follow, "ensemble_follow_update_runtime_status"
    )

    assert "ensemble_follow_start(" in start_block
    # Ordinary F4 has no score-guided mode. A previous loaded/locked score or
    # stale internal opt-in must not rewrite live pitch or articulation.
    assert "ensemble_follow_score_guided := 0" in follow_init_block
    assert "return ensemble_follow_score_guided = 1" in uses_loaded_score_block
    assert follow_start_block.index("ensemble_follow_init()") < follow_start_block.index(
        "ensemble_follow_active := 1"
    )
    assert "ensemble_score_snapshot_refresh()" not in start_block
    assert "ensemble_live_start(" not in start_block
    assert 'timerPeriod := ensemble_mode = "piano" ? 5 : 15' in start_block
    assert 'DllCall("winmm\\timeBeginPeriod", "UInt", 1)' in start_block
    assert "ensemble_follow_stop(" in stop_block
    assert "ensemble_live_stop(" not in stop_block
    assert "ensemble_io_clear_output(" in stop_block
    assert 'DllCall("winmm\\timeEndPeriod", "UInt", 1)' in stop_block
    assert "ensemble_follow_onset(" in onset_block
    assert "ensemble_live_observe(" not in onset_block
    assert "ensemble_follow_audio_gate(" in audio_packet_block
    assert "ensemble_follow_schedule(" in piano_tick
    assert "ensemble_follow_analyze(" in piano_tick
    assert "ensemble_live_tick(" not in piano_tick
    assert "ensemble_live_observe_timing(" in observe_block
    assert "matchedWeight" in score_period_block
    assert "errorWeight / Max(0.001, matchedWeight)" in score_period_block
    assert "errorWeight / Max(0.001, alignedWeight)" not in score_period_block
    assert "ensemble_timbre_match(energies.timbreFeatures, -1)" in analysis_block
    assert "ensemble_follow_echo_recover_match(energies, match, item, nowMs)" in analysis_block
    assert "nowMs - ensemble_follow_last_scan_ms < 8.0" in analysis_block
    assert "ensemble_follow_directional_probe(nowMs)" in analysis_block
    assert "analysisSamples := item.attempts < 1 ? 432 : 600" in analysis_block
    assert "ensemble_live_extract_energies(analysisSamples)" in analysis_block
    assert "ensemble_follow_decide(item, match, nowMs)" in analysis_block
    assert "ensemble_score_follow_observe(item.onsetMs, alignmentNote" in analysis_block
    assert "scoreGuided := ensemble_follow_uses_loaded_score()" in analysis_block
    assert "wasAligned := scoreGuided && ensemble_score_ready" in analysis_block
    assert "if(scoreGuided && ensemble_score_ready && !scorePriorApplied)" in analysis_block
    assert "usesVoiceAGroup := scoreGuided && ensemble_score_ready" in analysis_block
    assert "ensemble_follow_voice_a_reference(decision.note, match" in analysis_block
    assert "ensemble_follow_predict_natural_confirm(usesVoiceAGroup, match)" in analysis_block
    assert '"noteIndices":[followNote]' in analysis_block
    assert '"followExact":1' in analysis_block
    assert '"melodyShadow":1' in analysis_block
    assert 'match.HasKey("sessionHoldMs")' in analysis_block
    assert "Min(520.0, Max(75.0, match.sessionHoldMs))" in analysis_block
    assert "referenceDurationMs := modelDriven ? 210.0 : 78.0" in analysis_block
    assert '"replaceMelody":modelDriven ? 1 : 0' in analysis_block
    assert "ensemble_live_io_emit(plan, nowMs)" in analysis_block
    assert "ensemble_live_io_emit(" not in schedule_block
    assert "ensemble_follow_score_schedule" not in follow
    assert follow.count("ensemble_live_io_emit(") == 1
    assert "ensemble_live_io_emit(" not in predictive_schedule_block
    assert "return 0" in predictive_schedule_block
    assert "ensemble_follow_predict_schedule(nowMs)" not in schedule_block
    assert "ensemble_follow_acquisition_silent(ensemble_score_ready" not in analysis_block
    assert "ensemble_follow_uses_voice_a_group(followNote" in analysis_block
    assert "followNote = voiceANote" in uses_voice_a_block
    assert "if(!usesVoiceAGroup)" in analysis_block
    assert "voiceAGroupTime <= ensemble_follow_last_voice_a_group_time + 26.0" in analysis_block
    assert "ensemble_follow_duplicate_drop_count += 1" in analysis_block
    assert "ensemble_follow_last_voice_a_group_time := voiceAGroupTime" in analysis_block
    assert "ensemble_live_arrangement_plan(" not in schedule_block
    assert "ensemble_live_ack_plan(" not in schedule_block
    assert "Array()" in clear_block

    # Analysis starts after one short post-attack window. Exceptionally clean,
    # non-echo evidence can pass once; ordinary notes still require two frames.
    assert '"dueMs":onsetMs + 8.0' in pending_block
    assert '"expiresMs":onsetMs + 220.0' in pending_block
    assert "item.dueMs := nowMs + 8.0" in decide_block
    assert "polyphonicLive && match.score >= 0.66" in decide_block
    assert "match.score >= 0.84 && match.margin >= 0.024" in decide_block
    assert "item.candidateCount += 1" in decide_block
    assert "stableCandidate := modelTrusted || fastClean || fastGuided" in decide_block
    assert 'item.HasKey("modelTrusted") && item.modelTrusted' in decide_block
    assert "|| item.candidateCount >= 2" in decide_block
    assert "item.candidateCount := 0" in decide_block
    assert "fastConfidence" not in decide_block
    assert "thirdFrame" not in decide_block
    assert 'match.HasKey("bestNote")' in decide_block
    assert "ensemble_follow_match_is_polyphonic(match) ? match.note : match.bestNote" in decide_block
    assert "ensemble_follow_chord_voice_a_candidate(match, expectedVoiceANote)" in decide_block
    assert "!polyphonicLive || chordGuideNote >= 0" in decide_block
    assert 'result.action := "emit"' in decide_block
    assert "result.note := noteIndex" in decide_block
    assert "item.attempts >= 14" in decide_block
    assert "fastClean := !item.echoRisk" in decide_block
    assert "match.score >= 0.965 && match.margin >= 0.055" in decide_block
    assert 'match.HasKey("echoRecovered")' in decide_block
    assert "fastGuided := !item.echoRisk && !item.scoreProbe" in decide_block
    assert "fastEchoGuided := !item.scoreProbe && !item.hardEchoRisk" in decide_block
    assert "rawExactlyExpected := voiceADue" in decide_block
    assert "match.score >= 0.95 && match.margin >= 0.048" in decide_block

    # One attack cannot retrigger until the envelope deeply falls for 32 ms.
    # There is no strong-tail bypass; local output keeps the echo guard/window.
    assert "ensemble_follow_gate_armed" in audio_gate_block
    assert "ensemble_follow_gate_quiet_since_ms" in audio_gate_block
    assert ">= 32.0" in audio_gate_block
    assert "ensemble_follow_gate_peak_energy * 0.24" in audio_gate_block
    assert "clearSecondAttack" not in audio_gate_block
    assert "ensemble_follow_renewed_attack_shape(" in audio_gate_block
    assert "ensemble_follow_voice_a_due(nowMs" in audio_gate_block
    assert "ensemble_follow_gate_last_onset_probe := 1" in audio_gate_block
    assert "energy >= valley * 1.38" in renewed_attack_block
    assert '"scoreProbe":0' in pending_block
    assert '"hardEchoRisk":0' in pending_block
    assert "item.scoreProbe := predictiveConfirm || ensemble_follow_gate_last_onset_probe" in onset_follow_block
    assert "echoAge < 45.0" in onset_follow_block
    assert "&& !predictiveConfirm" in onset_follow_block
    assert "item.predictiveConfirm := predictiveConfirm" in onset_follow_block
    assert "item.scoreProbe := predictiveConfirm" in onset_follow_block
    assert "!predictiveConfirm && echoAge >= 45.0" in onset_follow_block
    assert "echoAge >= 45.0" in onset_follow_block
    assert "echoAge < 78.0 ? 1 : 0" in onset_follow_block
    assert "echoAge < 420.0" in onset_follow_block
    assert "item.echoRisk := 1" in onset_follow_block
    assert "Mod(noteIndex, 7) = Mod(item.echoNote, 7)" in decide_block
    assert "item.candidateCount >= 3" in decide_block
    assert "match.score >= 0.94 && match.margin >= 0.040" in decide_block
    assert "if(candidateFollowsDue)" in decide_block
    assert "item.echoAge >= 240.0" in decide_block
    assert "repeatedVoiceADue || unscoredRepeatSafe" in decide_block
    assert "ensemble_follow_voice_a_due(item.onsetMs" in decide_block
    assert "rawMatchesExpected := voiceADue" in decide_block
    assert "candidateFollowsDue := voiceADue" in decide_block
    assert "if(candidateFollowsDue" in decide_block
    assert "detectedNote := expectedVoiceANote" in decide_block
    assert "dueRepeatsLast" in decide_block
    assert 'minGap := ensemble_mode = "piano" ? 45 : 220' in onset_block
    assert "expectedEnergy >= ownEnergy * 1.18" in directional_shape_block
    assert "expectedEnergy >= strongestOther * 0.70" in directional_shape_block
    assert "ensemble_follow_voice_a_due(nowMs" in directional_probe_block
    assert "ensemble_live_extract_energies(432)" in directional_probe_block
    assert "ensemble_follow_directional_count < 2" in directional_probe_block
    assert "item.scoreProbe := 1" in directional_probe_block
    assert "ensemble_follow_pending.Push(item)" in directional_probe_block
    assert "sampleCount <= 432 ? ensemble_pitch_window_fast" in extract_block
    assert "item.echoAge < 90.0" in echo_recover_block
    assert "ensemble_follow_voice_a_due(item.onsetMs" in echo_recover_block
    assert "ensemble_follow_echo_recovery_shape(" in echo_recover_block
    assert "ensemble_timbre_match(energies.timbreFeatures" in echo_recover_block
    assert ", nowMs, item.echoNote)" in echo_recover_block
    assert "recoveredNote != expectedNote" in echo_recover_block
    assert "recovered.echoRecovered := 1" in echo_recover_block
    assert "expectedEnergy >= ownEnergy * 0.70" in echo_recovery_shape_block
    assert "maskOnlyNote := -1" in timbre
    assert "onlyNote >= 0" in timbre
    assert 'match.HasKey("polyphonicEvidence")' in polyphonic_block
    assert 'match.HasKey("selected")' in polyphonic_block
    assert "selectedNote = voiceANote" in chord_guide_block
    assert "Mod(selectedNote, 7) = Mod(voiceANote, 7)" in chord_guide_block
    assert "ensemble_follow_chord_voice_a_candidate(match, voiceANote)" in voice_a_hint_block
    assert "!polyphonic || chordGuideNote >= 0" in voice_a_hint_block
    for forbidden_follow_gate in (
        "ensemble_live_beat",
        "ensemble_live_meter",
        "ensemble_live_chord",
        "ensemble_live_arrangement_plan",
        "melodyNote + 7",
        "melodyNote - 7",
    ):
        assert forbidden_follow_gate not in follow, (
            f"active score-sync path still depends on {forbidden_follow_gate}"
        )

    # Dormant score utilities retain their explicit Voice-A contract, but their
    # opt-in guard prevents a loaded snapshot from affecting ordinary F4.
    for guarded in (voice_a_hint_block, voice_a_due_block, voice_a_reference_block,
                    predictive_candidate_block):
        assert "if(!ensemble_follow_uses_loaded_score()" in guarded
    assert 'sourceEvent.HasKey("voiceMask")' in score_snapshot_block
    assert 'if(event.voiceMask & 1)' in score_snapshot_block
    assert "ensemble_score_build_groups(guideEvents)" in score_snapshot_block
    assert "else\n\t\tanchors := Array()" in score_snapshot_block
    assert "hasVoiceA && events.Length()" in score_snapshot_block
    assert "ensemble_score_extract_melody(groups)" not in score_snapshot_block
    assert "ensemble_score_build_prediction_groups(anchors)" in score_snapshot_block
    assert '"notes":[anchor.note]' in prediction_groups_block
    assert "anchor.duration" in prediction_groups_block
    assert "nextGapMs * 0.72" in prediction_groups_block
    assert "voiceMask" not in prediction_groups_block

    # Arrangement differences are matched by a beam of score hypotheses with a
    # stable diatonic transpose and an early global interval-contour reseed.
    assert score_observe_block.index("if(!ensemble_follow_uses_loaded_score()") < score_observe_block.index(
        "ensemble_follow_observation_count += 1"
    )
    assert "hypothesis.transpose" in score_observe_block
    assert "ensemble_score_follow_contour_seed(" in score_observe_block
    assert "Max(0.45, Min(2.20, liveGap / scoreGap))" in score_observe_block
    assert "transpose := noteIndex - anchor.note" in score_seed_block
    assert "ensemble_score_follow_interval_score(" in contour_seed_block
    assert '"transpose":transpose' in contour_seed_block
    assert "ensemble_follow_transpose_steps" in follower
    assert "ensemble_follow_low_streak < 2" in score_observe_block
    assert "liveMs - ensemble_follow_start_ms >= 6500" in score_observe_block
    assert "ensemble_follow_observation_count >= 6" in score_observe_block
    assert "arrangedLive :=" in follower
    assert "different arrangement with ornament and skipped guide note still locks" in follower
    assert "ensemble_follow_anchor_score_ms" in predict_time_block
    assert "/ Max(0.45, ensemble_follow_tempo_ratio)" in predict_time_block
    assert "* Max(0.45, ensemble_follow_tempo_ratio)" in predict_live_time_block

    # TXT prediction may inspect the next Voice-A group, but the compatibility
    # scheduler is deliberately output-free. A live acoustic event is mandatory.
    assert 'ensemble_follow_state != "locked"' in predictive_candidate_block
    assert "ensemble_follow_confidence < 0.70" in predictive_candidate_block
    assert "ensemble_follow_last_observation_score < 0.66" in predictive_candidate_block
    assert "ensemble_follow_last_voice_a_group_time < 0" in predictive_candidate_block
    assert "ensemble_follow_predict_chain_count >= ensemble_follow_predict_max_chain" in predictive_candidate_block
    assert "liveGapMs > 1200.0" in predictive_candidate_block
    assert "ensemble_score_follow_predict_live_ms(nextGroup.time)" in predictive_candidate_block
    assert '"dueMs":expectedLiveMs - leadMs' in predictive_candidate_block
    assert "Predictions no" in predictive_schedule_block
    assert "ensemble_live_io_emit(" not in predictive_schedule_block
    assert "ensemble_follow_predict_chain_count := 0" in predictive_natural_block
    assert "usesVoiceAGroup" in predictive_natural_block
    assert "ensemble_follow_last_voice_a_group_time := ensemble_follow_predict_pending.groupTime" in predictive_confirm_block
    assert 'ensemble_follow_predict_pending := ""' in predictive_confirm_block
    assert "expectedLiveMs - 24.0" in predictive_accept_block
    assert "expectedLiveMs + 190.0" in predictive_accept_block

    # These compatibility utilities remain output-free and opt-in only. Even
    # an explicit future score mode would still require a live acoustic event.
    assert "predictedScoreTime := wasAligned" in analysis_block
    assert "ensemble_score_follow_predict_time(item.onsetMs)" in analysis_block
    assert "group.time - targetScoreTime" in voice_a_reference_block
    assert "bestGroup.duration" in voice_a_reference_block
    assert "ensemble_follow_apply_voice_a_hint(" in voice_a_reference_block
    assert "sameDegree" in voice_a_hint_block
    assert "modelCandidate && modelAmbiguous && confidence >= 0.66" in voice_a_hint_block
    assert "ambiguous && (!polyphonic || chordGuideNote >= 0)" in voice_a_hint_block
    assert "return rawNote" in voice_a_hint_block
    assert "dueMs" not in voice_a_reference_block
    assert "ensemble_live_io_emit" not in voice_a_reference_block
    assert "group.time <= ensemble_follow_last_voice_a_group_time + 26.0" in voice_a_reference_block
    assert "group.time <= ensemble_follow_last_voice_a_group_time + 26.0" in voice_a_due_block
    assert "expectedGroupTime := bestGroup.time" in voice_a_due_block
    assert 'item.scoreProbe := 0' in model_event_block
    assert 'item.predictiveConfirm := 0' in model_event_block
    # A successful SendEvent attempt does not establish that the game rendered
    # audible sound. ML octave notes cannot be vetoed from that history alone.
    assert "item.octaveEchoRisk := 1" not in model_event_block
    assert "localEchoAge" not in model_event_block
    assert "octaveEchoRisk := !modelEvent" in decide_block

    # A per-F4 online learner keeps high-confidence events, dynamic tempo and
    # transposition-invariant phrase transitions. Top-K preserves alternatives,
    # while the candidate floor prevents its prior from inventing pitch.
    assert "class SessionMelodyMemory" in model_runtime
    assert "_MIN_LEARN_CONFIDENCE = 0.56" in model_runtime
    assert "self.transitions" in model_runtime
    assert "self.bpm_confidence" in model_runtime
    assert "session_prediction.note in fused_scores" in model_runtime
    assert "candidate_floor = self.threshold * 0.68" in model_runtime
    assert "class ScoreGuide" in model_runtime
    assert "guide_probability >= self.threshold * 0.68" in model_runtime
    assert "strongest_live - guide_probability <= 0.10" in model_runtime
    assert "attack >= 0.72" in model_runtime
    assert "source = 3" in model_runtime
    assert 'fields[2] == "GUIDE"' in model_runtime
    assert "score_guide_until" in model_runtime
    assert "len(event[5]) == 1" in model_runtime
    assert "self.cluster_drop_count += 1" in model_runtime
    assert "self.rapid_drop_count += 1" in model_runtime
    assert "rapid_event and chaotic_jump and weak_acoustic_only" in model_runtime
    assert "confidence < 0.57" in model_runtime
    assert "self.global_armed" in model_runtime
    assert '"sessionHoldMs":ensemble_model_session_hold_ms' in model_bridge
    assert "fields.Length() >= 29" in model_bridge
    assert "ensemble_model_session_rapid_drops" in model_bridge
    assert "rapidDrop " in follow
    assert "fastBypass " in follow
    assert "modelAcceptable := attack >= 0.50" in model_bridge
    assert "scoreGuided := decisionSource = 3" in model_bridge
    assert "ensemble_model_send_guide(nowMs)" in model_bridge
    send_guide_block = function_block(model_bridge, "ensemble_model_send_guide")
    assert "guideUsable := ensemble_follow_uses_loaded_score() && ensemble_score_ready" in send_guide_block
    assert "guideNote := -1" in send_guide_block and "guideConfidence := 0.0" in send_guide_block
    assert 'ensemble_follow_state = "locked"' in send_guide_block
    assert 'ensemble_follow_state = "degraded"' in send_guide_block
    assert "ensemble_follow_confidence >= 0.64" in send_guide_block
    assert "ensemble_follow_last_observation_score >= 0.60" in send_guide_block
    assert "nowMs - ensemble_follow_anchor_live_ms <= 1200.0" in send_guide_block
    assert "ensemble_follow_voice_a_due(" in send_guide_block
    assert '"|80|"' in send_guide_block
    assert 'else if(kind = "DROP"' in model_bridge
    assert 'F4 TRACE gateDrop' in model_bridge
    assert 'F4 TRACE decoderDrop' in model_bridge
    assert "return -0.040" in model_runtime
    assert "reporter.drop(*inference.decoder.last_drop)" in model_runtime
    assert 'result.reason := "octaveEcho"' in follow
    assert 'F4 TRACE emit' in follow
    assert '"SCORE"' in follow
    assert "if(scoreGuided && ensemble_score_ready && !scorePriorApplied)" in analysis_block
    assert "if event[8] != 3" in model_runtime
    assert 'F4 TRACE followDrop' in follow
    start_block = function_block(ensemble, "ensemble_start")
    assert "ensemble_score_snapshot_refresh()" not in start_block
    assert "ensemble_model_start()" in start_block
    assert "ensemble_model_reset_session_metrics()" in model_bridge
    assert "ensemble_model_session_summary()" in model_bridge
    assert "ensemble_follow_jump_recovery_count += 1" in follower
    assert "ensemble_follow_last_voice_a_group_time := -1.0" in score_observe_block

    # Games normally render through the Console role, which can differ from
    # Multimedia on systems with several headsets or virtual audio endpoints.
    assert re.search(
        r'ensemble_audio_enumerator,\s*"int",\s*0,\s*"int",\s*0',
        audio_open_block,
        flags=re.DOTALL,
    ), "WASAPI loopback is not using the default Console render endpoint"
    assert '" | ONNX loopback | Session reset"' in start_block
    assert "modelCapture := ensemble_mode" in start_block
    assert "!modelCapture && !ensemble_audio_open()" in start_block

    # The dormant harmony engine remains covered for rollback/reference, but is
    # not reachable from the active Piano timer above.
    assert "strengthDeviation < 0.105" in meter_block
    assert '"meter":4' in meter_block
    assert '"confidence":0.54' in meter_block
    assert '"provisional":1' in meter_block

    # The WASAPI packet timestamp and scheduler clock must share QPC time.
    assert "qpcPosition" in audio_tick_block
    assert "ensemble_capture_packet_start_ms(" in audio_tick_block
    assert "qpcPosition / 10000.0" in packet_time_block
    assert "flags & 0x4" in packet_time_block
    assert "rawPacketEndMs <= captureNowMs + 5.0" in packet_time_block
    assert "ensemble_io_timestamp_clamp_count" in audio_tick_block
    assert "captureNowMs - packetDurationMs" in packet_time_block
    assert "ensemble_process_audio_packet(dataPtr, frameCount, packetTimeMs)" in audio_tick_block
    assert "packetTimeMs + frameCount * 1000.0" in audio_packet_block
    assert 'DllCall("QueryPerformanceCounter"' in clock_block
    assert 'DllCall("QueryPerformanceFrequency"' in clock_block

    # Stream presence is intentionally looser than the musical onset gate.
    assert "ensemble_audio_signal_present(energy, peak)" in audio_packet_block
    assert "peak > 0.00001" in signal_presence_block
    assert "energy > 0.00001" in signal_presence_block
    assert "ensemble_io_last_signal_ms := nowMs" in audio_packet_block

    # AUDCLNT_BUFFERFLAGS_SILENT still advances the rolling sample window.  It
    # must not refresh lastAudio, otherwise the no-input age can never fire.
    assert "flags & 0x2" in audio_tick_block
    assert "ensemble_process_silent_audio_packet(frameCount, packetTimeMs)" in audio_tick_block
    assert "ensemble_pitch_buffer.Push(0.0)" in silent_packet_block
    assert "ensemble_pitch_buffer.Length() > 1152" in silent_packet_block
    assert "ensemble_pitch_buffer.RemoveAt(" in silent_packet_block
    assert "ensemble_io_last_packet_energy := 0.0" in silent_packet_block
    assert "ensemble_io_evidence_ema *= 0.94" in silent_packet_block
    assert not re.search(
        r"(?m)^\s*ensemble_io_last_audio_ms\s*:=", silent_packet_block
    ), "A silent WASAPI packet incorrectly refreshes last-audible time"

    # Focus loss immediately blocks exact-follow analysis and releases keys; a
    # sustained 250 ms loss additionally clears captured observations.
    assert 'WinActive("ahk_id " ensemble_game_hwnd)' in schedule_block
    assert schedule_block.count("ensemble_io_clear_output(nowMs)") >= 2
    focus_grace = re.search(
        r"nowMs\s*-\s*(?P<clock>ensemble_[A-Za-z0-9_]*focus[A-Za-z0-9_]*ms)"
        r"\s*>=\s*250(?:\.0)?\b",
        schedule_block,
        flags=re.IGNORECASE,
    )
    assert focus_grace, "focus loss still resets on a single 8 ms false tick"
    assert re.search(
        re.escape(focus_grace.group(0)) + r".*?ensemble_follow_reset_observations\(",
        schedule_block,
        flags=re.DOTALL | re.IGNORECASE,
    ), "the 250 ms focus grace does not guard the live-state reset"
    assert "ensemble_io_focus_ok := 0" in schedule_block
    assert "snapshot.safety" not in schedule_block
    assert "ensemble_live_io_release_all()" in clear_block
    assert "ensemble_io_release_queue := Array()" in release_all_block
    assert "ensemble_io_keys_down := {}" in release_all_block

    # A one- or two-note voicing is pressed in one Event batch, never serial
    # taps.  SendEvent is the proven backend accepted by the target game.
    assert "keys.Length() > 2" in emit_block
    assert 'sendText .= "{" keyName " down}"' in emit_block
    assert 'sendText .= "{" keyName " up}"' in emit_block
    assert "ensemble_live_io_cancel_release_key(keyName)" in emit_block
    assert "ensemble_io_keys_down.Delete(keyName)" in emit_block
    assert 'replaceMelody := plan.HasKey("replaceMelody")' in emit_block
    assert "For oldKey, _ in ensemble_io_keys_down" in emit_block
    assert 'sendText .= "{" oldKey " up}"' in emit_block
    assert "ensemble_live_io_cancel_release_key(oldKey)" in emit_block
    assert "ensemble_io_keys_down.Delete(oldKey)" in emit_block
    assert "queuedKey != keyName" in cancel_release_block
    assert "ensemble_io_release_queue := keptQueue" in cancel_release_block
    assert emit_block.count("SendEvent, % sendText") == 1
    assert not re.search(r"(?m)^\s*SendInput,", emit_block)
    assert "Sleep" not in emit_block
    assert 'sendText .= "{" keyName " up}"' in release_all_block
    assert release_due_block.count("SendEvent, % sendText") == 1
    assert release_all_block.count("SendEvent, % sendText") == 1

    # The active melody shadow uses exact-output echo protection. The attack gate
    # still sees every packet so it can re-arm cleanly for the next peer onset.
    assert "followExact :=" in emit_block
    assert "followScore :=" in emit_block
    assert "melodyShadow :=" in emit_block
    assert "Min(650.0, Max(70.0, durationMs))" in emit_block
    assert "nowMs + 420.0" in emit_block
    assert "(followExact || followScore) ? 105.0 : 72.0" in emit_block
    assert "(followExact || followScore)" in emit_block
    assert "nowMs + 220.0" in emit_block
    assert "nowMs >= ensemble_io_self_onset_until_ms" not in audio_packet_block
    for legacy_output in (
        "ensemble_score_follow_",
        "ensemble_piano_grid_tick",
        "ensemble_emit_piano_harmony",
        "ensemble_process_phrase_response",
    ):
        assert legacy_output not in piano_tick, (
            f"Piano timer still reaches legacy output: {legacy_output}"
        )

    status_block = follow_status_block
    status_globals = [
        line.strip()
        for line in status_block.splitlines()
        if line.lstrip().startswith("global ")
    ]
    assert any(
        "ensemble_io_last_audio_ms" in line for line in status_globals
    ), "NO AUDIO INPUT reads a local/blank last-audio timestamp"
    assert any(
        "ensemble_io_last_packet_ms" in line for line in status_globals
    ), "packet recency is not global in the status function"
    assert any(
        "ensemble_io_last_signal_ms" in line for line in status_globals
    ), "signal recency is not global in the status function"
    assert "ensemble_score_follow_status_detail" not in status_block
    assert "NO AUDIO INPUT: no capture packets" in status_block
    assert "NO AUDIO INPUT: selected endpoint is silent" in status_block
    assert "AUDIO TOO QUIET for piano analysis" in status_block
    assert "nowMs - ensemble_io_last_packet_ms > 5000" in status_block
    assert "nowMs - ensemble_io_last_signal_ms > 5000" in status_block
    assert "nowMs - ensemble_io_last_audio_ms > 5000" in status_block
    assert '" packetAge "' in status_block
    assert '" signalAge "' in status_block
    assert '" lastAudioAge "' in status_block
    assert '" timestampErrors "' in status_block
    assert "log_write(statusText" in status_block
    assert '"F4 ML Melody Follow | "' in status_block
    assert '"ML " Round(ensemble_model_last_inference_us) "us"' in status_block
    assert '" modelEvents " ensemble_model_event_count' in status_block
    assert '" | follow " followText' in status_block
    assert '" | A " voiceAText' in status_block
    assert '" | voices " ensemble_follow_last_polyphony' in status_block
    assert 'stateText := "A-SYNCED"' in status_block
    assert 'stateText := "ALIGNING"' in status_block
    assert 'stateText := "REACQUIRE"' in status_block
    assert 'stateText := "DIRECT"' in status_block
    assert '" legatoProbe " ensemble_follow_gate_probe_count' in status_block
    assert '" pitchProbe " ensemble_follow_directional_probe_count' in status_block
    assert '" | predict " predictText' in status_block
    assert '" | Session "' in status_block
    assert '" learned " ensemble_model_session_learned_events' in status_block
    assert '" repeats " ensemble_model_session_repeat_hits' in status_block
    assert '" clustered " ensemble_model_session_cluster_drops' in status_block
    assert "scoreGuided := ensemble_follow_uses_loaded_score()" in status_block
    assert 'predictText := scoreGuided && ensemble_follow_state = "locked" ? "PRIOR" : "OFF"' in status_block
    assert 'if(!scoreGuided || !ensemble_score_ready)' in status_block
    assert 'direct live shadow; loaded score ignored' in status_block
    assert '" echo " ensemble_follow_echo_drop_count' in status_block
    assert '" gateArmed " ensemble_follow_gate_armed' in status_block
    assert '" BPM "' in status_block
    assert "chord" not in status_block.lower()

    # Shift+F4 is an isolated output probe: it is unavailable during F9 score,
    # paused score, MIDI preview, or live ensemble, and waits for Shift release
    # before sending the unmodified piano key.
    assert "+F4::ensemble_piano_output_test()" in main
    playback_guard = "isBtn1Playing || isBtn1Paused || isBtn2Playing || isBtn2Paused"
    assert playback_guard in output_probe_block
    assert "KeyWait, Shift, T1" in output_probe_block
    assert "ErrorLevel" in output_probe_block
    assert output_probe_block.index(playback_guard) < output_probe_block.index(
        "KeyWait, Shift, T1"
    ) < output_probe_block.index("SendEvent")
    assert 'if(param=="--ensemble-live-self-test")' in main


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--repo",
        type=Path,
        default=Path(__file__).resolve().parents[1],
    )
    parser.add_argument(
        "--reference-only",
        action="store_true",
        help="run the deterministic behavioral model without source checks",
    )
    args = parser.parse_args()

    test_meter_sequences()
    test_monophonic_arpeggio_with_quiet_frames()
    test_equal_strength_four_beat_provisional_meter()
    test_sparse_onsets_keep_adaptive_beat_lock()
    test_field_provisional_beat_lock_and_strict_path()
    test_locked_beat_and_meter_ignore_transient_outliers()
    test_confirmed_beat_rejects_half_period_subdivision()
    test_short_provisional_beat_needs_strict_evidence()
    test_phase_error_uses_matched_weight_denominator()
    test_suppressed_slot_retries_before_due()
    test_chord_change_cannot_duplicate_same_musical_slot()
    test_join_cue_can_emit_on_any_next_beat()
    test_busy_low_register_substitutes_upper_chord_tone()
    test_unconfirmed_chord_changes_do_not_refresh_ttl()
    test_confirmed_harmony_ignores_diagnostic_rounding_dip()
    test_silent_wasapi_packets_age_out_old_audio()
    test_recent_audio_suppresses_no_input_diagnostic()
    test_layered_audio_presence_and_timestamp_fallback()
    test_shift_f4_probe_blocks_playback_modes()
    test_focus_loss_requires_250ms_before_state_reset()
    test_polyphonic_chord_candidates()
    test_listen_then_sparse_density()
    test_new_chord_is_not_chased_late()
    test_loss_is_silent_and_requires_reacquisition()
    test_existing_bass_and_busy_melody_reduce_density()
    test_state_machine_contract()
    if not args.reference_only:
        test_timbre_profile_bank(args.repo.resolve())
        test_source_contract(args.repo.resolve())

    print("PASS: synthetic unknown songs lock 4/4, 3/4, and compound 6/8")
    print("PASS: monophonic arpeggios survive intervening 80 ms quiet frames")
    print("PASS: equal-strength four-beat pulse receives provisional meter lock")
    print("PASS: adaptive beat timeout retains 2000 ms sparse onsets")
    print("PASS: v4.0.2 field confidences acquire only the eight-win provisional lock")
    print("PASS: confirmed beat and meter survive one or two transient outliers")
    print("PASS: confirmed 120 BPM rejects a 240 BPM subdivision replacement")
    print("PASS: short provisional beats need strict high-confidence evidence")
    print("PASS: beat phase error uses matched rather than alignment weight")
    print("PASS: suppressed slots retry before due and commit at the grid boundary")
    print("PASS: chord changes cannot duplicate one bar/phase/slot-role slot")
    print("PASS: first JOINING cue can emit on any next beat")
    print("PASS: busy bass register substitutes one upper chord tone")
    print("PASS: unconfirmed changing chords cannot refresh confirmed-harmony TTL")
    print("PASS: confirmed harmony ignores a displayed .599 diagnostic dip")
    print("PASS: silent WASAPI packets clear stale samples and age last audio")
    print("PASS: recent captured audio suppresses the NO AUDIO INPUT diagnostic")
    print("PASS: packet/signal/analysis diagnostics and timestamp fallback are distinct")
    print("PASS: Shift+F4 probe blocks F9/MIDI and requires Shift release")
    print("PASS: an 8 ms focus blip does not reset, but 250 ms loss does")
    print("PASS: all seven diatonic polyphonic chord candidates and ambiguity gate")
    print("PASS: one-bar listen window, sparse density, and chord-compatible notes")
    print("PASS: new chords are confirmed before a mid-bar/next-bar join")
    print("PASS: beat/harmony loss clears queues and stays silent while reacquiring")
    print("PASS: detected bass and busy melody reduce or suppress accompaniment")
    print("PASS: idle/listening/beat/harmony/joining/recovering state transitions")
    if not args.reference_only:
        print("PASS: 126 timbre profiles correct legacy octave/harmonic errors")
        print("PASS: ordinary F4 ignores loaded scores and metadata-only octave echoes; score utilities stay opt-in")
        print("PASS: Console loopback, QPC clock, 5 ms timer, and batched Event key I/O")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
