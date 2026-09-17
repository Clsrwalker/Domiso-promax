from __future__ import annotations

import argparse
import json
import socket
from pathlib import Path

import numpy as np

from .common import HOP_SAMPLES, INSTRUMENTS, SAMPLE_RATE
from .dataset import SyntheticFollowerDataset
from .metrics import EventMetrics
from .runtime import (
    CausalEventDecoder,
    FollowerInference,
    ScoreGuide,
    SessionMelodyMemory,
    SessionPrediction,
    StreamingResampler,
    UdpReporter,
    load_runtime_manifest,
)


def test_resampler() -> dict[str, float]:
    source_rate = 48_000
    duration_seconds = 1.0
    samples = np.arange(round(source_rate * duration_seconds), dtype=np.float32)
    waveform = np.sin(2.0 * np.pi * 440.0 * samples / source_rate).astype(np.float32)
    converter = StreamingResampler(source_rate)
    chunks = [converter.process(chunk) for chunk in np.split(waveform, 100)]
    output = np.concatenate(chunks)
    if output.size != SAMPLE_RATE:
        raise AssertionError(f"48k streaming resampler produced {output.size} samples")
    # Ignore the causal FIR warm-up and verify that chunk boundaries do not
    # introduce discontinuities or shift the tone to another key.
    steady = output[128:]
    spectrum = np.abs(np.fft.rfft(steady * np.hanning(steady.size)))
    peak_hz = float(np.fft.rfftfreq(steady.size, 1.0 / SAMPLE_RATE)[int(np.argmax(spectrum))])
    if abs(peak_hz - 440.0) > 2.0:
        raise AssertionError(f"resampler peak is {peak_hz:.2f} Hz")
    return {"samples": int(output.size), "peak_hz": peak_hz}


def test_retrigger_guard() -> dict[str, int]:
    decoder = CausalEventDecoder(0.5)
    quiet = np.full(21, -10.0, dtype=np.float32)
    pitch = quiet.copy()
    pitch[7] = 4.0
    retrigger = quiet.copy()
    retrigger[7] = 4.0
    melody = pitch.copy()
    first = decoder.push(np.asarray([4.0]), pitch, quiet, melody)
    if first is None or first[1] != 7:
        raise AssertionError("initial attack was not decoded")
    tail_events = 0
    for _ in range(8):
        # Strong sustained pitch/retrigger energy without a renewed attack must
        # remain one note rather than becoming machine-gun repeats.
        if decoder.push(np.asarray([0.60]), pitch, retrigger, melody) is not None:
            tail_events += 1
    renewed = decoder.push(np.asarray([4.0]), pitch, retrigger, melody)
    if tail_events or renewed is None or renewed[1] != 7:
        raise AssertionError(
            f"retrigger guard failed: tail_events={tail_events}, renewed={renewed}"
        )
    return {"tail_events": tail_events, "renewed_note": int(renewed[1])}


def test_global_attack_cluster() -> dict[str, int]:
    decoder = CausalEventDecoder(0.5)
    quiet = np.full(21, -10.0, dtype=np.float32)
    first_pitch = quiet.copy()
    first_pitch[7] = 4.0
    first = decoder.push(np.asarray([4.0]), first_pitch, quiet, first_pitch)
    if first is None or first[1] != 7:
        raise AssertionError("cluster test did not decode its first pitch")

    # A second pitch head crossing one frame later is still the same acoustic
    # attack and must not become a fabricated rapid melody note.
    staggered_pitch = quiet.copy()
    staggered_pitch[9] = 4.0
    staggered = decoder.push(
        np.asarray([3.8]), staggered_pitch, quiet, staggered_pitch
    )
    if staggered is not None or decoder.cluster_drop_count != 1:
        raise AssertionError(
            "staggered pitch crossing escaped the global attack cluster"
        )

    # A real release followed by a new attack remains zero-lookahead causal.
    decoder.push(np.asarray([-4.0]), quiet, quiet, quiet)
    next_pitch = quiet.copy()
    next_pitch[10] = 4.0
    next_event = decoder.push(np.asarray([4.0]), next_pitch, quiet, next_pitch)
    if next_event is None or next_event[1] != 10:
        raise AssertionError("global attack cluster did not re-arm after release")

    tail_decoder = CausalEventDecoder(0.5)
    tail_decoder.push(np.asarray([4.0]), first_pitch, quiet, first_pitch)
    for _ in range(4):
        tail_decoder.push(np.asarray([3.0]), first_pitch, quiet, first_pitch)
    fast_pitch = quiet.copy()
    fast_pitch[11] = 4.0
    tail_event = tail_decoder.push(np.asarray([1.5]), fast_pitch, quiet, fast_pitch)
    if tail_event is not None:
        raise AssertionError("50ms sustained-tail pitch change escaped the cluster gate")

    fast_decoder = CausalEventDecoder(0.5)
    fast_decoder.push(np.asarray([4.0]), first_pitch, quiet, first_pitch)
    for _ in range(4):
        fast_decoder.push(np.asarray([3.0]), first_pitch, quiet, first_pitch)
    fast_event = fast_decoder.push(np.asarray([4.0]), fast_pitch, quiet, fast_pitch)
    if fast_event is None or fast_event[1] != 11:
        raise AssertionError("50ms strong new pitch was mistaken for a chord crossing")
    if fast_decoder.separated_event_count != 1:
        raise AssertionError("strong fast-path event was not diagnosed")
    return {"cluster_drops": decoder.cluster_drop_count, "next_note": next_event[1]}


