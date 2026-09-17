from __future__ import annotations

import argparse
import copy
import json
import math
import socket
import sys
import time
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING

import numpy as np
import onnxruntime as ort

from .common import HOP_SAMPLES, INSTRUMENTS, NOTE_COUNT, SAMPLE_RATE, sha256_file
from .runtime_features import FEATURE_DIM, StreamingNumpyFeatureExtractor
from .acoustic_frontend import AcousticEvidence, StreamingAcousticFrontEnd, TemplateBank
from .echo_reference import EchoConfig, OutputEchoTracker

if TYPE_CHECKING:
    from .self_calibration import SelfCalibration


PROTOCOL = "DML1"
DEFAULT_THRESHOLD = 0.5
FRAME_MS = HOP_SAMPLES * 1000.0 / SAMPLE_RATE


@dataclass(frozen=True)
class RuntimeModel:
    instrument: str
    path: Path
    sha256: str
    threshold: float
    hidden_layers: int
    hidden_dim: int


@dataclass(frozen=True)
class SessionPrediction:
    note: int = -1
    confidence: float = 0.0
    ioi_ms: float = 0.0
    order: int = 0


@dataclass(frozen=True)
class ScoreGuide:
    """Short-lived Voice-A prior supplied by the AHK score follower.

    It is intentionally just a pitch prior.  The causal attack head and a
    substantial live pitch posterior are still required before the decoder may
    create an event, so a loaded TXT can never become a hidden score player.
    """

    note: int = -1
    confidence: float = 0.0


