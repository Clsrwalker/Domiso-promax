"""Separate heard-phrase matching from decoding and one-note output proposals.

This controller never changes an EVENT, emits a key, or learns a predicted key.
Prediction targets are detector frame timestamps, not physical sound onsets.
"""
from __future__ import annotations

from collections import deque
from dataclasses import dataclass
import math
import statistics
import time


@dataclass
class Forecast:
    identity: int
    epoch: int
    anchor: int
    note: int
    target_ms: float
    send_ms: float
    expires_ms: float
    interval_ms: float
    reference: object | None = None
    sent_ms: float = 0.0
    last_render_notice_ms: float = -1e9


class HeardMemoryController:
    CONTROL_TTL_MS = 350.0
    DETECTOR_OFFSET_MS = 20.0  # Same estimate already used by the AHK EVENT bridge.

    def __init__(self, memory, reporter, *, clock_ms=None):
        self.memory = memory
        self.reporter = reporter
        self.clock_ms = clock_ms or (lambda: time.perf_counter_ns() / 1_000_000.0)
        self.epoch = 0
        self.focused = self.enabled = self.sync_enabled = False
        self.last_control_ms = -1e9
        self.last_state_ms = -1e9
        self.last_state_signature = None
        self.state = memory.tick(0.0)
        self.serial = 0
        self.pending: Forecast | None = None
        self.issued: dict[int, Forecast] = {}
        self.delays = deque(maxlen=8)
        self.seen_references: set[tuple[int, float]] = set()
        self.last_audio_ms = 0.0
        self.timed_out = False
        self.context_start_ms = self.clock_ms()

    def control(self, epoch: int, focused: bool, enabled: bool, sync: bool):
        if epoch < self.epoch or epoch < 1:
            return
        changed = (epoch != self.epoch or focused != self.focused or enabled != self.enabled
                   or self.timed_out)
        self.last_control_ms = self.clock_ms()
        self.timed_out = False
        if changed:
            self.cancel("controls")
            self.memory.reset_context(save=True)
            self.issued.clear()
            self.delays.clear()
            self.seen_references.clear()
            self.context_start_ms = self.clock_ms()
        if self.sync_enabled and not sync:
            self.cancel("disabled")
        self.epoch, self.focused, self.enabled, self.sync_enabled = epoch, focused, enabled, sync
        self.state = self.memory.tick(self.last_audio_ms)
        self.publish_state(force=True)

    def active(self) -> bool:
        return (self.focused and self.enabled
                and 0 <= self.clock_ms() - self.last_control_ms <= self.CONTROL_TTL_MS)

    def cancel(self, reason: str):
        if self.pending is not None:
            self.reporter.send("CANCEL", self.epoch, self.pending.identity, reason)
            self.pending = None

    def discontinuity(self):
        self.cancel("gap")
        self.reporter.send("CANCEL", self.epoch, 0, "gap")
        self.memory.reset_context(save=True)
        self.state = self.memory.tick(self.last_audio_ms)
        self.issued.clear()
        self.delays.clear()
        self.seen_references.clear()
        self.context_start_ms = self.clock_ms()
        self.publish_state(force=True)

    def own_delay_ms(self) -> float | None:
        recent = [delay for at, delay in self.delays if self.last_audio_ms - at <= 10000.0]
        if len(recent) < 3:
            return None
        median = statistics.median(recent)
        if not 5 <= median <= 140 or max(abs(delay - median) for delay in recent) > 10:
            return None
        return median

    def _collect_render_evidence(self, inference, audio_ms: float):
        echo = getattr(inference, "echo", None)
        if echo is None:
            return
        for reference in echo.references:
            key = (reference.note, reference.sent_ms)
            if not reference.matched or key in self.seen_references:
                continue
            self.seen_references.add(key)
            prefix_consistent = (reference.provisional_started_ms >= 0
                                 and abs(reference.gain - reference.provisional_gain)
                                 <= max(.001, reference.provisional_gain * .10))
            if (reference.correlation >= .95 and (reference.calibrated or prefix_consistent)
                    and reference.sent_ms >= self.context_start_ms):
                self.delays.append((audio_ms, reference.onset_ms - reference.sent_ms))
        if len(self.seen_references) > 128:
            self.seen_references = {(r.note, r.sent_ms) for r in echo.references if r.matched}
        for forecast in list(self.issued.values()):
            reference = forecast.reference
            if reference is None or forecast.epoch != self.epoch:
                continue
            stage, onset, until = 0, 0.0, 0.0
            if reference.matched:
                stage, onset, until = 2, reference.onset_ms, forecast.target_ms + 120.0
            elif reference.provisional_started_ms >= 0 and audio_ms <= reference.provisional_until_ms:
                stage, onset, until = 1, reference.provisional_onset_ms, reference.provisional_until_ms
            if (stage and audio_ms <= until
                    and audio_ms - forecast.last_render_notice_ms >= 10.0):
                self.reporter.send("RENDER", self.epoch, forecast.identity, stage, forecast.note,
                                   round(forecast.sent_ms, 3), round(onset, 3), round(until, 3))
                forecast.last_render_notice_ms = audio_ms

    def output_ack(self, inference, note: int, sent_ms: float, forecast_id: int):
        """A PLAY associates a reference; it never acknowledges audible rendering."""
        forecast = self.issued.get(forecast_id)
        echo = getattr(inference, "echo", None)
        if (forecast is None or echo is None or forecast.epoch != self.epoch
                or forecast.note != note or forecast.reference is not None
                or not forecast.send_ms - 5 <= sent_ms <= forecast.target_ms + 250):
            return
        # Even a late executed proposal must not be fed back into saved music.
        # Only an on-time command is eligible for a render/duplicate receipt.
        forecast.sent_ms = sent_ms
        if abs(sent_ms - forecast.send_ms) > 35.0:
            return
        reference = next((r for r in reversed(echo.references)
                          if r.note == note and abs(r.sent_ms - sent_ms) < .01), None)
        if reference is not None:
            forecast.reference = reference
            forecast.sent_ms = sent_ms

    def observe(self, event: tuple, capture_ms: float, sequence: int, inference):
        if not self.active():
            return
        _, note, confidence, attack, _, candidates, _, margin, source = event
        independent = (source in (0, 1) and confidence >= .56 and attack >= .58
                       and (len(candidates) == 1 or margin >= .10))
        # A matching live event can advance the position, but a prediction's
        # neighbourhood cannot create a supposedly independent saved rendition.
        near_prediction = any(f.sent_ms > 0 and (abs(capture_ms - f.target_ms) <= 140.0
                                                or 0 <= capture_ms - f.sent_ms <= 250.0)
                              for f in self.issued.values())
        self.cancel("observation")
        self.state = self.memory.observe(note, capture_ms, confidence, attack,
                                         source=source if independent else 3,
                                         learn=not near_prediction)
        delay = self.own_delay_ms()
        now = self.clock_ms()
        state = self.state
        if (self.sync_enabled and independent and state.state == "locked"
                and not getattr(self.memory, "last_error", "")
                and delay is not None and state.confidence >= .90
                and state.timing_error_ms <= 18.0 and 0 <= state.next_note < 21
                and 140.0 <= state.ioi_ms <= 1200.0):
            target = state.target_audio_ms
            send_at = target - self.DETECTOR_OFFSET_MS - delay
            if math.isfinite(send_at) and 5.0 <= send_at - now <= 1200.0:
                self.serial += 1
                forecast = Forecast(self.serial, self.epoch, sequence, state.next_note,
                                    target, send_at, min(send_at + 12.0, target - self.DETECTOR_OFFSET_MS),
                                    state.ioi_ms)
                self.pending = forecast
                self.issued[forecast.identity] = forecast
                self.reporter.send("FORECAST", self.epoch, forecast.identity, sequence,
                                   forecast.note, round(target, 3), round(send_at, 3),
                                   round(forecast.expires_ms, 3), round(state.confidence * 1000),
                                   round(state.timing_error_ms, 3), state.phrase_id or "-",
                                   round(state.ioi_ms, 3))
        self.publish_state(force=True)

    def tick(self, inference, audio_ms: float | None = None):
        if audio_ms is not None:
            self.last_audio_ms = audio_ms
            if self.active():
                self._collect_render_evidence(inference, audio_ms)
        if not self.active():
            if not self.timed_out and self.clock_ms() - self.last_control_ms > self.CONTROL_TTL_MS:
                self.cancel("controls")
                self.reporter.send("CANCEL", self.epoch, 0, "controls")
                self.memory.reset_context(save=True)
                self.issued.clear()
                self.delays.clear()
                self.seen_references.clear()
                self.context_start_ms = self.clock_ms()
                self.timed_out = True
        self.state = self.memory.tick(self.last_audio_ms)
        if self.pending is not None and (
                self.state.state != "locked" or self.clock_ms() > self.pending.target_ms + 80.0):
            self.cancel("lost_match")
        self.issued = {key: value for key, value in self.issued.items()
                       if self.clock_ms() <= value.target_ms + 500.0}
        self.publish_state()

    def publish_state(self, *, force=False):
        state = self.state
        delay = self.own_delay_ms()
        status = state.state
        if not self.enabled:
            status, reason = "disabled", "disabled"
        elif not self.active():
            status, reason = "paused", "focus"
        elif getattr(self.memory, "last_error", ""):
            status, reason = "searching", "storage"
        elif state.state != "locked":
            reason = "no_match"
        elif not self.sync_enabled:
            reason = "disabled"
        elif delay is None:
            reason = "own_delay"
        elif state.confidence < .90 or state.timing_error_ms > 18 or not 140 <= state.ioi_ms <= 1200:
            reason = "timing"
        else:
            reason = "ready"
        fields = (self.epoch, state.revision, status, state.stored_phrases,
                  state.phrase_id or "-", state.matched_events,
                  round(state.confidence * 1000), round(state.timing_error_ms, 3),
                  state.next_note, round(state.target_audio_ms, 3), round(state.ioi_ms, 3),
                  int(reason == "ready"), round(self.DETECTOR_OFFSET_MS + delay, 3) if delay is not None else 0,
                  reason)
        now = self.clock_ms()
        if force or fields != self.last_state_signature or now - self.last_state_ms >= 250.0:
            self.reporter.send("MEMORY", *fields)
            self.last_state_signature, self.last_state_ms = fields, now

    def close(self):
        self.cancel("stop")
        self.memory.close()