def test_rapid_melody_guard() -> dict[str, int]:
    quiet = np.full(21, -10.0, dtype=np.float32)

    def pitch_at(note: int, logit: float = 4.0) -> np.ndarray:
        result = quiet.copy()
        result[note] = logit
        return result

    decoder = CausalEventDecoder(0.5)
    first_pitch = pitch_at(7)
    first = decoder.push(np.asarray([4.0]), first_pitch, quiet, first_pitch)
    decoder.push(np.asarray([-4.0]), quiet, quiet, quiet)
    second_pitch = pitch_at(9)
    second = decoder.push(np.asarray([4.0]), second_pitch, quiet, second_pitch)
    if first is None or second is None or [first[1], second[1]] != [7, 9]:
        raise AssertionError("fast stepwise source melody was not preserved")

    # The next frame contains only a weak acoustic candidate that reverses the
    # contour by seven notes. It is the characteristic fast-run random-note
    # failure, not evidence strong enough to rewrite what the player performed.
    decoder.push(np.asarray([-4.0]), quiet, quiet, quiet)
    false_pitch = pitch_at(2, 0.20)
    false_event = decoder.push(
        np.asarray([4.0]), false_pitch, quiet, false_pitch
    )
    if false_event is not None or decoder.rapid_drop_count != 1:
        raise AssertionError("low-confidence rapid zig-zag escaped the melody guard")

    # A weak but stepwise live note is still copied; the guard is not a general
    # smoothing filter and must not turn fast following into sparse playback.
    decoder.push(np.asarray([-4.0]), quiet, quiet, quiet)
    step_pitch = pitch_at(10, 0.45)
    step_event = decoder.push(np.asarray([4.0]), step_pitch, quiet, step_pitch)
    if step_event is None or step_event[1] != 10:
        raise AssertionError("rapid guard removed a real stepwise source note")

    # Likewise a highly confident octave-scale leap is copied exactly rather
    # than replaced with a locally convenient note.
    strong_decoder = CausalEventDecoder(0.5)
    strong_first_pitch = pitch_at(7)
    strong_decoder.push(
        np.asarray([4.0]), strong_first_pitch, quiet, strong_first_pitch
    )
    strong_decoder.push(np.asarray([-4.0]), quiet, quiet, quiet)
    strong_leap_pitch = pitch_at(17)
    strong_leap = strong_decoder.push(
        np.asarray([4.0]), strong_leap_pitch, quiet, strong_leap_pitch
    )
    if strong_leap is None or strong_leap[1] != 17:
        raise AssertionError("rapid guard altered a confident source leap")

    # When two same-degree octaves are both live and nearly tied, retain the
    # established octave instead of following a narrowly louder overtone.
    octave_decoder = CausalEventDecoder(0.5)
    octave_anchor = pitch_at(9)
    octave_decoder.push(
        np.asarray([4.0]), octave_anchor, quiet, octave_anchor
    )
    octave_decoder.push(np.asarray([-4.0]), quiet, quiet, quiet)
    octave_pair = quiet.copy()
    octave_pair[2] = 1.20
    octave_pair[9] = 1.10
    octave_event = octave_decoder.push(
        np.asarray([4.0]), octave_pair, quiet, octave_pair
    )
    if octave_event is None or octave_event[1] != 9 or octave_event[8] != 1:
        raise AssertionError("ambiguous overtone displaced the established octave")
    return {
        "rapid_drops": decoder.rapid_drop_count,
        "preserved_step": int(step_event[1]),
        "preserved_leap": int(strong_leap[1]),
        "octave_resolved": int(octave_event[1]),
    }