class SessionMelodyMemory:
    """F4-lifetime online melody/tempo memory.

    This is deliberately a decoder prior, not a second player. It learns only
    high-confidence peer events and re-ranks acoustically supported candidates;
    it can never create an onset or a pitch with no live evidence.
    """

    _SUBDIVISIONS = (0.125, 0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0)
    _MAX_ORDER = 6
    _MIN_LEARN_CONFIDENCE = 0.56
    _MIN_LEARN_ATTACK = 0.58

    def __init__(self) -> None:
        self.notes: list[int] = []
        self.event_times_ms: list[float] = []
        self.iois_ms: list[float] = []
        self.tokens: list[tuple[int, int]] = []
        self.transitions: dict[
            tuple[tuple[int, int], ...], dict[tuple[int, int], float]
        ] = defaultdict(dict)
        self.bpm = 0.0
        self.bpm_confidence = 0.0
        self.learned_events = 0
        self.rejected_events = 0
        self.repeat_hits = 0
        self.prediction_hits = 0
        self.prediction_misses = 0
        self.last_applied_prior = 0

    @staticmethod
    def _nearest_rhythm_bin(ratio: float) -> int:
        return min(
            range(len(SessionMelodyMemory._SUBDIVISIONS)),
            key=lambda index: abs(
                math.log(max(1e-4, ratio) / SessionMelodyMemory._SUBDIVISIONS[index])
            ),
        )

    def _update_tempo(self) -> None:
        usable = [ioi for ioi in self.iois_ms[-32:] if 45.0 <= ioi <= 2400.0]
        if len(usable) < 2:
            return
        best_bpm = 0.0
        best_score = -1e9
        for bpm in range(45, 201):
            beat_ms = 60000.0 / bpm
            fit = 0.0
            for ioi in usable:
                ratio = ioi / beat_ms
                nearest = min(
                    self._SUBDIVISIONS,
                    key=lambda value: abs(math.log(max(1e-4, ratio) / value)),
                )
                error = abs(math.log(max(1e-4, ratio) / nearest))
                fit += math.exp(-error * 9.0)
            fit /= len(usable)
            reference = self.bpm if self.bpm > 0 else 110.0
            continuity = abs(math.log(bpm / reference))
            score = fit - continuity * (0.055 if self.bpm > 0 else 0.025)
            if score > best_score:
                best_score = score
                best_bpm = float(bpm)
        if best_bpm <= 0:
            return
        self.bpm = best_bpm if self.bpm <= 0 else self.bpm * 0.72 + best_bpm * 0.28
        sample_factor = min(1.0, len(usable) / 10.0)
        self.bpm_confidence = max(0.0, min(1.0, best_score * sample_factor))

    def _rhythm_bin(self, ioi_ms: float) -> int:
        if self.bpm <= 0:
            if ioi_ms < 140.0:
                return 0
            if ioi_ms < 260.0:
                return 1
            if ioi_ms < 430.0:
                return 2
            if ioi_ms < 720.0:
                return 4
            return 6
        return self._nearest_rhythm_bin(ioi_ms / (60000.0 / self.bpm))

    def predict(self) -> SessionPrediction:
        if not self.notes or not self.tokens:
            return SessionPrediction()
        for order in range(min(self._MAX_ORDER, len(self.tokens)), 0, -1):
            context = tuple(self.tokens[-order:])
            choices = self._prediction_choices(context)
            if not choices:
                continue
            total = sum(choices.values())
            target, support = max(choices.items(), key=lambda item: item[1])
            dominance = support / max(1e-6, total)
            # One full previous occurrence is already useful in a short F4
            # Session; waiting for two exact repetitions made the prior arrive
            # near the end of real songs.
            evidence = min(1.0, total / 1.5)
            order_factor = min(1.0, 0.48 + order * 0.10)
            accuracy_samples = self.prediction_hits + self.prediction_misses
            accuracy = (
                (self.prediction_hits + 1.5) / (accuracy_samples + 3.0)
                if accuracy_samples
                else 0.62
            )
            confidence = dominance * evidence * order_factor * (0.72 + accuracy * 0.28)
            predicted_note = self.notes[-1] + target[0]
            if predicted_note < 0 or predicted_note >= NOTE_COUNT:
                continue
            beat_ms = 60000.0 / self.bpm if self.bpm > 0 else 0.0
            ioi_ms = beat_ms * self._SUBDIVISIONS[target[1]] if beat_ms > 0 else 0.0
            return SessionPrediction(
                note=predicted_note,
                confidence=max(0.0, min(1.0, confidence)),
                ioi_ms=ioi_ms,
                order=order,
            )
        return SessionPrediction()

    def _prediction_choices(
        self, context: tuple[tuple[int, int], ...]
    ) -> dict[tuple[int, int], float]:
        """Return exact choices plus a conservative rhythm-jitter backoff.

        Exact rhythm-bin contexts almost never repeat in captured performances:
        a human 1/2-beat IOI routinely lands in either adjacent bin.  Matching
        the interval contour exactly while allowing one rhythm bin of movement
        lets a repeated phrase become useful without accepting unrelated notes.
        """

        exact = self.transitions.get(context)
        if exact:
            return exact
        if len(context) < 2:
            return exact or {}
        combined: dict[tuple[int, int], float] = defaultdict(float)
        for stored_context, choices in self.transitions.items():
            if len(stored_context) != len(context) or stored_context == context:
                continue
            if all(
                live_interval == stored_interval
                and abs(live_rhythm - stored_rhythm) <= 1
                for (live_interval, live_rhythm), (stored_interval, stored_rhythm)
                in zip(context, stored_context)
            ):
                for target, support in choices.items():
                    combined[target] += support * 0.72
        return dict(combined)

    def observe(
        self,
        note: int,
        event_time_ms: float,
        confidence: float,
        attack: float,
    ) -> bool:
        if (
            note < 0
            or note >= NOTE_COUNT
            or confidence < self._MIN_LEARN_CONFIDENCE
            or attack < self._MIN_LEARN_ATTACK
        ):
            self.rejected_events += 1
            return False

        pending_prediction = self.predict()
        if pending_prediction.note >= 0 and pending_prediction.confidence >= 0.34:
            if pending_prediction.note == note:
                self.prediction_hits += 1
                if pending_prediction.order >= 2:
                    self.repeat_hits += 1
            else:
                self.prediction_misses += 1

        if self.notes:
            ioi_ms = event_time_ms - self.event_times_ms[-1]
            if ioi_ms <= 0.0:
                self.rejected_events += 1
                return False
            if ioi_ms > 4000.0:
                # A long musical rest starts a new phrase context. Keep the
                # learned transition bank, but never let the pre-rest anchor
                # make every later event look like another invalid long IOI.
                self.tokens = []
                self.notes.append(int(note))
                self.event_times_ms.append(float(event_time_ms))
                self.learned_events += 1
                if len(self.notes) > 512:
                    self.notes = self.notes[-256:]
                    self.event_times_ms = self.event_times_ms[-256:]
                    self.iois_ms = self.iois_ms[-255:]
                return True
            self.iois_ms.append(ioi_ms)
            self._update_tempo()
            token = (note - self.notes[-1], self._rhythm_bin(ioi_ms))
            old_tokens = tuple(self.tokens)
            for order in range(1, min(self._MAX_ORDER, len(old_tokens)) + 1):
                context = old_tokens[-order:]
                choices = self.transitions[context]
                for target in tuple(choices):
                    choices[target] *= 0.985
                    if choices[target] < 0.05:
                        del choices[target]
                choices[token] = choices.get(token, 0.0) + 1.0
            self.tokens.append(token)
        self.notes.append(int(note))
        self.event_times_ms.append(float(event_time_ms))
        self.learned_events += 1
        if len(self.notes) > 512:
            self.notes = self.notes[-256:]
            self.event_times_ms = self.event_times_ms[-256:]
            self.iois_ms = self.iois_ms[-255:]
            self.tokens = self.tokens[-255:]
        return True

    def hold_ms(self) -> float:
        prediction = self.predict()
        if prediction.ioi_ms > 0 and prediction.confidence >= 0.32:
            basis = prediction.ioi_ms
        elif self.iois_ms:
            recent = sorted(self.iois_ms[-8:])
            basis = recent[len(recent) // 2]
        elif self.bpm > 0:
            basis = (60000.0 / self.bpm) * 0.5
        else:
            return 210.0
        return max(75.0, min(520.0, basis * 0.74))

    def snapshot(
        self,
        cluster_drops: int,
        rapid_drops: int = 0,
        separated_events: int = 0,
    ) -> dict[str, float | int]:
        prediction = self.predict()
        return {
            "bpm": self.bpm,
            "bpm_confidence": self.bpm_confidence,
            "predicted_note": prediction.note,
            "prediction_confidence": prediction.confidence,
            "prediction_order": prediction.order,
            "learned_events": self.learned_events,
            "rejected_events": self.rejected_events,
            "repeat_hits": self.repeat_hits,
            "cluster_drops": cluster_drops,
            "rapid_drops": rapid_drops,
            "separated_events": separated_events,
            "hold_ms": self.hold_ms(),
            "prior_applied": self.last_applied_prior,
        }


def load_runtime_manifest(path: Path, instrument: str) -> RuntimeModel:
    manifest = json.loads(path.read_text(encoding="utf-8"))
    if manifest.get("format") != 1 or manifest.get("feature_dim") != FEATURE_DIM:
        raise ValueError("unsupported follower runtime manifest")
    record = manifest["models"].get(instrument)
    if record is None:
        raise ValueError(f"model is unavailable for {instrument}")
    model_path = path.parent / record["file"]
    actual_hash = sha256_file(model_path)
    expected_hash = str(record["sha256"]).lower()
    if actual_hash.lower() != expected_hash:
        raise ValueError(f"model hash mismatch: {instrument}")
    return RuntimeModel(
        instrument=instrument,
        path=model_path,
        sha256=actual_hash,
        threshold=float(record.get("threshold", DEFAULT_THRESHOLD)),
        hidden_layers=int(record["hidden_layers"]),
        hidden_dim=int(record["hidden_dim"]),
    )


class StreamingResampler:
    """Low-delay mono 48k/16k converter for 10ms WASAPI packets."""

    def __init__(self, input_rate: int) -> None:
        self.input_rate = int(input_rate)
        self.filter_state: np.ndarray | None = None
        self.taps: np.ndarray | None = None
        self.linear_phase = 0.0
        self.linear_previous = 0.0
        if self.input_rate == 48_000:
            # Equivalent to scipy.signal.firwin(63, 0.30), kept here so the
            # standalone follower does not have to ship the large SciPy wheel.
            positions = np.arange(63, dtype=np.float64) - 31.0
            taps = 0.30 * np.sinc(0.30 * positions) * np.hamming(63)
            taps /= np.sum(taps)
            self.taps = taps.astype(np.float32)
            self.filter_state = np.zeros(self.taps.size - 1, dtype=np.float32)
        elif self.input_rate != SAMPLE_RATE:
            self.linear_step = self.input_rate / SAMPLE_RATE

    def process(self, samples: np.ndarray) -> np.ndarray:
        samples = np.asarray(samples, dtype=np.float32)
        if self.input_rate == SAMPLE_RATE:
            return samples
        if self.input_rate == 48_000:
            assert self.taps is not None and self.filter_state is not None
            joined = np.concatenate((self.filter_state, samples))
            filtered = np.convolve(joined, self.taps, mode="valid")
            self.filter_state = joined[-(self.taps.size - 1) :]
            return filtered[2::3].astype(np.float32, copy=False)
        # Other shared-mode rates are uncommon. Stateful interpolation keeps
        # continuity and is safer than independently resampling every packet.
        joined = np.concatenate(([self.linear_previous], samples))
        positions = np.arange(self.linear_phase, samples.size, self.linear_step)
        output = np.interp(positions + 1.0, np.arange(joined.size), joined).astype(np.float32)
        if positions.size:
            self.linear_phase = float(positions[-1] + self.linear_step - samples.size)
        self.linear_previous = float(samples[-1]) if samples.size else self.linear_previous
        return output


class CausalEventDecoder:
    def __init__(self, threshold: float) -> None:
        self.threshold = float(threshold)
        self.release = self.threshold * 0.58
        self.armed = np.ones(NOTE_COUNT, dtype=bool)
        self.last_event_frame = np.full(NOTE_COUNT, -10_000, dtype=np.int64)
        self.frame = 0
        self.global_armed = True
        self.global_event_frame = -10_000
        self.global_event_mask = 0
        self.global_valley_attack = 1.0
        self.previous_attack = 0.0
        self.global_release_frames = 0
        self.cluster_drop_count = 0
        self.rapid_drop_count = 0
        self.separated_event_count = 0
        self.last_melody_note = -1
        self.last_emitted_frame = -10_000
        self.last_interval = 0
        self.last_decision_source = 0
        self.last_drop: tuple[str, int, float, float, int] | None = None

    @staticmethod
    def _continuity_bonus(previous: int, candidate: int) -> float:
        if previous < 0:
            return 0.0
        distance = abs(candidate - previous)
        if distance == 0:
            return 0.025
        if distance <= 2:
            return 0.055
        if distance <= 4:
            return 0.025
        if distance % 7 == 0:
            # Same-degree candidates one or two octaves apart are the most
            # common live failure: an overtone narrowly beats the fundamental.
            # Only bias an acoustically ambiguous choice, never a clear leap.
            return -0.040
        if distance >= 10:
            return -0.035
        return 0.0

    def push(
        self,
        attack_logits: np.ndarray,
        pitch_logits: np.ndarray,
        retrigger_logits: np.ndarray,
        melody_logits: np.ndarray,
        suppressed: np.ndarray | None = None,
        session_prediction: SessionPrediction | None = None,
        score_guide: ScoreGuide | None = None,
        acoustic_evidence: AcousticEvidence | None = None,
    ) -> tuple[
        int,
        int,
        float,
        float,
        int,
        tuple[int, ...],
        tuple[float, ...],
        float,
        int,
    ] | None:
        self.last_drop = None
        attack = float(1.0 / (1.0 + np.exp(-float(attack_logits.reshape(-1)[0]))))
        pitch = 1.0 / (1.0 + np.exp(-np.asarray(pitch_logits).reshape(NOTE_COUNT)))
        retrigger = 1.0 / (1.0 + np.exp(-np.asarray(retrigger_logits).reshape(NOTE_COUNT)))
        melody = 1.0 / (1.0 + np.exp(-np.asarray(melody_logits).reshape(NOTE_COUNT)))
        probabilities = attack * pitch
        triggered: list[int] = []
        score_rescued = False
        armed_at_frame_start = self.armed.copy()
        for note, probability in enumerate(probabilities):
            if suppressed is not None and suppressed[note]:
                # A key Domiso just sent will re-enter WASAPI as game audio.
                # Disarm it here, before event creation, so the tail cannot
                # recursively turn one followed note into repeated key presses.
                self.armed[note] = False
                # With a calibrated reference, suppression is temporary while
                # acquiring its waveform. It is not a new musical event every
                # 10ms: keep the last real onset time so a peer repeat can pass
                # as soon as the reference has been verified and cancelled.
                if acoustic_evidence is None:
                    self.last_event_frame[note] = self.frame
                continue
            if not self.armed[note]:
                if probability <= self.release:
                    self.armed[note] = True
                elif (
                    attack >= 0.74
                    and probability >= self.threshold * 0.92
                    and retrigger[note] >= 0.84
                    and self.frame - self.last_event_frame[note] >= 6
                ):
                    # Overlapping one-shot tails can keep pitch energy high for
                    # hundreds of milliseconds. A repeated key is valid only
                    # with a new global attack plus strong retrigger evidence;
                    # tail energy alone must never create machine-gun taps.
                    triggered.append(note)
                    self.last_event_frame[note] = self.frame
                continue
            if probability >= self.threshold and self.frame - self.last_event_frame[note] >= 4:
                triggered.append(note)
                self.last_event_frame[note] = self.frame
                self.armed[note] = False

        # Voice A enters before the final note decision, but it still cannot own
        # an onset.  A rescue requires a strong causal attack, a substantial
        # posterior for the exact guided key, and that key to be within 10% of
        # the strongest live key.  Clear variations and acoustically absent TXT
        # notes therefore remain untouched.
        guide_note = score_guide.note if score_guide is not None else -1
        guide_confidence = (
            score_guide.confidence if score_guide is not None else 0.0
        )
        guide_valid = (
            0 <= guide_note < NOTE_COUNT
            and guide_confidence >= 0.64
            and (suppressed is None or not suppressed[guide_note])
        )
        if guide_valid and guide_note not in triggered:
            live_probabilities = [
                float(probabilities[note])
                for note in range(NOTE_COUNT)
                if (suppressed is None or not suppressed[note])
            ]
            strongest_live = max(live_probabilities, default=0.0)
            guide_probability = float(probabilities[guide_note])
            guide_melody = float(melody[guide_note])
            score_rescued = (
                self.global_armed
                and bool(armed_at_frame_start[guide_note])
                and self.frame - self.last_event_frame[guide_note] >= 4
                and attack >= 0.72
                and guide_probability >= self.threshold * 0.68
                and strongest_live - guide_probability <= 0.10
                and guide_melody >= 0.38
            )
            if score_rescued:
                triggered.append(guide_note)
                self.last_event_frame[guide_note] = self.frame
                self.armed[guide_note] = False
        renewed_attack = False
        separated_attack = False
        if self.global_armed:
            allow_event = bool(triggered)
        else:
            self.global_valley_attack = min(self.global_valley_attack, attack)
            if attack <= max(0.30, self.threshold * 0.68):
                self.global_release_frames += 1
            else:
                self.global_release_frames = 0
            if self.global_release_frames >= 1:
                self.global_armed = True
            renewed_attack = (
                bool(triggered)
                and self.frame - self.global_event_frame >= 3
                and attack >= 0.72
                and max(float(retrigger[note]) for note in triggered) >= 0.78
                and (
                    attack >= self.global_valley_attack + 0.16
                    or attack >= self.previous_attack + 0.10
                )
            )
            # After 50 ms, a strong new pitch attack is allowed even when long
            # one-shot tails keep the global attack head above its deep release
            # threshold. This is deliberately stricter than the ordinary
            # release/retrigger paths: a changing overtone must not turn one
            # attack into a fabricated fast melody.
            separated_attack = (
                bool(triggered)
                and self.frame - self.global_event_frame >= 5
                and attack >= 0.84
                and any(not (self.global_event_mask & (1 << note)) for note in triggered)
                and max(float(probabilities[note]) for note in triggered)
                >= self.threshold * 1.12
                and max(float(melody[note]) for note in triggered) >= 0.54
            )
            allow_event = bool(triggered) and (
                self.global_armed or renewed_attack or separated_attack
            )
            if triggered and not allow_event:
                # Pitch heads can cross on adjacent frames of one chord. Those
                # crossings belong to the existing acoustic attack rather than
                # a fabricated 10-30 ms melody run.
                self.cluster_drop_count += 1
                drop_note = max(triggered, key=lambda note: probabilities[note])
                self.last_drop = (
                    "cluster",
                    int(drop_note),
                    float(probabilities[drop_note]),
                    attack,
                    self.frame,
                )
        self.previous_attack = attack
        self.frame += 1
        if not triggered:
            return None
        if not allow_event:
            return None
        self.global_armed = False
        self.global_event_frame = self.frame - 1
        self.global_valley_attack = attack
        self.global_release_frames = 0
        note_mask = sum(1 << note for note in triggered)
        self.global_event_mask = note_mask
        if separated_attack and not renewed_attack:
            self.separated_event_count += 1
        # Preserve near-threshold alternatives.  The strict triggered mask still
        # owns onset creation, while these candidates give Session/TXT/contour
        # logic room to resolve a chord or a slightly weaker melody head.
        candidate_floor = self.threshold * 0.68
        eligible = [
            note
            for note in range(NOTE_COUNT)
            if (suppressed is None or not suppressed[note])
            and (armed_at_frame_start[note] or note in triggered)
            and probabilities[note] >= candidate_floor
        ]
        acoustic_scores = {
            note: float(
                probabilities[note] * 0.68
                + (melody[note] * pitch[note]) * 0.32
            )
            for note in eligible
        }
        acoustic_order = sorted(
            eligible, key=acoustic_scores.__getitem__, reverse=True
        )
        candidates = list(dict.fromkeys((*triggered, *acoustic_order[:4])))
        if not candidates:
            candidates = list(triggered)

        baseline = max(candidates, key=acoustic_scores.__getitem__)
        fused_scores = dict(acoustic_scores)
        ambiguous_acoustic = len(candidates) > 1 and (
            acoustic_scores[baseline]
            - sorted(acoustic_scores[note] for note in candidates)[-2]
            < 0.13
        )
        if ambiguous_acoustic:
            for note in candidates:
                fused_scores[note] += self._continuity_bonus(
                    self.last_melody_note, note
                )
                # Template evidence only resolves an existing live candidate;
                # it cannot invent an onset or override a clear model decision.
                if acoustic_evidence is not None and acoustic_evidence.spectral_fit >= 0.55:
                    fused_scores[note] += min(
                        0.07, float(acoustic_evidence.note_confidence[note]) * 0.10
                    )

        score_supported = False
        if (
            guide_valid
            and guide_note in fused_scores
            and (score_rescued or ambiguous_acoustic)
        ):
            score_supported = True
            fused_scores[guide_note] += min(0.14, guide_confidence * 0.14)

        session_supported = False
        if (
            session_prediction is not None
            and session_prediction.note in fused_scores
            and session_prediction.confidence >= 0.28
        ):
            session_supported = True
            order_scale = 1.0 if session_prediction.order >= 2 else 0.72
            fused_scores[session_prediction.note] += min(
                0.18,
                session_prediction.confidence * 0.18 * order_scale,
            )

        ranked = sorted(candidates, key=fused_scores.__getitem__, reverse=True)[:4]
        melody_note = ranked[0]
        runner_up = fused_scores[ranked[1]] if len(ranked) > 1 else 0.0
        decision_margin = max(0.0, fused_scores[melody_note] - runner_up)
        source = 0
        if score_supported and melody_note == guide_note and (
            score_rescued or melody_note != baseline
        ):
            source = 3
        elif melody_note != baseline:
            if session_supported and melody_note == session_prediction.note:
                source = 2
            else:
                source = 1
        confidence = float(probabilities[melody_note])

        # During a fast passage the acoustic model occasionally promotes a
        # changing overtone as the only pitch candidate.  It looks decisive
        # because there is no runner-up, but produces a conspicuous random leap
        # or zig-zag. Keep stepwise motion and genuinely strong attacks causal;
        # consume only low-confidence, acoustic-only discontinuities so they
        # cannot machine-gun or teach the Session memory a false phrase.
        event_frame = self.frame - 1
        rapid_gap_frames = event_frame - self.last_emitted_frame
        interval = (
            melody_note - self.last_melody_note
            if self.last_melody_note >= 0
            else 0
        )
        rapid_event = 0 < rapid_gap_frames <= 16
        rapid_reversal = self.last_interval != 0 and interval * self.last_interval < 0
        chaotic_jump = abs(interval) >= 8 or (
            abs(interval) >= 5 and rapid_reversal
        )
        weak_acoustic_only = source == 0 and confidence < 0.57
        if rapid_event and chaotic_jump and weak_acoustic_only:
            self.rapid_drop_count += 1
            self.last_drop = (
                "rapid",
                int(melody_note),
                confidence,
                attack,
                event_frame,
            )
            return None

        self.last_decision_source = source
        if self.last_melody_note >= 0 and interval != 0:
            self.last_interval = interval
        self.last_melody_note = melody_note
        self.last_emitted_frame = event_frame
        candidate_mask = sum(1 << note for note in ranked)
        candidate_probabilities = tuple(float(probabilities[note]) for note in ranked)
        return (
            note_mask,
            melody_note,
            confidence,
            attack,
            candidate_mask,
            tuple(ranked),
            candidate_probabilities,
            decision_margin,
            source,
        )


class FollowerInference:
    def __init__(self, model: RuntimeModel, *, acoustic_bank: TemplateBank | None = None,
                 echo_config: EchoConfig | None = None,
                 self_calibration: SelfCalibration | None = None) -> None:
        if self_calibration is not None and acoustic_bank is None:
            raise ValueError("own calibration requires an acoustic template bank")
        self.model = model
        self.features = StreamingNumpyFeatureExtractor()
        self.decoder = CausalEventDecoder(model.threshold)
        self.memory = SessionMelodyMemory()
        self.frame_index = 0
        self.last_session_state = self.memory.snapshot(0)
        self.session = ort.InferenceSession(
            str(model.path),
            providers=["CPUExecutionProvider"],
            sess_options=self._session_options(),
        )
        self.hidden = np.zeros(
            (model.hidden_layers, 1, model.hidden_dim), dtype=np.float32
        )
        self.acoustic = (StreamingAcousticFrontEnd(acoustic_bank, INSTRUMENTS.index(model.instrument))
                         if acoustic_bank is not None else None)
        self.echo = (OutputEchoTracker(acoustic_bank, INSTRUMENTS.index(model.instrument), echo_config,
                                      calibration=self_calibration)
                     if acoustic_bank is not None else None)
        self.last_acoustic_evidence = None
        self.last_echo_evidence = None
        self.last_onset_frame = -10_000
        self.last_onset_note = -1
        self._audio_history: list[dict] = []
        self._pending_echo_events: list[tuple[float, tuple]] = []
        self._ready_echo_events: list[tuple[float, tuple]] = []
        self._emitted_echo_events: list[tuple[float, int]] = []
        self.echo_event_drops = 0
        self.echo_probe_deferred = 0
        self.echo_probe_dropped = 0
        self.last_event_audio_ms = 0.0
        self._stream_first_end_ms: float | None = None
        self._pending_fallback: dict[float, tuple] = {}
        # Kept as a zero-valued compatibility diagnostic. PLAY never writes it.
        self._shadow_suppressed_until = np.zeros(NOTE_COUNT, dtype=np.float64)
        # An uncalibrated reference must not replace the existing recognizer
        # with silence. Keep an independent, unchanged decoder as fallback.
        self._shadow = FollowerInference(model) if acoustic_bank is not None else None

    def note_output(self, note: int, timestamp_ms: float, duration_ms: float,
                    instrument_index: int | None = None) -> None:
        """Timestamp and frame_end_ms share the audio clock, including offline replay."""
        if self.echo is not None:
            self.echo.note_output(note, timestamp_ms, duration_ms, instrument_index)
            # PLAY is a command receipt, not a rendered-audio acknowledgement.
            # Both recognizers stay open until actual waveform evidence exists.

    def reset_stream(self) -> None:
        """Discard timing-dependent state after a capture discontinuity."""
        self.features.reset()
        self.decoder = CausalEventDecoder(self.model.threshold)
        self.memory = SessionMelodyMemory()
        self.hidden.fill(0.0)
        self.frame_index = 0
        self.last_session_state = self.memory.snapshot(0)
        self.last_onset_frame = -10_000
        self.last_onset_note = -1
        self._audio_history.clear()
        self._pending_echo_events.clear()
        self._ready_echo_events.clear()
        self._emitted_echo_events.clear()
        self._pending_fallback.clear()
        self._shadow_suppressed_until.fill(0.0)
        self.last_acoustic_evidence = None
        self.last_echo_evidence = None
        self.last_event_audio_ms = 0.0
        self._stream_first_end_ms = None
        self.echo_event_drops = 0
        self.echo_probe_deferred = 0
        self.echo_probe_dropped = 0
        if self.acoustic is not None:
            self.acoustic.reset()
        if self.echo is not None:
            self.echo.reset()
        if self._shadow is not None:
            self._shadow.reset_stream()

    _FEATURE_STATE = ("buffer", "previous_harmonic", "previous_rms")
    _ACOUSTIC_STATE = ("buffer", "previous_magnitude", "previous_phase", "previous_phase_delta",
                       "previous_activation", "coefficients", "flux_baseline", "sample_end", "last_onset_sample")

    def _snapshot(self) -> dict:
        return {"hidden": self.hidden.copy(), "decoder": copy.deepcopy(self.decoder.__dict__),
                "features": {name: copy.copy(getattr(self.features, name)) for name in self._FEATURE_STATE},
                "acoustic": {name: copy.copy(getattr(self.acoustic, name)) for name in self._ACOUSTIC_STATE}}

    def _queue_echo_event(self, event_ms: float, event: tuple, now_ms: float) -> bool:
        """Keep a causal, ordered queue with one interpretation per attack.

        The 20 ms duplicate margin is below the decoder's supported repeat
        intervals. It must not become a 60–130 ms same-pitch blacklist.
        """
        if not 0.0 <= now_ms - event_ms <= 80.0:
            self.echo_event_drops += 1
            return False
        if self._emitted_echo_events and event_ms <= self._emitted_echo_events[-1][0] + 20.0:
            self.echo_event_drops += 1
            return False
        if any(abs(queued_ms - event_ms) <= 20.0 for queued_ms, _ in self._ready_echo_events):
            return False
        self._ready_echo_events.append((event_ms, event))
        self._ready_echo_events.sort(key=lambda item: item[0])
        return True

    def _take_echo_event(self, now_ms: float) -> tuple | None:
        # Backlogs and later repairs must not turn an old missed melody into a
        # catch-up burst, or publish notes out of their captured time order.
        while self._ready_echo_events:
            event_ms, event = self._ready_echo_events.pop(0)
            if (not 0.0 <= now_ms - event_ms <= 80.0
                    or (self._emitted_echo_events
                        and event_ms <= self._emitted_echo_events[-1][0] + 20.0)):
                self.echo_event_drops += 1
                continue
            self.last_event_audio_ms = event_ms
            self._emitted_echo_events.append((event_ms, event[1]))
            self._emitted_echo_events = self._emitted_echo_events[-64:]
            return event
        return None

    def _repair_echo_history(self, frame_end_ms: float) -> None:
        """Refresh recurrent state after calibrating a render reference.

        Only already captured audio is replayed, at most 200ms. Replay does not
        teach Session or create references. Independently calibrated own-only
        waveforms may recover a recently masked peer event, with an 80ms age
        bound and output-order/duplicate checks. An uncalibrated full fit may
        recover it only when its onset and gain also agree with the frozen
        early acoustic evidence. A PLAY receipt alone never permits recovery.
        This avoids a discontinuity where the model still remembers an own
        attack although the current waveform has already been cancelled.
        """
        new = [reference for reference in self.echo.references
               if reference.matched and reference.matched_at_ms == frame_end_ms]
        if not new or not self._audio_history:
            return
        onset_ms = min(reference.sent_ms if reference.joint_timing else reference.onset_ms for reference in new)
        indices = [i for i, item in enumerate(self._audio_history) if item["end_ms"] > onset_ms]
        if not indices:
            return
        selected = self._audio_history[indices[0]:]
        state = selected[0]["before"]
        self.hidden = state["hidden"].copy()
        self.decoder.__dict__ = copy.deepcopy(state["decoder"])
        for name, value in state["features"].items():
            setattr(self.features, name, copy.copy(value))
        for name, value in state["acoustic"].items():
            setattr(self.acoustic, name, copy.copy(value))
        repaired_events = []
        for item in selected:
            item["before"] = self._snapshot()
            residual, suppressed = self.echo.residual_at(item["raw"], item["end_ms"])
            if item.get("external_suppressed") is not None:
                suppressed = suppressed | item["external_suppressed"]
            evidence = self.acoustic.push(residual)
            feature = self.features.push(residual).reshape(1, 1, FEATURE_DIM)
            attack, pitch, _active, retrigger, melody, _instrument, self.hidden = self.session.run(
                None, {"features": feature, "hidden": self.hidden}
            )
            event = self.decoder.push(attack[0, -1], pitch[0, -1], retrigger[0, -1], melody[0, -1],
                                      suppressed, self.memory.predict(), item["score_guide"], evidence)
            if event is not None:
                repaired_events.append((item["end_ms"], event))
        remaining = []
        for pending_ms, pending in self._pending_echo_events:
            if pending_ms < selected[0]["end_ms"]:
                remaining.append((pending_ms, pending))
                continue
            corrected = next(((event_ms, candidate) for event_ms, candidate in repaired_events
                              if abs(event_ms - pending_ms) <= 10.0 and candidate[1] == pending[1]), None)
            if corrected is not None:
                self._queue_echo_event(*corrected, frame_end_ms)
            else:
                self.echo_event_drops += 1
                self.echo_probe_dropped += 1
            self._pending_fallback.pop(pending_ms, None)
        self._pending_echo_events = remaining
        if any(reference.calibrated or (
                reference.provisional_started_ms >= 0
                and abs(reference.onset_ms - reference.provisional_onset_ms) <= .125
                and abs(reference.gain - reference.provisional_gain)
                <= max(.001, reference.provisional_gain * .10)) for reference in new):
            for event_ms, candidate in repaired_events:
                self._queue_echo_event(event_ms, candidate, frame_end_ms)

    @staticmethod
    def _session_options() -> ort.SessionOptions:
        options = ort.SessionOptions()
        options.intra_op_num_threads = 1
        options.inter_op_num_threads = 1
        options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        return options

    def push(
        self,
        hop: np.ndarray,
        suppressed: np.ndarray | None = None,
        score_guide: ScoreGuide | None = None,
        *,
        frame_end_ms: float | None = None,
    ) -> tuple[tuple | None, float]:
        started_total = time.perf_counter_ns()
        evidence = None
        shadow_event = None
        if self.echo is not None:
            clock_ms = (self.frame_index + 1) * FRAME_MS if frame_end_ms is None else frame_end_ms
            if self._stream_first_end_ms is None:
                self._stream_first_end_ms = clock_ms
            raw_hop = np.asarray(hop, dtype=np.float32).copy()
            shadow_event, _ = self._shadow.push(raw_hop, suppressed, score_guide)
            self.last_echo_evidence = self.echo.push(hop, clock_ms)
            self._repair_echo_history(clock_ms)
            self._audio_history.append({"raw": raw_hop, "end_ms": clock_ms,
                                        "before": self._snapshot(), "score_guide": score_guide,
                                        "external_suppressed": None if suppressed is None else suppressed.copy()})
            self._audio_history = self._audio_history[-20:]
            hop = self.last_echo_evidence.residual
            # External masks are still honored; the host must supply PLAY
            # references instead of the old mask when this mode is enabled.
            echo_mask = self.last_echo_evidence.suppressed
            suppressed = echo_mask if suppressed is None else (suppressed | echo_mask)
        if self.acoustic is not None:
            evidence = self.acoustic.push(hop)
            self.last_acoustic_evidence = evidence
            if evidence.onset and evidence.spectral_fit >= 0.55:
                self.last_onset_frame = self.frame_index
                self.last_onset_note = int(np.argmax(evidence.note_confidence))
        feature = self.features.push(hop).reshape(1, 1, FEATURE_DIM)
        started = time.perf_counter_ns()
        attack, pitch, _active, retrigger, melody, _instrument, self.hidden = self.session.run(
            None, {"features": feature, "hidden": self.hidden}
        )
        inference_us = (time.perf_counter_ns() - started) / 1000.0
        # A spectral onset is evidence, never a reason to fabricate neural
        # attack confidence. Ringing game samples themselves have spectral
        # flux peaks; an early prototype boosting attack logits regressed FP.
        prediction = self.memory.predict()
        event = self.decoder.push(
            attack[0, -1], pitch[0, -1], retrigger[0, -1], melody[0, -1], suppressed,
            prediction, score_guide, evidence,
        )
        joint_candidate = (event is not None and self.echo is not None
                           and self.echo.try_joint_candidate(event[1], clock_ms))
        uncertain_own_attack = (event is not None and self.echo is not None
                                and (self.last_echo_evidence.acoustic_candidate or joint_candidate)
                                and self.echo.candidate_supports_note(event[1], clock_ms))
        if event is not None and self.echo is not None:
            residual_rms = float(np.sqrt(np.mean(np.square(hop), dtype=np.float64)))
            if (self.last_echo_evidence.matched_references > 0
                    and self.last_echo_evidence.removed_rms > 0.003
                    and residual_rms < 0.0003):
                # The recurrent/40ms feature window still remembers audio that
                # predates successful cancellation. A silent current residual
                # cannot be a new peer attack, including octave hallucinations.
                event = None
            elif uncertain_own_attack:
                # The heard waveform, not the PLAY alone, supports a possible
                # own attack. Briefly verify it before allowing a feedback loop.
                self._pending_echo_events.append((clock_ms, event))
                self._pending_fallback[clock_ms] = event
                self.echo_probe_deferred += 1
                # This is only a peer hypothesis for subsequent fitting, never
                # a second output or live subtraction. The observed own prefix
                # is explained first; any independent remainder can establish
                # a peer tail and let the full own fit finish through overlap.
                hypotheses = set(event[5])
                hypotheses.update(self.echo.residual_peer_hypotheses(clock_ms))
                hypotheses.update(reference.note for reference in self.echo.references
                                  if not reference.matched and reference.provisional_started_ms >= 0
                                  and clock_ms <= reference.provisional_until_ms)
                for note in hypotheses:
                    self.echo.observe_peer(note, clock_ms)
                event = None
            else:
                self.last_event_audio_ms = clock_ms
        if self.echo is not None:
            keep = []
            for pending_ms, pending in self._pending_echo_events:
                if (pending_ms in self._pending_fallback
                        and clock_ms - pending_ms >= self.echo.config.provisional_hold_ms):
                    # A heard own-shaped attack may become inseparable from a
                    # simultaneous peer before the full fit completes. Replaying
                    # it as a key would feed that ambiguity back into the game.
                    # Drop this one acoustically supported candidate; there is
                    # no ongoing pitch mask and a later attack remains eligible.
                    self._pending_fallback.pop(pending_ms)
                    self.echo_event_drops += 1
                    self.echo_probe_dropped += 1
                elif clock_ms - pending_ms <= 80.0:
                    keep.append((pending_ms, pending))
                else:
                    self.echo_event_drops += 1
                    self.echo_probe_dropped += 1
            self._pending_echo_events = keep
            if event is not None:
                self._queue_echo_event(clock_ms, event, clock_ms)
                event = None
            event = self._take_echo_event(clock_ms)
            if event is not None:
                self.echo.observe_peer(event[1], self.last_event_audio_ms)
        self.memory.last_applied_prior = int(
            event is not None
            and event[8] == 2
        )
        if event is not None:
            # A score-owned weak event may be emitted, but it must not teach the
            # Session predictor the TXT's own answer.  Only independently
            # decoded acoustic/contour/Session events update phrase memory.
            if event[8] != 3:
                decision_confirmed = (
                    len(event[5]) == 1
                    or event[7] >= 0.045
                    or (
                        event[8] == 2
                        and prediction.confidence >= 0.55
                        and prediction.order >= 2
                    )
                )
                if decision_confirmed:
                    # Acoustic reference verification can briefly hold an event.
                    # Learn its captured rhythm, not the queue-release jitter.
                    event_time_ms = (self.last_event_audio_ms - self._stream_first_end_ms
                                     if self.echo is not None else self.frame_index * FRAME_MS)
                    self.memory.observe(
                        event[1], event_time_ms, event[2], event[3]
                    )
                else:
                    # Do not let an unresolved chord/voice choice teach the Session
                    # its own guess. It may still be emitted after the bounded AHK
                    # confirmation window, but it cannot poison later prediction.
                    self.memory.rejected_events += 1
        self.frame_index += 1
        self.last_session_state = self.memory.snapshot(
            self.decoder.cluster_drop_count,
            self.decoder.rapid_drop_count,
            self.decoder.separated_event_count,
        )
        if self.acoustic is not None:
            inference_us = (time.perf_counter_ns() - started_total) / 1000.0
        return event, inference_us


class UdpReporter:
    def __init__(self, host: str, port: int, token: str, instrument_index: int) -> None:
        self.address = (host, int(port))
        self.token = token
        self.instrument_index = instrument_index
        self.sequence = 0
        self.socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.socket.setblocking(False)
        self.suppressed_until = np.zeros(NOTE_COUNT, dtype=np.float64)
        self.score_guide = ScoreGuide()
        self.score_guide_until = 0.0
        self.output_commands: list[tuple[int, float, float]] = []
        self.prediction_commands: list[tuple[int, float, int]] = []
        self.memory_controls: list[tuple[int, bool, bool, bool]] = []
        self.invalid_output_commands = 0

    def send(self, kind: str, *fields: object) -> None:
        payload = "|".join((PROTOCOL, self.token, kind, *(str(field) for field in fields)))
        self.socket.sendto(payload.encode("ascii", errors="strict"), self.address)

    def ready(self, model: RuntimeModel, device_name: str, sample_rate: int) -> None:
        self.send("READY", self.instrument_index, sample_rate, model.sha256[:16], device_name.encode("utf-8").hex())

    def event(
        self,
        event: tuple,
        capture_ms: int,
        inference_us: float,
        session_state: dict[str, float | int],
    ) -> None:
        (
            note_mask,
            melody_note,
            confidence,
            attack,
            candidate_mask,
            candidate_notes,
            candidate_scores,
            decision_margin,
            decision_source,
        ) = event
        self.sequence += 1
        self.send(
            "EVENT",
            self.sequence,
            capture_ms,
            self.instrument_index,
            note_mask,
            melody_note,
            round(confidence * 1000),
            round(attack * 1000),
            round(inference_us),
            round(float(session_state["bpm"]) * 10),
            round(float(session_state["bpm_confidence"]) * 1000),
            int(session_state["predicted_note"]),
            round(float(session_state["prediction_confidence"]) * 1000),
            int(session_state["prediction_order"]),
            int(session_state["learned_events"]),
            int(session_state["rejected_events"]),
            int(session_state["repeat_hits"]),
            int(session_state["cluster_drops"]),
            round(float(session_state["hold_ms"])),
            int(session_state["prior_applied"]),
            candidate_mask,
            ",".join(str(note) for note in candidate_notes),
            ",".join(str(round(score * 1000)) for score in candidate_scores),
            round(decision_margin * 1000),
            decision_source,
            int(session_state["rapid_drops"]),
            int(session_state["separated_events"]),
        )

    def status(self, packets: int, frames: int, inference_us: float, *,
               rms: float | None = None, timing_quality: str = "", dropped: int = 0,
               echo_matched: int = 0, echo_unmatched: int = 0,
               echo_probe_deferred: int | None = None,
               echo_probe_dropped: int | None = None) -> None:
        fields = [] if rms is None else [round(rms * 1_000_000), timing_quality,
                                         dropped, echo_matched, echo_unmatched]
        if rms is not None and echo_probe_deferred is not None and echo_probe_dropped is not None:
            fields.extend((int(echo_probe_deferred), int(echo_probe_dropped)))
        self.send("STATUS", packets, frames, round(inference_us), *fields)

    def drain_output_commands(self) -> list[tuple[int, float, float]]:
        commands, self.output_commands = self.output_commands, []
        return commands

    def drain_prediction_commands(self):
        commands, self.prediction_commands = self.prediction_commands, []
        return commands

    def drain_memory_controls(self):
        commands, self.memory_controls = self.memory_controls, []
        return commands

    def drop(
        self,
        reason: str,
        note: int,
        confidence: float,
        attack: float,
        frame: int,
    ) -> None:
        self.send(
            "DROP",
            reason,
            note,
            round(confidence * 1000),
            round(attack * 1000),
            frame,
        )

    def error(self, message: str) -> None:
        self.send("ERROR", message.encode("utf-8").hex())

    def poll_commands(self) -> tuple[np.ndarray, ScoreGuide]:
        while True:
            try:
                payload, _address = self.socket.recvfrom(1024)
            except BlockingIOError:
                break
            try:
                fields = payload.decode("ascii").split("|")
                if len(fields) < 3 or fields[:2] != [PROTOCOL, self.token]:
                    continue
                if fields[2] == "PLAY" and len(fields) >= 5:
                    note = int(fields[3])
                    duration_ms = float(fields[4])
                    if not 0 <= note < NOTE_COUNT or not math.isfinite(duration_ms):
                        continue
                    received_ms = time.perf_counter_ns() / 1_000_000.0
                    if len(fields) >= 7:
                        try:
                            sent_ms = float(fields[6])
                        except ValueError:
                            self.invalid_output_commands += 1
                            continue
                        if (not math.isfinite(sent_ms) or received_ms - sent_ms > 2000.0
                                or sent_ms - received_ms > 5.0):
                            # Explicit source time is evidence. A stale packet
                            # must never be relabelled as a freshly played key.
                            self.invalid_output_commands += 1
                            continue
                    else:
                        # Timestamp-free clients use the legacy receipt clock.
                        sent_ms = received_ms
                    self.output_commands.append((note, sent_ms, max(0.0, duration_ms)))
                    self.output_commands = self.output_commands[-128:]
                    if len(fields) >= 7:
                        output_sequence = int(fields[5])
                        if -2_000_000 < output_sequence < -1_000_000:
                            self.prediction_commands.append((note, sent_ms, -output_sequence - 1_000_000))
                            self.prediction_commands = self.prediction_commands[-32:]
                    # No command-derived pitch mask: a successful key send does
                    # not prove that the target game rendered an instrument.
                elif fields[2] == "MEMORY_CTL" and len(fields) >= 8:
                    epoch, focused, enabled, sync = map(int, fields[3:7])
                    control_ms = float(fields[7])
                    now_ms = time.perf_counter_ns() / 1_000_000.0
                    if (1 <= epoch <= 2_000_000_000 and focused in (0, 1)
                            and enabled in (0, 1) and sync in (0, 1)
                            and math.isfinite(control_ms) and -5 <= now_ms - control_ms <= 350):
                        self.memory_controls.append((epoch, bool(focused), bool(enabled), bool(sync)))
                        self.memory_controls = self.memory_controls[-8:]
                elif fields[2] == "GUIDE" and len(fields) >= 5:
                    note = int(fields[3])
                    confidence = max(0.0, min(1.0, float(fields[4]) / 1000.0))
                    ttl_ms = float(fields[5]) if len(fields) >= 6 else 90.0
                    if 0 <= note < NOTE_COUNT and confidence >= 0.01:
                        self.score_guide = ScoreGuide(note, confidence)
                        self.score_guide_until = time.monotonic() + max(
                            0.03, min(0.16, ttl_ms / 1000.0)
                        )
                    else:
                        self.score_guide = ScoreGuide()
                        self.score_guide_until = 0.0
            except (UnicodeDecodeError, ValueError):
                continue
        now = time.monotonic()
        if now > self.score_guide_until:
            self.score_guide = ScoreGuide()
        return self.suppressed_until > now, self.score_guide


def run_loopback(model: RuntimeModel, reporter: UdpReporter, device_index: int | None,
                 template_bank: Path | None = None, self_instrument: str | None = None,
                 self_calibration: Path | None = None, joint_calibrated_echo: bool = False,
                 heard_memory: Path | None = None) -> int:
    if joint_calibrated_echo and (template_bank is None or self_calibration is None):
        raise ValueError("--joint-calibrated-echo requires --template-bank and --self-calibration")
    if template_bank is not None:
        from .reference_capture import run_reference_loopback
        return run_reference_loopback(model, reporter, device_index, template_bank, self_instrument, self_calibration,
                                      joint_calibrated_echo=joint_calibrated_echo, heard_memory=heard_memory)
    if heard_memory is not None:
        raise ValueError("--heard-memory requires --template-bank for verified own-sound timing")
    if self_calibration is not None:
        raise ValueError("--self-calibration requires --template-bank")
    import pyaudiowpatch as pyaudio

    inference = FollowerInference(model)
    pending = np.zeros(0, dtype=np.float32)
    packets = 0
    frames = 0
    inference_ema = 0.0
    with pyaudio.PyAudio() as audio:
        if device_index is None:
            device = audio.get_default_wasapi_loopback()
        else:
            device = audio.get_device_info_by_index(device_index)
            if not device.get("isLoopbackDevice"):
                raise ValueError(f"device {device_index} is not a WASAPI loopback endpoint")
        rate = int(round(float(device["defaultSampleRate"])))
        channels = int(device["maxInputChannels"])
        if channels < 1:
            raise ValueError("selected loopback endpoint has no input channels")
        resampler = StreamingResampler(rate)
        reporter.ready(model, str(device["name"]), rate)
        last_status = time.monotonic()
        stream = audio.open(
            format=pyaudio.paFloat32,
            channels=channels,
            rate=rate,
            input=True,
            input_device_index=int(device["index"]),
            frames_per_buffer=max(1, rate // 100),
        )
        try:
            while True:
                raw = stream.read(max(1, rate // 100), exception_on_overflow=False)
                packet = np.frombuffer(raw, dtype="<f4").reshape(-1, channels).mean(axis=1)
                packets += 1
                converted = resampler.process(packet)
                pending = np.concatenate((pending, converted))
                suppressed, score_guide = reporter.poll_commands()
                reporter.drain_output_commands()
                while pending.size >= HOP_SAMPLES:
                    hop = pending[:HOP_SAMPLES]
                    pending = pending[HOP_SAMPLES:]
                    event, inference_us = inference.push(hop, suppressed, score_guide)
                    frames += 1
                    inference_ema = inference_us if frames == 1 else inference_ema * 0.96 + inference_us * 0.04
                    if event is not None:
                        reporter.event(
                            event,
                            round(time.perf_counter_ns() / 1_000_000),
                            inference_us,
                            inference.last_session_state,
                        )
                    elif inference.decoder.last_drop is not None:
                        reporter.drop(*inference.decoder.last_drop)
                if time.monotonic() - last_status >= 1.0:
                    reporter.status(packets, frames, inference_ema)
                    last_status = time.monotonic()
        finally:
            stream.stop_stream()
            stream.close()


def main() -> int:
    parser = argparse.ArgumentParser(description="Domiso F4 causal follower runtime")
    parser.add_argument("--manifest", type=Path, default=None)
    parser.add_argument("--instrument", choices=INSTRUMENTS, required=True)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--token", required=True)
    parser.add_argument("--device-index", type=int, default=None)
    parser.add_argument("--template-bank", type=Path, default=None,
                        help="Opt in to experimental timbre/reference processing with an explicit NPZ bank")
    parser.add_argument("--self-instrument", choices=INSTRUMENTS, default=None,
                        help="Instrument rendered by our own keys; defaults to --instrument, not auto detection")
    parser.add_argument("--self-calibration", type=Path, default=None,
                        help="Independent own-only calibration profile JSON; never fitted from the duet")
    parser.add_argument("--joint-calibrated-echo", action="store_true",
                        help="Research opt-in: jointly align calibrated own and peer sounds; stale volume remains a known failure")
    parser.add_argument("--heard-memory", type=Path, default=None,
                        help="Local SQLite history of independently heard notes; no audio recordings")
    args = parser.parse_args()
    instrument_index = INSTRUMENTS.index(args.instrument)
    reporter = UdpReporter("127.0.0.1", args.port, args.token, instrument_index)
    try:
        if args.manifest is None:
            bundle_root = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
            manifest_path = bundle_root / "follower_models" / "manifest.json"
        else:
            manifest_path = args.manifest.resolve()
        model = load_runtime_manifest(manifest_path, args.instrument)
        if args.heard_memory is not None and not args.heard_memory.is_absolute():
            raise ValueError("--heard-memory must be an absolute local path")
        return run_loopback(model, reporter, args.device_index, args.template_bank,
                            args.self_instrument, args.self_calibration, args.joint_calibrated_echo,
                            args.heard_memory)
    except KeyboardInterrupt:
        return 0
    except Exception as exc:
        reporter.error(f"{type(exc).__name__}: {exc}")
        print(f"Follower runtime error: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
