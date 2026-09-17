"""Local, causal memory of independently heard melody events.

Targets use model-candidate audio-frame time, NOT measured physical onset.
This module never emits keys, changes decoded notes, or advances on predictions.
SQLite I/O is confined to construction and a bounded background writer.
"""
from __future__ import annotations

import json
import math
import os
import queue
import sqlite3
import threading
import time
import uuid
from dataclasses import dataclass
from contextlib import closing
from pathlib import Path

import numpy as np


@dataclass(frozen=True)
class MemoryState:
    state: str = "searching"
    stored_phrases: int = 0
    phrase_id: str = ""
    matched_events: int = 0
    confidence: float = 0.0
    timing_error_ms: float = 0.0
    next_note: int = -1
    target_audio_ms: float = 0.0
    ioi_ms: float = 0.0
    revision: int = 0


@dataclass(frozen=True)
class _Phrase:
    identity: str
    notes: tuple[int, ...]
    times: tuple[float, ...]
    created: float


class HeardMelodyMemory:
    """Bounded phrase library and independent causal search context.

    New learning needs sources 0/1 with confidence >= .65 and attack >= .60.
    Independent events down to .56/.58 may only verify an existing phrase.
    Eight consecutive pitches plus stable relative rhythm are needed; locking
    additionally needs the same stored position to advance on two observations.
    ``last_error`` reports storage failures while inference remains available.
    """

    MAX_PHRASES = 256
    MAX_NOTES = 128
    MIN_PHRASE = 12
    MIN_MATCH = 8
    MAX_CONTEXT = 16
    MAX_CANDIDATES = 128
    REST_MS = 4000.0

    def __init__(self, path: Path | None, namespace: str = "genshin21-v1",
                 instrument: str = "Lyre") -> None:
        self.path = None if path is None else Path(path)
        self.namespace = str(namespace)
        self.instrument = str(instrument)
        if not self.namespace or len(self.namespace) > 128 or not self.instrument or len(self.instrument) > 128:
            raise ValueError("invalid melody-memory partition")
        self.last_error = ""
        self._phrases: dict[str, _Phrase] = {}
        self._index: dict[tuple[int, ...], list[tuple[str, int]]] = {}
        self._notes: list[int] = []
        self._times: list[float] = []
        self._context_notes: list[int] = []
        self._context_times: list[float] = []
        self._context_strong: list[bool] = []
        self._segment_id = uuid.uuid4().hex
        self._revision = 0
        self._previous_match: tuple[str, int] | None = None
        self._match_updates = 0
        self._last_audio_ms: float | None = None
        self.state = MemoryState()
        self._closed = False
        self._writes: queue.Queue = queue.Queue(maxsize=32)
        self._writer: threading.Thread | None = None
        self._pending_writes: dict[str, _Phrase | None] = {}
        self._write_lock = threading.Lock()
        if self.path is not None:
            self._load()
            if not self.last_error:
                self._writer = threading.Thread(target=self._write_loop, name="LyrioMelodyMemory", daemon=True)
                self._writer.start()
        self._reindex()
        self._clear_state()

    def _connect(self):
        connection = sqlite3.connect(self.path, timeout=2.0)
        connection.execute("PRAGMA busy_timeout=2000")
        return connection

    def _load(self) -> None:
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            self._migrate_legacy_memory()
            with closing(self._connect()) as connection, connection:
                connection.execute("CREATE TABLE IF NOT EXISTS metadata (version INTEGER NOT NULL)")
                versions = connection.execute("SELECT version FROM metadata").fetchall()
                if not versions:
                    connection.execute("INSERT INTO metadata VALUES (1)")
                elif versions != [(1,)]:
                    raise ValueError("unsupported melody-memory version")
                connection.execute("CREATE TABLE IF NOT EXISTS phrases (namespace TEXT, instrument TEXT, identity TEXT, notes TEXT, times TEXT, created REAL, PRIMARY KEY(namespace,instrument,identity))")
                rows = connection.execute("SELECT identity,notes,times,created FROM phrases WHERE namespace=? AND instrument=? ORDER BY created DESC LIMIT ?",
                                          (self.namespace, self.instrument, self.MAX_PHRASES)).fetchall()
                for identity, notes, times, created in rows:
                    record = self._validated(identity, json.loads(notes), json.loads(times), created)
                    self._phrases[record.identity] = record
        except (OSError, sqlite3.Error, ValueError, TypeError, json.JSONDecodeError) as exc:
            self.last_error = "旋律记忆读取失败：" + str(exc)

    def _migrate_legacy_memory(self) -> None:
        """One-time read-only SQLite snapshot, including committed legacy WAL data.

        Only the canonical production path qualifies. Tests and caller-selected
        databases never silently import the user's library. Existing Lyrio data
        always wins; no legacy file is deleted or changed by this migration.
        """
        local = os.environ.get("LOCALAPPDATA", "")
        if not local or not Path(local).is_absolute() or self.path.exists():
            return
        target = Path(local) / "Lyrio/F4/heard-melodies.sqlite3"
        legacy = Path(local) / "Domiso/F4/heard-melodies.sqlite3"
        if self.path.resolve() != target.resolve() or not legacy.is_file():
            return
        temporary = target.with_name(".memory-migration-" + uuid.uuid4().hex + ".sqlite3")
        try:
            with closing(sqlite3.connect(legacy.resolve().as_uri() + "?mode=ro", uri=True, timeout=2)) as source:
                if source.execute("SELECT version FROM metadata").fetchall() != [(1,)]:
                    raise ValueError("unsupported legacy melody-memory version")
                with closing(sqlite3.connect(temporary)) as destination:
                    source.backup(destination)
                    if destination.execute("PRAGMA integrity_check").fetchone() != ("ok",):
                        raise ValueError("legacy melody-memory integrity check failed")
            # Windows rename refuses an existing destination, including a race.
            try:
                temporary.rename(target)
            except FileExistsError:
                pass
        finally:
            temporary.unlink(missing_ok=True)

    @classmethod
    def _validated(cls, identity, notes, times, created) -> _Phrase:
        if (not isinstance(identity, str) or len(identity) != 32
                or any(c not in "0123456789abcdef" for c in identity)
                or not isinstance(notes, (list, tuple)) or not cls.MIN_PHRASE <= len(notes) <= cls.MAX_NOTES
                or not isinstance(times, (list, tuple)) or len(notes) != len(times)
                or any(type(note) is not int or not 0 <= note < 21 for note in notes)):
            raise ValueError("invalid stored melody phrase")
        timestamps = tuple(float(value) for value in times)
        if (not all(math.isfinite(value) for value in timestamps)
                or any(not 45 <= b-a <= cls.REST_MS for a, b in zip(timestamps, timestamps[1:]))
                or not math.isfinite(float(created))):
            raise ValueError("invalid stored melody timing")
        return _Phrase(identity, tuple(notes), timestamps, float(created))

    def _reindex(self) -> None:
        self._index = {}
        for record in self._phrases.values():
            for end in range(self.MIN_MATCH - 1, len(record.notes)):
                key = record.notes[end-self.MIN_MATCH+1:end+1]
                self._index.setdefault(key, []).append((record.identity, end))

    def _clear_state(self) -> MemoryState:
        self._revision += 1
        self.state = MemoryState(stored_phrases=len(self._phrases), revision=self._revision)
        self._previous_match = None
        self._match_updates = 0
        return self.state

    def _queue_save(self, record: _Phrase, obsolete_id: str | None = None) -> None:
        if self._writer is None:
            return
        with self._write_lock:
            if obsolete_id is not None and obsolete_id != record.identity:
                self._pending_writes[obsolete_id] = None
            self._pending_writes[record.identity] = record
            while len(self._pending_writes) > self.MAX_PHRASES * 2:
                del self._pending_writes[next(iter(self._pending_writes))]
        try:
            self._writes.put_nowait(True)
        except queue.Full:
            pass  # latest checkpoints are coalesced by identity

    def _write_loop(self) -> None:
        try:
            with closing(self._connect()) as connection:
                while True:
                    signal = self._writes.get()
                    with self._write_lock:
                        records = list(self._pending_writes.items())
                        self._pending_writes.clear()
                    if records:
                        with connection:
                            connection.executemany("DELETE FROM phrases WHERE namespace=? AND instrument=? AND identity=?",
                                                   [(self.namespace, self.instrument, identity) for identity, p in records if p is None])
                            connection.executemany("INSERT OR REPLACE INTO phrases VALUES (?,?,?,?,?,?)", [
                                (self.namespace, self.instrument, p.identity, json.dumps(p.notes), json.dumps(p.times), p.created)
                                for _identity, p in records if p is not None])
                            connection.execute("DELETE FROM phrases WHERE namespace=? AND instrument=? AND identity NOT IN (SELECT identity FROM phrases WHERE namespace=? AND instrument=? ORDER BY created DESC LIMIT ?)",
                                               (self.namespace, self.instrument, self.namespace, self.instrument, self.MAX_PHRASES))
                    if signal is None:
                        return
        except (OSError, sqlite3.Error, ValueError) as exc:
            self.last_error = "旋律记忆保存失败：" + str(exc)

    def _record(self) -> _Phrase | None:
        if len(self._notes) < self.MIN_PHRASE:
            return None
        origin = self._times[0]
        return _Phrase(self._segment_id, tuple(self._notes), tuple(t-origin for t in self._times), time.time())

    @staticmethod
    def _same_phrase(left: _Phrase, right: _Phrase) -> bool:
        if left.notes != right.notes:
            return False
        old, new = np.diff(left.times), np.diff(right.times)
        scale = float(np.median(new / old))
        return .5 <= scale <= 2.0 and bool(np.allclose(new, old * scale, rtol=.03, atol=4.0))

    def _finish(self, save: bool) -> None:
        record = self._record() if save else None
        if record is not None:
            # One phrase played at another steady tempo is not a second song.
            duplicate = next((p for p in self._phrases.values()
                              if self._same_phrase(p, record)), None)
            if duplicate is not None:
                record = _Phrase(duplicate.identity, record.notes, record.times, record.created)
            self._phrases[record.identity] = record
            if len(self._phrases) > self.MAX_PHRASES:
                oldest = min(self._phrases.values(), key=lambda p: p.created)
                del self._phrases[oldest.identity]
            self._queue_save(record, obsolete_id=self._segment_id)
            self._reindex()
        self._notes.clear()
        self._times.clear()
        self._segment_id = uuid.uuid4().hex

    def reset_context(self, save: bool = True) -> None:
        self._finish(save)
        self._context_notes.clear()
        self._context_times.clear()
        self._context_strong.clear()
        self._last_audio_ms = None
        self._clear_state()

    def observe(self, note, audio_ms, confidence, attack, source=0, *, learn=True) -> MemoryState:
        if self._closed:
            return self.state
        try:
            valid = (type(note) is int and 0 <= note < 21 and type(source) is int and source in (0, 1)
                     and all(math.isfinite(float(value)) for value in (audio_ms, confidence, attack))
                     and .56 <= float(confidence) <= 1.0 and .58 <= float(attack) <= 1.0)
        except (TypeError, ValueError, OverflowError):
            valid = False
        if not valid:
            self.reset_context(save=True)
            return self.state
        audio_ms = float(audio_ms)
        strong = float(confidence) >= .65 and float(attack) >= .60
        if self._last_audio_ms is not None:
            gap = audio_ms - self._last_audio_ms
            if gap < 45 or gap > self.REST_MS:
                self.reset_context(save=True)
        self._last_audio_ms = audio_ms
        if learn and strong:
            self._notes.append(note)
            self._times.append(audio_ms)
        else:
            # Independent heard events may validate an existing match without
            # becoming training data around our own speculative key output.
            # Never join the accepted training notes on either side of this gap.
            self._finish(save=True)
        self._context_notes.append(note)
        self._context_times.append(audio_ms)
        self._context_strong.append(strong)
        self._context_notes = self._context_notes[-self.MAX_CONTEXT:]
        self._context_times = self._context_times[-self.MAX_CONTEXT:]
        self._context_strong = self._context_strong[-self.MAX_CONTEXT:]
        record = self._record()
        if record is not None and (len(self._notes) - self.MIN_PHRASE) % 8 == 0:
            self._queue_save(record)  # not searchable in this live context
        result = self._match()
        if len(self._notes) >= self.MAX_NOTES:
            self._finish(save=True)
        return result

    def _match(self) -> MemoryState:
        self._revision += 1
        if len(self._context_notes) < self.MIN_MATCH:
            self.state = MemoryState(stored_phrases=len(self._phrases), revision=self._revision)
            return self.state
        key = tuple(self._context_notes[-self.MIN_MATCH:])
        candidates = []
        indexed = self._index.get(key, ())
        if len(indexed) > self.MAX_CANDIDATES:
            return self._clear_state()  # common motifs are not a reliable lock
        for identity, end in indexed:
            record = self._phrases[identity]
            length = self.MIN_MATCH
            while (length < min(len(self._context_notes), end+1)
                   and self._context_notes[-length-1] == record.notes[end-length]):
                length += 1
            stored = np.asarray(record.times[end-length+1:end+1])
            observed = np.asarray(self._context_times[-length:])
            intervals = np.diff(stored)
            ratios = np.diff(observed) / intervals
            scale = float(np.median(ratios))
            if not .5 <= scale <= 2.0:
                continue
            errors = np.diff(observed) - intervals * scale
            error = float(np.max(np.abs(errors)))
            typical = float(np.median(np.diff(observed)))
            if error > min(30., max(10., typical * .10)):
                continue
            # The latest interval must not drift away while the historical
            # median still looks stable. A tempo jump immediately drops lock.
            terminal = end + 1 == len(record.notes)
            ioi = 0. if terminal else (record.times[end+1] - record.times[end]) * scale
            if not terminal and not 60 <= ioi <= 2000:
                continue
            weak_count = length - sum(self._context_strong[-length:])
            confidence = max(0., min(.99, .82 + min(8, length-8)*.02
                                    - error/max(100., typical)*.4 - weak_count*.015))
            candidates.append((length, error, identity, end, -1 if terminal else record.notes[end+1], ioi, confidence))
        if not candidates:
            return self._clear_state()
        candidates.sort(key=lambda c: (-c[0], c[1], c[2], c[3]))
        best = candidates[0]
        length, error, identity, end, next_note, ioi, confidence = best
        alternatives = [c for c in candidates if c[0] >= length-1]
        ambiguous = any(c[4] != next_note or abs(c[5]-ioi) > max(15., .08*ioi) for c in alternatives)
        previous = self._previous_match
        self._match_updates = self._match_updates + 1 if previous == (identity, end-1) and not ambiguous else 1
        self._previous_match = (identity, end) if not ambiguous else None
        strong_count = sum(self._context_strong[-length:])
        locked = (next_note >= 0 and not ambiguous and self._match_updates >= 2
                  and strong_count >= self.MIN_MATCH and length - strong_count <= 2)
        self.state = MemoryState("locked" if locked else "matching", len(self._phrases), identity,
                                 length, confidence if not ambiguous else 0., error,
                                 next_note if locked else -1,
                                 self._context_times[-1] + ioi if locked else 0.,
                                 ioi if locked else 0., self._revision)
        return self.state

    def tick(self, audio_ms) -> MemoryState:
        if self._closed:
            return self.state
        try:
            now = float(audio_ms)
        except (TypeError, ValueError, OverflowError):
            now = math.nan
        if not math.isfinite(now):
            self.reset_context(save=True)
            return self.state
        if self._last_audio_ms is not None:
            deadline = (self.state.target_audio_ms + max(40., self.state.timing_error_ms * 2)
                        if self.state.state == "locked" else self._last_audio_ms + self.REST_MS)
            if now > deadline or now < self._last_audio_ms:
                self.reset_context(save=True)
        return self.state

    def close(self) -> None:
        if self._closed:
            return
        self.reset_context(save=True)
        self._closed = True
        if self._writer is not None and self._writer.is_alive():
            try:
                self._writes.put(None, timeout=2.0)
                self._writer.join(timeout=4.0)
                if self._writer.is_alive():
                    self.last_error = "旋律记忆保存超时"
            except queue.Full:
                self.last_error = "旋律记忆保存队列超时"