def test_session_melody_memory() -> dict[str, float | int]:
    memory = SessionMelodyMemory()
    phrase = [7, 9, 10, 9, 7, 9, 10, 9, 7, 9, 10, 9]
    now_ms = 0.0
    prediction_seen = False
    for note in phrase:
        prediction = memory.predict()
        if prediction.note == note and prediction.confidence >= 0.34:
            prediction_seen = True
        if not memory.observe(note, now_ms, 0.90, 0.90):
            raise AssertionError("high-confidence session event was not learned")
        now_ms += 250.0
    if not prediction_seen or memory.repeat_hits < 1:
        raise AssertionError("repeated phrase did not become predictable in-session")
    if not 45.0 <= memory.bpm <= 200.0 or memory.bpm_confidence <= 0.0:
        raise AssertionError("dynamic session tempo did not lock")

    learned_before = memory.learned_events
    if memory.observe(5, now_ms, 0.30, 0.90):
        raise AssertionError("low-confidence event contaminated session memory")
    if memory.learned_events != learned_before or memory.rejected_events < 1:
        raise AssertionError("session confidence filter counters are inconsistent")

    # A long rest starts a fresh phrase but does not poison all later learning.
    long_rest_memory = SessionMelodyMemory()
    long_rest_memory.observe(7, 0.0, 0.90, 0.90)
    if not long_rest_memory.observe(9, 5000.0, 0.90, 0.90):
        raise AssertionError("post-rest anchor was rejected instead of starting a phrase")
    if not long_rest_memory.observe(10, 5250.0, 0.90, 0.90):
        raise AssertionError("session did not resume learning after a long rest")
    if long_rest_memory.learned_events != 3:
        raise AssertionError("long-rest phrase boundary lost accepted events")

    # A prior absent from the acoustic candidate mask can never synthesize a key.
    decoder = CausalEventDecoder(0.5)
    quiet = np.full(21, -10.0, dtype=np.float32)
    pitch = quiet.copy()
    pitch[4] = 4.0
    event = decoder.push(
        np.asarray([4.0]),
        pitch,
        quiet,
        pitch,
        session_prediction=SessionPrediction(note=12, confidence=1.0, order=6),
    )
    if event is None or event[1] != 4 or event[0] != (1 << 4):
        raise AssertionError("session prior invented a pitch absent from live audio")

    weighted_decoder = CausalEventDecoder(0.5)
    chord = quiet.copy()
    chord[4] = 4.0
    chord[5] = 4.0
    melody = quiet.copy()
    melody[4] = 1.0
    melody[5] = 0.7
    weighted = weighted_decoder.push(
        np.asarray([4.0]),
        chord,
        quiet,
        melody,
        session_prediction=SessionPrediction(note=5, confidence=1.0, order=4),
    )
    if weighted is None or weighted[1] != 5:
        raise AssertionError("session phrase prior did not re-rank a live chord candidate")

    # The strict onset belongs to note 4, but note 5 still has substantial live
    # evidence just below the onset threshold. A strong repeated-phrase prior may
    # select it; a completely quiet prediction above proved that invention stays
    # impossible.
    near_decoder = CausalEventDecoder(0.5)
    near_pitch = quiet.copy()
    near_pitch[4] = 1.0
    near_pitch[5] = -0.05
    near_melody = quiet.copy()
    near_melody[4] = 0.0
    near_melody[5] = 4.0
    near = near_decoder.push(
        np.asarray([4.0]),
        near_pitch,
        quiet,
        near_melody,
        session_prediction=SessionPrediction(note=5, confidence=1.0, order=4),
    )
    if near is None or near[1] != 5 or not (near[4] & (1 << 5)):
        raise AssertionError("session could not recover an acoustically supported near-threshold note")
    if near[8] != 2:
        raise AssertionError("session-selected candidate was not diagnosed as Session-owned")

    # Adjacent rhythm bins preserve the same interval contour and should use the
    # tolerant phrase backoff instead of resetting learning on human timing jitter.
    jitter = SessionMelodyMemory()
    jitter_phrase = [7, 9, 10, 9, 7, 9, 10, 9, 7, 9, 10]
    jitter_iois = [250.0, 260.0, 245.0, 255.0, 390.0, 395.0, 385.0, 400.0, 250.0, 260.0, 245.0]
    jitter_time = 0.0
    for note, ioi in zip(jitter_phrase, jitter_iois):
        jitter.observe(note, jitter_time, 0.90, 0.90)
        jitter_time += ioi
    jitter_prediction = jitter.predict()
    if jitter_prediction.note < 0 or jitter_prediction.confidence <= 0.0:
        raise AssertionError("rhythm-jitter phrase backoff produced no prediction")
    return {
        "bpm": memory.bpm,
        "bpm_confidence": memory.bpm_confidence,
        "learned_events": memory.learned_events,
        "repeat_hits": memory.repeat_hits,
    }


