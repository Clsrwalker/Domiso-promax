from __future__ import annotations

from dataclasses import dataclass

import numpy as np


@dataclass
class EventMetrics:
    true_positive: int = 0
    false_positive: int = 0
    false_negative: int = 0

    @property
    def precision(self) -> float:
        return self.true_positive / max(1, self.true_positive + self.false_positive)

    @property
    def recall(self) -> float:
        return self.true_positive / max(1, self.true_positive + self.false_negative)

    @property
    def f1(self) -> float:
        return 2.0 * self.precision * self.recall / max(1e-9, self.precision + self.recall)

    def update(self, predicted: np.ndarray, target: np.ndarray, tolerance_frames: int = 2) -> None:
        if predicted.shape != target.shape:
            raise ValueError((predicted.shape, target.shape))
        for note in range(predicted.shape[1]):
            predicted_frames = list(np.flatnonzero(predicted[:, note]))
            target_frames = list(np.flatnonzero(target[:, note]))
            used: set[int] = set()
            for frame in predicted_frames:
                candidates = [
                    (abs(frame - target_frame), index)
                    for index, target_frame in enumerate(target_frames)
                    if index not in used and abs(frame - target_frame) <= tolerance_frames
                ]
                if candidates:
                    _, best = min(candidates)
                    used.add(best)
                    self.true_positive += 1
                else:
                    self.false_positive += 1
            self.false_negative += len(target_frames) - len(used)


def binary_onset_events(
    probabilities: np.ndarray,
    threshold: float,
    *,
    release_ratio: float = 0.58,
    refractory_frames: int = 4,
) -> np.ndarray:
    """Causal per-key Schmitt trigger used by both evaluation and runtime."""
    events = np.zeros(probabilities.shape, dtype=bool)
    armed = np.ones(probabilities.shape[1], dtype=bool)
    last_event = np.full(probabilities.shape[1], -10_000, dtype=np.int64)
    release = threshold * release_ratio
    for frame in range(probabilities.shape[0]):
        for note in range(probabilities.shape[1]):
            value = probabilities[frame, note]
            if not armed[note]:
                if value <= release:
                    armed[note] = True
                continue
            if value >= threshold and frame - last_event[note] >= refractory_frames:
                events[frame, note] = True
                last_event[note] = frame
                armed[note] = False
    return events
