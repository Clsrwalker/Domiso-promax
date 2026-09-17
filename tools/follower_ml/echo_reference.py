"""Causal, output-referenced echo prototype for the F4 game instrument follower.

The AEC3 design lesson used here is an aligned render reference, rather than a
pitch blacklist. This is NOT WebRTC AEC3: a game sample is only an approximation
of the rendered waveform. We trust it only after a bounded delay/gain fit.
PLAY only registers a candidate: it never proves that the game rendered sound.
Unmatched candidates neither subtract audio nor blacklist a pitch. A strict,
short waveform probe may temporarily defer a detected attack while the normal
multi-frame fit verifies it. This remains waveform attribution, not a claim
that identical coincident instruments can always be separated.
See https://webrtc.googlesource.com/src/+/refs/heads/main/modules/audio_processing/aec3/echo_canceller3.h
"""
from __future__ import annotations

from dataclasses import dataclass, replace
from typing import TYPE_CHECKING, Protocol

import numpy as np

from .common import HOP_SAMPLES, NOTE_COUNT, SAMPLE_RATE

if TYPE_CHECKING:
    from .self_calibration import SelfCalibration


class ReferenceBank(Protocol):
    def reference_waveform(self, instrument_index: int, note: int) -> np.ndarray: ...


@dataclass(frozen=True)
class EchoConfig:
    render_delay_ms: float = 35.0
    min_delay_ms: float = 0.0
    max_delay_ms: float = 110.0
    minimum_evidence_ms: float = 25.0
    fit_until_ms: float = 165.0
    minimum_correlation: float = 0.90
    max_gain: float = 4.0
    history_ms: float = 300.0
    calibrated_delay_radius_ms: float = 12.0
    calibrated_minimum_correlation: float = 0.60
    # Explicit research mode: joint source fitting improves overlap timing but
    # stale volume/room profiles remain ambiguous. Keep it out of the default.
    calibrated_joint_timing: bool = False
    calibrated_joint_evidence_ms: float = 20.0
    provisional_evidence_ms: float = 8.0
    provisional_correlation: float = 0.985
    provisional_hold_ms: float = 30.0


@dataclass
class RenderReference:
    note: int
    sent_ms: float
    duration_ms: float
    waveform: np.ndarray
    onset_ms: float = 0.0
    gain: float = 0.0
    correlation: float = 0.0
    matched: bool = False
    last_fit_ms: float = -1.0
    candidate_onset_ms: float = -1e9
    candidate_frames: int = 0
    peer: bool = False
    matched_at_ms: float = -1.0
    calibrated: bool = False
    expected_delay_ms: float = 0.0
    allow_fit: bool = True
    joint_timing: bool = False
    provisional_started_ms: float = -1.0
    provisional_until_ms: float = -1.0
    provisional_onset_ms: float = 0.0
    provisional_gain: float = 0.0


@dataclass(frozen=True)
class EchoEvidence:
    residual: np.ndarray
    suppressed: np.ndarray
    removed_rms: float
    matched_references: int
    uncertain_references: int
    acoustic_candidate: bool = False