def test_score_guide_soft_posterior() -> dict[str, float | int]:
    """Voice A may rescue/re-rank live evidence, but never invent an onset."""

    quiet = np.full(21, -10.0, dtype=np.float32)
    strong_attack = np.asarray([4.0], dtype=np.float32)
    quiet_attack = np.asarray([-4.0], dtype=np.float32)
    guide = ScoreGuide(note=5, confidence=0.86)

    # The exact guided key is just below the ordinary onset threshold. Without
    # a guide it is silent; with a strong real attack and melody evidence it is
    # promoted and explicitly diagnosed as score-owned (source 3).
    soft_pitch = quiet.copy()
    soft_pitch[5] = -0.05
    soft_melody = quiet.copy()
    soft_melody[5] = 1.0
    unguided = CausalEventDecoder(0.5).push(
        strong_attack, soft_pitch, quiet, soft_melody
    )
    guided = CausalEventDecoder(0.5).push(
        strong_attack, soft_pitch, quiet, soft_melody, score_guide=guide
    )
    if unguided is not None:
        raise AssertionError("near-threshold note crossed the ordinary onset gate")
    if guided is None or guided[1] != 5 or guided[8] != 3:
        raise AssertionError("Voice A did not rescue its supported soft posterior")

    # A score note with no acoustic posterior cannot create a key, even during a
    # strong unrelated attack. A clear live variation must also beat the guide.
    clear_pitch = quiet.copy()
    clear_pitch[4] = 4.0
    clear_melody = clear_pitch.copy()
    absent = CausalEventDecoder(0.5).push(
        strong_attack, clear_pitch, quiet, clear_melody, score_guide=guide
    )
    if absent is None or absent[1] != 4 or absent[8] == 3:
        raise AssertionError("Voice A displaced a clear live variation")

    # Pitch energy without a causal attack is a sustained tail, not a new note.
    no_attack = CausalEventDecoder(0.5).push(
        quiet_attack, soft_pitch, quiet, soft_melody, score_guide=guide
    )
    if no_attack is not None:
        raise AssertionError("Voice A invented an onset from tail pitch energy")

    # When two live chord heads are tied, the guide selects its real candidate.
    chord_pitch = quiet.copy()
    chord_pitch[4] = 1.0
    chord_pitch[5] = 1.0
    chord_melody = quiet.copy()
    chord_melody[4] = 0.8
    chord_melody[5] = 0.8
    chord = CausalEventDecoder(0.5).push(
        strong_attack, chord_pitch, quiet, chord_melody, score_guide=guide
    )
    if chord is None or chord[1] != 5 or chord[8] != 3:
        raise AssertionError("Voice A did not resolve a tied live chord candidate")

    return {
        "rescued_note": int(guided[1]),
        "rescued_probability": float(guided[2]),
        "clear_variation": int(absent[1]),
        "chord_melody": int(chord[1]),
    }


def test_udp_score_guide() -> dict[str, float | int]:
    receiver = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    reporter: UdpReporter | None = None
    try:
        receiver.bind(("127.0.0.1", 0))
        receiver.settimeout(1.0)
        reporter = UdpReporter("127.0.0.1", receiver.getsockname()[1], "guide-test", 0)
        reporter.status(0, 0, 0.0)
        _payload, reporter_address = receiver.recvfrom(1024)
        receiver.sendto(
            b"DML1|guide-test|GUIDE|9|810|80|1234", reporter_address
        )
        suppressed, guide = reporter.poll_commands()
        if bool(np.any(suppressed)) or guide.note != 9 or abs(guide.confidence - 0.81) > 1e-6:
            raise AssertionError("UDP Voice-A guide was not decoded")
        receiver.sendto(b"DML1|guide-test|GUIDE|-1|0|80|-1", reporter_address)
        _suppressed, cleared = reporter.poll_commands()
        if cleared.note != -1 or cleared.confidence != 0.0:
            raise AssertionError("UDP Voice-A guide did not clear")
        return {"guide_note": int(guide.note), "guide_confidence": guide.confidence}
    finally:
        if reporter is not None:
            reporter.socket.close()
        receiver.close()


def evaluate_instrument(
    manifest: Path,
    assets: Path,
    instrument_index: int,
    sequences: int,
) -> dict[str, float | int | str]:
    instrument = INSTRUMENTS[instrument_index]
    dataset = SyntheticFollowerDataset(
        assets,
        length=sequences,
        frames=192,
        seed=20260819,
        split="test",
        augment=True,
        forced_instrument=instrument_index,
    )
    metrics = EventMetrics()
    decision_latency_frames: list[int] = []
    inference_times: list[float] = []
    for sequence_index in range(sequences):
        audio, targets = dataset[sequence_index]
        follower = FollowerInference(load_runtime_manifest(manifest, instrument))
        predicted = np.zeros_like(targets["onset"].numpy(), dtype=bool)
        waveform = audio.numpy()
        for frame, offset in enumerate(range(0, waveform.size, HOP_SAMPLES)):
            event, inference_us = follower.push(waveform[offset : offset + HOP_SAMPLES])
            inference_times.append(inference_us)
            if event is None:
                continue
            note_mask = event[0]
            for note in range(predicted.shape[1]):
                if note_mask & (1 << note):
                    predicted[frame, note] = True
        target = targets["onset"].numpy() >= 0.99
        metrics.update(predicted, target, tolerance_frames=2)

        acoustic = targets["acoustic_onset"].numpy() >= 0.99
        for note in range(predicted.shape[1]):
            for predicted_frame in np.flatnonzero(predicted[:, note]):
                candidates = np.flatnonzero(acoustic[:, note])
                if candidates.size:
                    nearest = int(candidates[np.argmin(np.abs(candidates - predicted_frame))])
                    if abs(nearest - predicted_frame) <= 5:
                        decision_latency_frames.append(int(predicted_frame - nearest))
    result: dict[str, float | int | str] = {
        "instrument": instrument,
        "precision": metrics.precision,
        "recall": metrics.recall,
        "f1": metrics.f1,
        "tp": metrics.true_positive,
        "fp": metrics.false_positive,
        "fn": metrics.false_negative,
        "mean_inference_us": float(np.mean(inference_times)),
        "p99_inference_us": float(np.percentile(inference_times, 99)),
        "median_acoustic_latency_ms": float(np.median(decision_latency_frames) * 10.0),
    }
    if metrics.f1 < 0.72:
        raise AssertionError(f"streaming {instrument} F1 regressed to {metrics.f1:.4f}")
    if result["p99_inference_us"] > 5_000:
        raise AssertionError(f"streaming {instrument} inference is too slow")
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--assets", type=Path, required=True)
    parser.add_argument("--sequences", type=int, default=24)
    args = parser.parse_args()
    report = {
        "resampler": test_resampler(),
        "retrigger_guard": test_retrigger_guard(),
        "global_attack_cluster": test_global_attack_cluster(),
        "rapid_melody_guard": test_rapid_melody_guard(),
        "session_melody_memory": test_session_melody_memory(),
        "score_guide_soft_posterior": test_score_guide_soft_posterior(),
        "udp_score_guide": test_udp_score_guide(),
        "models": [
            evaluate_instrument(args.manifest, args.assets, index, args.sequences)
            for index in range(len(INSTRUMENTS))
        ],
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