class OutputEchoTracker:
    def __init__(self, bank: ReferenceBank, instrument_index: int,
                 config: EchoConfig | None = None, *,
                 calibration: SelfCalibration | None = None) -> None:
        self.bank = bank
        self.instrument_index = instrument_index
        self.config = config or EchoConfig()
        self.calibration = calibration
        if calibration is not None:
            calibration.validate(bank)
        self.reset()

    def reset(self) -> None:
        self.references: list[RenderReference] = []
        self.peer_references: list[RenderReference] = []
        # Strong observed prefixes may explain a subsequent fit's background.
        # They are never removed from live audio without full verification.
        self.provisional_tails: list[RenderReference] = []
        self.history = np.zeros(0, dtype=np.float32)
        self.last_end_ms: float | None = None
        self.matched_total = 0
        self.unmatched_total = 0
        self.last_delay_ms = self.config.render_delay_ms
        self.last_gain = 0.0

    def note_output(self, note: int, timestamp_ms: float, duration_ms: float,
                    instrument_index: int | None = None) -> None:
        if not 0 <= note < NOTE_COUNT or not np.isfinite(timestamp_ms):
            raise ValueError("invalid output note or timestamp")
        index = (self.calibration.instrument_index if self.calibration is not None else self.instrument_index
                 ) if instrument_index is None else instrument_index
        calibrated = (self.calibration.get(note) if self.calibration is not None
                      and self.calibration.instrument_index == index else None)
        waveform = np.asarray(calibrated.waveform if calibrated is not None
                              else self.bank.reference_waveform(index, note), dtype=np.float32)
        delay_ms = calibrated.delay_ms if calibrated is not None else self.last_delay_ms
        self.references.append(RenderReference(
            note, float(timestamp_ms), max(0.0, float(duration_ms)), waveform,
            onset_ms=float(timestamp_ms) + delay_ms,
            calibrated=calibrated is not None, expected_delay_ms=delay_ms,
            # A partially calibrated profile must not silently fall back to
            # estimating an unknown own gain from a possibly overlapping peer.
            allow_fit=self.calibration is None or calibrated is not None,
        ))
        # Never let lost audio/command floods accumulate unlimited references.
        self.references = self.references[-32:]

    def observe_peer(self, note: int, decision_ms: float) -> None:
        """Keep a detected or tentative peer attack for background fitting.

        These references are NEVER removed from returned audio. Their labels
        come from causal model/audio hypotheses, not a score or test targets.
        They still need a waveform fit before contributing to echo estimation.
        """
        if not 0 <= note < NOTE_COUNT:
            return
        if any(reference.note == note and abs(reference.sent_ms - (decision_ms - 40.0)) < .001
               for reference in self.peer_references):
            return  # a held hypothesis later published is still one attack
        self.peer_references.append(RenderReference(
            note, decision_ms - 40.0, 0.0,
            self.bank.reference_waveform(self.instrument_index, note), peer=True,
        ))
        self.peer_references = self.peer_references[-32:]

    def fit_deadline_ms(self, reference: RenderReference) -> float:
        """Age limit shared by matching, pending-event checks and retirement."""
        if reference.calibrated:
            return max(self.config.fit_until_ms,
                       reference.expected_delay_ms + self.config.calibrated_delay_radius_ms + 80.0)
        return self.config.fit_until_ms

    def guard_duration_ms(self, reference: RenderReference) -> float:
        """Compatibility diagnostic: no PLAY-derived pitch guard exists."""
        return 0.0

    def has_acoustic_candidate(self, end_ms: float) -> bool:
        """A bounded attack deferral requires sound, not merely a recent PLAY.

        Observed on each new hop, before a later peer attack can obscure a clean
        own prefix. This bridges attacks before the 25ms/two-frame fit.
        It never subtracts a provisional waveform or extends the first hold.
        A same-timbre peer strike exactly compatible with a PLAY is inherently
        ambiguous without an independently observed render signal.
        """
        cfg = self.config
        history_start = end_ms - self.history.size * 1000.0 / SAMPLE_RATE
        minimum = round(cfg.provisional_evidence_ms * SAMPLE_RATE / 1000.0)
        supported = False
        for reference in self.references:
            age = end_ms - reference.sent_ms
            if reference.matched or not reference.allow_fit or not 0 <= age <= self.fit_deadline_ms(reference):
                continue
            if reference.provisional_started_ms >= 0:
                supported |= end_ms <= reference.provisional_until_ms
                continue
            start_ms = max(history_start, reference.sent_ms)
            offset = max(0, round((start_ms - history_start) * SAMPLE_RATE / 1000.0))
            observed = self.history[offset:].copy()
            if observed.size < minimum:
                continue
            observed = self._without_background(observed, start_ms, reference)
            observed -= float(np.mean(observed))
            energy = float(observed @ observed)
            if energy < 1e-7:
                continue
            waveform = reference.waveform[:observed.size]
            if waveform.size < observed.size:
                waveform = np.pad(waveform, (0, observed.size - waveform.size))
            earliest = (max(0.0, reference.expected_delay_ms - cfg.calibrated_delay_radius_ms)
                        if reference.calibrated else cfg.min_delay_ms)
            latest = (reference.expected_delay_ms + cfg.calibrated_delay_radius_ms
                      if reference.calibrated else cfg.max_delay_ms)
            first = max(0, round((reference.sent_ms + earliest - start_ms) * SAMPLE_RATE / 1000.0))
            last = min(observed.size - minimum,
                       round((reference.sent_ms + latest - start_ms) * SAMPLE_RATE / 1000.0))
            if last < first:
                continue
            shifts = np.arange(first, last + 1)
            dots = np.correlate(observed, waveform, mode="full")[observed.size - 1 + shifts]
            ref_energy = np.cumsum(np.square(waveform, dtype=np.float64))[observed.size - shifts - 1]
            scores = dots / np.sqrt(np.maximum(1e-12, ref_energy * energy))
            best = int(np.argmax(scores))
            projection = float(dots[best] / max(1e-12, ref_energy[best]))
            onset = start_ms + int(shifts[best]) * 1000.0 / SAMPLE_RATE
            # Only an early attack, never a long ringing tail, gets this brief
            # deferral. Measured own gain must remain consistent with its profile.
            valid_gain = (.85 <= projection <= 1.15 if reference.calibrated
                          else .01 <= projection <= cfg.max_gain)
            if (scores[best] < cfg.provisional_correlation or not valid_gain
                    or end_ms - onset > cfg.minimum_evidence_ms + 20.0):
                continue
            reference.provisional_started_ms = end_ms
            reference.provisional_until_ms = end_ms + cfg.provisional_hold_ms
            reference.provisional_onset_ms = onset
            reference.provisional_gain = 1.0 if reference.calibrated else projection
            self.provisional_tails.append(reference)
            self.provisional_tails = self.provisional_tails[-32:]
            supported = True
        return supported

    def _without_background(self, observed: np.ndarray, start_ms: float,
                            reference: RenderReference) -> np.ndarray:
        """Explain already heard tails for fitting, never for live subtraction."""
        for other in (*self.references, *self.peer_references):
            if other is not reference and other.matched:
                observed -= self._render(other, start_ms, observed.size)
        for other in self.provisional_tails:
            if other is not reference and not other.matched:
                candidate = replace(other, onset_ms=other.provisional_onset_ms,
                                    gain=other.provisional_gain)
                observed -= self._render(candidate, start_ms, observed.size)
        return observed

    def try_joint_candidate(self, peer_note: int, end_ms: float) -> bool:
        """Strict simultaneous two-waveform evidence for a decoded peer note.

        A slow renderer can start exactly with a new peer pitch, leaving no
        isolated own prefix. Fit only this decoded peer hypothesis plus the
        commanded own sample at a shared causal onset. Both positive components
        must be material and jointly explain the audio. Collinear same-timbre
        same-note templates cannot establish two sources and are rejected.
        Calibrated own amplitude stays fixed; no duet gain update is permitted.
        This records fitting evidence, never publishes a note or subtracts audio.
        """
        cfg = self.config
        minimum = round(cfg.provisional_evidence_ms * SAMPLE_RATE / 1000.0)
        history_start = end_ms - len(self.history) * 1000.0 / SAMPLE_RATE
        supported = False
        for reference in self.references:
            if (reference.matched or not reference.allow_fit or reference.provisional_started_ms >= 0
                    or not 0 <= end_ms - reference.sent_ms <= self.fit_deadline_ms(reference)):
                continue
            start_ms = max(history_start, reference.sent_ms)
            offset = max(0, round((start_ms - history_start) * SAMPLE_RATE / 1000.0))
            observed = self._without_background(self.history[offset:].copy(), start_ms, reference)
            if len(observed) < minimum:
                continue
            observed -= float(np.mean(observed))
            energy = float(observed @ observed)
            if energy < 1e-7:
                continue
            own = reference.waveform[:len(observed)]
            peer = self.bank.reference_waveform(self.instrument_index, peer_note)[:len(observed)]
            own = np.pad(own, (0, len(observed) - len(own)))
            peer = np.pad(peer, (0, len(observed) - len(peer)))
            lower = max(0., reference.expected_delay_ms - cfg.calibrated_delay_radius_ms) if reference.calibrated else cfg.min_delay_ms
            upper = reference.expected_delay_ms + cfg.calibrated_delay_radius_ms if reference.calibrated else cfg.max_delay_ms
            first = max(0, round((reference.sent_ms + lower - start_ms) * SAMPLE_RATE / 1000.0))
            last = min(len(observed) - minimum, round((reference.sent_ms + upper - start_ms) * SAMPLE_RATE / 1000.0))
            if last < first:
                continue
            shifts = np.arange(first, last + 1)
            lengths = len(observed) - shifts - 1
            aa = np.cumsum(own.astype(np.float64) ** 2)[lengths]
            bb = np.cumsum(peer.astype(np.float64) ** 2)[lengths]
            ab = np.cumsum(own.astype(np.float64) * peer)[lengths]
            ay = np.correlate(observed, own, "full")[len(observed) - 1 + shifts]
            by = np.correlate(observed, peer, "full")[len(observed) - 1 + shifts]
            determinant = aa * bb - ab * ab
            identifiable = determinant > np.maximum(1e-12, aa * bb * .01)
            own_gain = np.ones_like(aa) if reference.calibrated else (
                (ay * bb - by * ab) / np.maximum(1e-12, determinant))
            peer_gain = (by - own_gain * ab) / np.maximum(1e-12, bb)
            error = energy - 2 * (own_gain * ay + peer_gain * by) + own_gain**2 * aa + peer_gain**2 * bb + 2 * own_gain * peer_gain * ab
            # Two positive coefficients can merely split one correlated sound.
            # Require independent explanatory power over the BEST single-source
            # fit across every allowed causal shift, not just this pair's shift.
            single_own_gain = (np.ones_like(aa) if reference.calibrated else
                               np.clip(ay / np.maximum(1e-12, aa), 0, cfg.max_gain))
            single_peer_gain = np.clip(by / np.maximum(1e-12, bb), 0, cfg.max_gain)
            single_own_error = energy - 2 * single_own_gain * ay + single_own_gain**2 * aa
            single_peer_error = energy - 2 * single_peer_gain * by + single_peer_gain**2 * bb
            best_single_error = float(min(np.min(single_own_error), np.min(single_peer_error)))
            valid = (identifiable & (own_gain >= .01) & (own_gain <= cfg.max_gain)
                     & (peer_gain >= .01) & (peer_gain <= cfg.max_gain)
                     & (own_gain**2 * aa >= energy * .05) & (peer_gain**2 * bb >= energy * .05)
                     & (best_single_error - error >= max(1e-7, energy * .02))
                     & (error <= energy * (1 - cfg.provisional_correlation**2)))
            choices = np.flatnonzero(valid)
            if not choices.size:
                continue
            best = int(choices[np.argmin(error[choices])])
            onset = start_ms + int(shifts[best]) * 1000.0 / SAMPLE_RATE
            if end_ms - onset > cfg.minimum_evidence_ms + 20.0:
                continue
            reference.provisional_started_ms = end_ms
            reference.provisional_until_ms = end_ms + cfg.provisional_hold_ms
            reference.provisional_onset_ms = onset
            reference.provisional_gain = float(own_gain[best])
            self.provisional_tails.append(reference)
            self.provisional_tails = self.provisional_tails[-32:]
            supported = True
        return supported

    def candidate_supports_note(self, note: int, end_ms: float) -> bool:
        """Do not hold an unrelated peer pitch merely because own sound exists."""
        for reference in self.references:
            if (reference.matched or reference.provisional_started_ms < 0
                    or end_ms > reference.provisional_until_ms):
                continue
            if note == reference.note:
                return True  # same-pitch overlaps may be unidentifiable
            candidate = replace(reference, onset_ms=reference.provisional_onset_ms,
                                gain=reference.provisional_gain)
            actual = self.history[-640:].copy()
            start_ms = end_ms - len(actual) * 1000.0 / SAMPLE_RATE
            actual = self._without_background(actual, start_ms, reference)
            predicted = self._render(candidate, start_ms, len(actual))
            energy = float(actual @ actual)
            remaining = actual - predicted
            # A wrong neural label for an otherwise explained own waveform
            # must not feed back. Independent different-pitch residual energy
            # instead keeps the peer's event immediately eligible.
            if energy > 1e-7 and float(remaining @ remaining) <= energy * .10:
                return True
            # Residual energy alone does not establish the decoder's *pitch*:
            # an own attack in another timbre can be mislabeled while a true
            # same-pitch peer is also present. Let a different note through only
            # if its peer template explains the remaining attack, using the
            # normal waveform correlation criterion, not a changed neural gate.
            remaining -= float(np.mean(remaining))
            residual_energy = float(remaining @ remaining)
            waveform = self.bank.reference_waveform(self.instrument_index, note)[:len(remaining)]
            if waveform.size < remaining.size:
                waveform = np.pad(waveform, (0, remaining.size - waveform.size))
            minimum = round(self.config.provisional_evidence_ms * SAMPLE_RATE / 1000.0)
            if residual_energy > 1e-7 and len(remaining) >= minimum:
                shifts = np.arange(len(remaining) - minimum + 1)
                dots = np.correlate(remaining, waveform, mode="full")[len(remaining) - 1 + shifts]
                ref_energy = np.cumsum(np.square(waveform, dtype=np.float64))[len(remaining) - shifts - 1]
                scores = dots / np.sqrt(np.maximum(1e-12, residual_energy * ref_energy))
                if np.max(scores) >= self.config.minimum_correlation:
                    continue
            # A missing fit for a different peer pitch is not positive echo
            # evidence. Only a strong *other* residual pitch supports a neural
            # mislabel; otherwise leave an unfamiliar independent sound open.
            if self.residual_peer_hypotheses(end_ms) - {note}:
                return True
        return False

    def residual_peer_hypotheses(self, end_ms: float) -> set[int]:
        """Fit-only pitch hypotheses from independently remaining sound.

        The mixed neural head can label the earlier own attack and omit a peer
        arriving 10ms later. A strongly explained own prefix exposes that peer
        for waveform fitting. These hypotheses never directly create events;
        the ordinary neural model must detect it after fully verified repair.
        """
        notes: set[int] = set()
        minimum = round(self.config.provisional_evidence_ms * SAMPLE_RATE / 1000.0)
        for reference in self.references:
            if (reference.matched or reference.provisional_started_ms < 0
                    or end_ms > reference.provisional_until_ms):
                continue
            residual = self.history[-640:].copy()
            start_ms = end_ms - len(residual) * 1000.0 / SAMPLE_RATE
            residual = self._without_background(residual, start_ms, reference)
            candidate = replace(reference, onset_ms=reference.provisional_onset_ms,
                                gain=reference.provisional_gain)
            residual -= self._render(candidate, start_ms, len(residual))
            residual -= float(np.mean(residual))
            energy = float(residual @ residual)
            if energy < 1e-7 or len(residual) < minimum:
                continue
            shifts = np.arange(len(residual) - minimum + 1)
            best_note, best_score = -1, self.config.provisional_correlation
            for note in range(NOTE_COUNT):
                waveform = self.bank.reference_waveform(self.instrument_index, note)[:len(residual)]
                if waveform.size < residual.size:
                    waveform = np.pad(waveform, (0, residual.size - waveform.size))
                dots = np.correlate(residual, waveform, mode="full")[len(residual) - 1 + shifts]
                ref_energy = np.cumsum(np.square(waveform, dtype=np.float64))[len(residual) - shifts - 1]
                score = float(np.max(dots / np.sqrt(np.maximum(1e-12, energy * ref_energy))))
                if score > best_score:
                    best_note, best_score = note, score
            if best_note >= 0:
                notes.add(best_note)
        return notes

    @staticmethod
    def _render(reference: RenderReference, start_ms: float, length: int) -> np.ndarray:
        offset = round((start_ms - reference.onset_ms) * SAMPLE_RATE / 1000.0)
        result = np.zeros(length, dtype=np.float32)
        first = max(0, -offset)
        last = min(length, reference.waveform.size - offset)
        if last > first:
            result[first:last] = reference.waveform[offset + first:offset + last] * reference.gain
        return result

    def _fit(self, reference: RenderReference, end_ms: float) -> None:
        if not reference.allow_fit:
            return
        if reference.calibrated:
            if self.config.calibrated_joint_timing:
                self._fit_calibrated_joint(reference, end_ms)
            else:
                self._fit_calibrated(reference, end_ms)
            return
        cfg = self.config
        age = end_ms - reference.sent_ms
        if age < cfg.minimum_evidence_ms or age > cfg.fit_until_ms:
            return
        # Fit only to already captured samples. A matched reference is frozen:
        # later peer notes must not adapt its gain upwards and be subtracted.
        if reference.matched or end_ms - reference.last_fit_ms < 9.0:
            return
        reference.last_fit_ms = end_ms
        history_start = end_ms - self.history.size * 1000.0 / SAMPLE_RATE
        start_ms = max(history_start, reference.sent_ms)
        offset = max(0, round((start_ms - history_start) * SAMPLE_RATE / 1000.0))
        observed = self.history[offset:].copy()
        if observed.size < round(cfg.minimum_evidence_ms * SAMPLE_RATE / 1000.0):
            return
        observed = self._without_background(observed, start_ms, reference)
        # Remove DC only from the observed window; reference samples are already
        # onset-trimmed. Full cross-correlation searches sub-millisecond delays.
        observed -= float(np.mean(observed))
        energy = float(observed @ observed)
        if energy < 1e-7:
            return
        waveform = reference.waveform[:observed.size]
        if waveform.size < observed.size:
            waveform = np.pad(waveform, (0, observed.size - waveform.size))
        correlation = np.correlate(observed, waveform, mode="full")
        min_shift = max(0, round((reference.sent_ms + cfg.min_delay_ms - start_ms) * SAMPLE_RATE / 1000.0))
        max_delay_ms = 40.0 if reference.peer else cfg.max_delay_ms
        max_shift = min(
            observed.size - round(cfg.minimum_evidence_ms * SAMPLE_RATE / 1000.0),
            round((reference.sent_ms + max_delay_ms - start_ms) * SAMPLE_RATE / 1000.0),
        )
        if max_shift < min_shift:
            return
        shifts = np.arange(min_shift, max_shift + 1)
        cumulative = np.cumsum(np.square(waveform, dtype=np.float64))
        ref_energy = cumulative[observed.size - shifts - 1]
        dots = correlation[observed.size - 1 + shifts].astype(np.float64)
        scores = dots / np.sqrt(np.maximum(1e-12, ref_energy * energy))
        best = int(np.argmax(scores))
        score = float(scores[best])
        gain = float(dots[best] / max(1e-12, ref_energy[best]))
        if score < cfg.minimum_correlation or not 0.01 <= gain <= cfg.max_gain:
            reference.candidate_frames = 0
            return
        candidate_onset = start_ms + int(shifts[best]) * 1000.0 / SAMPLE_RATE
        # Early periodic fragments can correlate one pitch period away while
        # the true delay lacks enough samples. Require two NEW audio frames
        # to agree on alignment; rereading the same frame never confirms it.
        reference.candidate_frames = (reference.candidate_frames + 1
                                      if abs(candidate_onset - reference.candidate_onset_ms) <= 0.125 else 1)
        reference.candidate_onset_ms = candidate_onset
        if reference.candidate_frames < 2:
            return
        reference.onset_ms = candidate_onset
        reference.gain = gain
        reference.correlation = score
        reference.matched = True
        reference.matched_at_ms = end_ms
        if not reference.peer:
            self.matched_total += 1
            self.last_delay_ms = reference.onset_ms - reference.sent_ms
            self.last_gain = gain

    def _fit_calibrated(self, reference: RenderReference, end_ms: float) -> None:
        """Validate a separately measured render, without learning duet gain.

        The recorded reference already contains own volume, EQ and decay.
        Correlation provides timing evidence only. Its projection coefficient
        may include a simultaneous peer and must NEVER become the render gain.
        """
        cfg = self.config
        age = end_ms - reference.sent_ms
        if reference.matched or end_ms - reference.last_fit_ms < 9.0:
            return
        radius = cfg.calibrated_delay_radius_ms
        lower_delay = max(0.0, reference.expected_delay_ms - radius)
        upper_delay = reference.expected_delay_ms + radius
        minimum_samples = round(cfg.minimum_evidence_ms * SAMPLE_RATE / 1000.0)
        if age < lower_delay + cfg.minimum_evidence_ms or age > self.fit_deadline_ms(reference):
            return
        reference.last_fit_ms = end_ms
        history_start = end_ms - self.history.size * 1000.0 / SAMPLE_RATE
        offset = max(0, round((reference.sent_ms + lower_delay - history_start) * SAMPLE_RATE / 1000.0))
        start_ms = history_start + offset * 1000.0 / SAMPLE_RATE
        observed = self.history[offset:].copy()
        if observed.size < minimum_samples:
            return
        observed = self._without_background(observed, start_ms, reference)
        observed -= float(np.mean(observed))
        maximum_shift = min(observed.size - minimum_samples,
                            round((reference.sent_ms + upper_delay - start_ms) * SAMPLE_RATE / 1000.0))
        if maximum_shift < 0:
            return
        waveform = reference.waveform[:observed.size]
        if waveform.size < observed.size:
            waveform = np.pad(waveform, (0, observed.size - waveform.size))
        shifts = np.arange(maximum_shift + 1)
        ref_energy = np.cumsum(np.square(waveform, dtype=np.float64))[observed.size - shifts - 1]
        observed_energy = np.r_[0.0, np.cumsum(np.square(observed, dtype=np.float64))]
        observed_energy = observed_energy[-1] - observed_energy[shifts]
        dots = np.correlate(observed, waveform, mode="full")[observed.size - 1 + shifts].astype(np.float64)
        scores = dots / np.sqrt(np.maximum(1e-12, ref_energy * observed_energy))
        projections = dots / np.maximum(1e-12, ref_energy)
        best = int(np.argmax(scores))
        nominal = round((reference.sent_ms + reference.expected_delay_ms - start_ms) * SAMPLE_RATE / 1000.0)
        if 0 <= nominal < len(scores):
            # Extra correlated energy may be an overlapping same-note peer.
            # Retain independently measured timing instead of moving our own
            # reference toward the combined waveform's phase maximum.
            if scores[nominal] >= cfg.calibrated_minimum_correlation and projections[nominal] >= 1.15:
                best = nominal
        score = float(scores[best])
        projection = float(projections[best])
        if (score < cfg.calibrated_minimum_correlation or projection < 0.50
                or ref_energy[best] < 1e-7):
            reference.candidate_frames = 0
            return
        candidate_onset = start_ms + int(shifts[best]) * 1000.0 / SAMPLE_RATE
        reference.candidate_frames = (reference.candidate_frames + 1
                                      if abs(candidate_onset - reference.candidate_onset_ms) <= 0.125 else 1)
        reference.candidate_onset_ms = candidate_onset
        if reference.candidate_frames < 2:
            return
        reference.onset_ms = candidate_onset
        reference.gain = 1.0
        reference.correlation = score
        reference.matched = True
        reference.matched_at_ms = end_ms
        self.matched_total += 1
        self.last_delay_ms = reference.onset_ms - reference.sent_ms
        self.last_gain = 1.0

    def _fit_calibrated_joint(self, reference: RenderReference, end_ms: float) -> None:
        """Experimental two-source alignment; never adapts the own amplitude."""
        from .joint_echo import fit_joint_timing

        cfg = self.config
        age = end_ms - reference.sent_ms
        if reference.matched or end_ms - reference.last_fit_ms < 9.0:
            return
        expected = reference.sent_ms + reference.expected_delay_ms
        lower = max(reference.sent_ms, expected - cfg.calibrated_delay_radius_ms)
        upper = expected + cfg.calibrated_delay_radius_ms
        minimum = round(cfg.calibrated_joint_evidence_ms * SAMPLE_RATE / 1000)
        if (age < reference.expected_delay_ms + cfg.calibrated_joint_evidence_ms
                or age > self.fit_deadline_ms(reference)):
            return
        reference.last_fit_ms = end_ms
        history_start = end_ms - self.history.size * 1000 / SAMPLE_RATE
        # Pre-own audio is evidence for a peer which started first. Never use
        # an independently rendered benchmark stem or an expected score here.
        offset = max(0, round((max(history_start, lower - 60.0) - history_start) * SAMPLE_RATE / 1000))
        start_ms = history_start + offset * 1000 / SAMPLE_RATE
        observed = self.history[offset:].copy()
        if observed.size < minimum:
            return
        observed = self._without_background(observed, start_ms, reference)
        observed -= float(np.mean(observed))
        first = max(0, round((lower - start_ms) * SAMPLE_RATE / 1000))
        last = min(observed.size - minimum, round((upper - start_ms) * SAMPLE_RATE / 1000))
        if last < first:
            return
        result = fit_joint_timing(observed, reference.waveform,
            self.bank.reference_waveform(self.instrument_index, reference.note),
            np.arange(first, last + 1), np.arange(observed.size - minimum + 1),
            round((expected - start_ms) * SAMPLE_RATE / 1000))
        if (result is None or result["correlation"] < cfg.calibrated_minimum_correlation
                or result["projection"] < .50 or result["own_energy"] < 1e-7):
            reference.candidate_frames = 0
            return
        candidate = start_ms + result["own_shift"] * 1000 / SAMPLE_RATE
        reference.candidate_frames = (reference.candidate_frames + 1
                                      if abs(candidate - reference.candidate_onset_ms) <= .125 else 1)
        reference.candidate_onset_ms = candidate
        if reference.candidate_frames < 2:
            return
        reference.onset_ms = candidate
        reference.gain = 1.0
        reference.correlation = result["correlation"]
        reference.joint_timing = True
        reference.matched = True
        reference.matched_at_ms = end_ms
        self.matched_total += 1
        self.last_delay_ms = candidate - reference.sent_ms
        self.last_gain = 1.0

    def push(self, hop: np.ndarray, frame_end_ms: float) -> EchoEvidence:
        hop = np.asarray(hop, dtype=np.float32)
        if hop.shape != (HOP_SAMPLES,) or not np.isfinite(frame_end_ms):
            raise ValueError("expected one finite-timestamp 10 ms audio hop")
        if self.last_end_ms is not None and abs(frame_end_ms - self.last_end_ms - 10.0) > 2.0:
            # A discontinuity invalidates sample alignment, including outputs
            # observed before the gap. Do not subtract a stale reference.
            self.reset()
        self.last_end_ms = float(frame_end_ms)
        self.history = np.concatenate((self.history, hop))[-round(self.config.history_ms * SAMPLE_RATE / 1000.0):]
        self.provisional_tails = [reference for reference in self.provisional_tails
                                  if frame_end_ms < reference.provisional_onset_ms
                                  + reference.waveform.size * 1000.0 / SAMPLE_RATE]
        for reference in self.peer_references:
            self._fit(reference, frame_end_ms)
        self.peer_references = [reference for reference in self.peer_references
                                if frame_end_ms < (reference.onset_ms + reference.waveform.size / 16.0
                                                   + self.config.history_ms
                                                   if reference.matched else reference.sent_ms + self.config.fit_until_ms)]
        for reference in self.references:
            self._fit(reference, frame_end_ms)
        acoustic_candidate = self.has_acoustic_candidate(frame_end_ms)
        removed = np.zeros(HOP_SAMPLES, dtype=np.float32)
        suppressed = np.zeros(NOTE_COUNT, dtype=bool)
        retained = []
        matched = uncertain = 0
        for reference in self.references:
            age = frame_end_ms - reference.sent_ms
            if reference.matched:
                end = reference.onset_ms + reference.waveform.size * 1000.0 / SAMPLE_RATE
                # A subsequent fit may still read historical samples that
                # contain this tail. Retain its explanation until those samples
                # leave the history; rendering after the waveform end is zero.
                if frame_end_ms - 10.0 >= end + self.config.history_ms:
                    continue
                removed += self._render(reference, frame_end_ms - 10.0, HOP_SAMPLES)
                matched += int(frame_end_ms - 10.0 < end)
            else:
                # A command may have targeted a closed instrument UI. Until
                # acoustic verification, it is not permission to hide a note.
                if age > self.fit_deadline_ms(reference):
                    self.unmatched_total += 1
                    continue
                uncertain += 1
            retained.append(reference)
        self.references = retained
        return EchoEvidence(
            hop - removed, suppressed,
            float(np.sqrt(np.mean(np.square(removed), dtype=np.float64))),
            matched, uncertain, acoustic_candidate,
        )

    def residual_at(self, hop: np.ndarray, frame_end_ms: float) -> tuple[np.ndarray, np.ndarray]:
        """Re-evaluate a bounded past frame using newly verified own references.

        The caller may repair recurrent state and verify a bounded recent
        candidate. Peer references are deliberately absent from subtraction.
        """
        residual = np.asarray(hop, dtype=np.float32).copy()
        suppressed = np.zeros(NOTE_COUNT, dtype=bool)
        for reference in self.references:
            if reference.matched:
                residual -= self._render(reference, frame_end_ms - 10.0, HOP_SAMPLES)
        return residual, suppressed
