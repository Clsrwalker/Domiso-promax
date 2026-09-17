"""Deterministic heard-melody storage/matcher tests; no audio or keyboard I/O."""
from __future__ import annotations

import argparse
import json
import sqlite3
import tempfile
import threading
import time
from contextlib import closing
from pathlib import Path

import numpy as np

from .heard_melody import HeardMelodyMemory


NOTES = (2, 5, 7, 4, 9, 12, 10, 6, 8, 11, 13, 7, 3, 9, 14, 5)
TIMES = np.r_[0., np.cumsum([200, 240, 180, 300, 220, 260, 210, 240, 280, 160, 250, 320, 210, 230, 290])]


def feed(memory, notes=NOTES, times=TIMES, start=1000., **kwargs):
    return [memory.observe(int(note), float(start+t), .95, .92, **kwargs) for note, t in zip(notes, times)]


def trained(path=None):
    memory = HeardMelodyMemory(path)
    states = feed(memory)
    assert all(s.next_note == -1 and s.stored_phrases == 0 for s in states)
    memory.reset_context()
    assert memory.state.stored_phrases == 1
    return memory


def check_persistence(directory):
    path = directory / "memory.sqlite"
    memory = trained(path)
    memory.close()
    assert not memory.last_error, memory.last_error
    loaded = HeardMelodyMemory(path)
    assert loaded.state.stored_phrases == 1
    states = feed(loaded, notes=NOTES[:9], times=TIMES[:9], start=50000., learn=False)
    assert states[7].state == "matching" and states[7].next_note == -1
    assert states[8].state == "locked" and states[8].next_note == NOTES[9]
    assert abs(states[8].target_audio_ms - (50000+TIMES[9])) < 1e-6
    assert len(states[8].phrase_id) == 32 and states[8].phrase_id.isascii()
    loaded.close()
    other = HeardMelodyMemory(path, instrument="HarmonicKey")
    assert other.state.stored_phrases == 0
    other.close()
    other = HeardMelodyMemory(path, namespace="other-mapping")
    assert other.state.stored_phrases == 0
    other.close()
    return "cross-instance persistence, partition isolation and candidate-clock target"


def check_tempo():
    memory = trained()
    results = []
    for scale in (.65, .8, 1., 1.25, 1.8):
        memory.reset_context(save=False)
        jitter = np.array([0, 2, -2, 1, -1, 3, 0, -2, 2, 0, -1, 2, 0, 1, -2, 0])
        observed = TIMES*scale + jitter
        states = feed(memory, notes=NOTES[:12], times=observed[:12], start=20000., learn=False)
        assert all(s.next_note == -1 for s in states[:8])
        assert all(s.state == "locked" for s in states[8:])
        error = max(abs(s.target_audio_ms - (20000+observed[i+1])) for i, s in enumerate(states) if s.state == "locked")
        assert error < 12., (scale, error)
        results.append({"tempo_scale": scale, "max_future_frame_error_ms": error})
    return results


def check_cancellation():
    memory = trained()
    states = feed(memory, notes=NOTES[:9], times=TIMES[:9], start=10000., learn=False)
    locked = states[-1]
    assert memory.tick(locked.target_audio_ms - 1) == locked
    assert memory.tick(locked.target_audio_ms + 41).state == "searching"
    assert memory.state.next_note == -1
    # A timer never consumes its own prediction or creates the next one.
    after = memory.tick(locked.target_audio_ms + 500)
    assert after.next_note == -1
    feed(memory, notes=NOTES[:9], times=TIMES[:9], start=20000., learn=False)
    wrong = memory.observe(20, 20000+TIMES[9], .95, .95, learn=False)
    assert wrong.state == "searching" and wrong.next_note == -1
    memory.reset_context(save=False)
    feed(memory, notes=NOTES[:9], times=TIMES[:9], start=30000., learn=False)
    fast = memory.observe(NOTES[9], 30000+TIMES[8]+100, .95, .95, learn=False)
    assert fast.state == "searching" and fast.next_note == -1
    memory.reset_context(save=False)
    states = feed(memory, notes=NOTES, start=40000., learn=False)
    assert states[-1].next_note == -1  # known phrase end is not an extra note
    return "wrong pitch, tempo jump, rest, terminal phrase and reset cancel; no autonomous advance"


def check_ambiguity():
    memory = trained()
    variant = list(NOTES)
    variant[9] = 18
    feed(memory, notes=variant, start=10000.)
    memory.reset_context()
    states = feed(memory, notes=NOTES[:9], times=TIMES[:9], start=30000., learn=False)
    assert states[-1].state == "matching" and states[-1].next_note == -1
    memory.reset_context(save=False)
    unrelated = feed(memory, notes=[(n+3)%21 for n in NOTES], start=40000., learn=False)
    assert all(s.next_note == -1 for s in unrelated)
    return "shared prefix with different next note and unrelated sequence never schedule"


def check_learning_filters(directory):
    memory = trained(directory / "filters.sqlite")
    for source in (2, 3, 9):
        memory.reset_context(save=False)
        states = feed(memory, start=10000.+source*10000, source=source)
        assert all(s.next_note == -1 for s in states)
        assert not memory._notes
    memory.reset_context(save=False)
    feed(memory, notes=NOTES[:6], times=TIMES[:6], start=50000.)
    # A heard event can validate a match but must split the recording chain.
    memory.observe(NOTES[6], 50000+TIMES[6], .95, .95, learn=False)
    feed(memory, notes=NOTES[7:], times=TIMES[7:], start=50000.)
    memory.reset_context()
    assert memory.state.stored_phrases == 1
    memory.observe(1, 100000, .3, .9)
    memory.observe(1, float("nan"), .9, .9)
    memory.observe(1, 100200, None, .9)
    memory.observe(True, 100300, .9, .9)
    assert not memory._notes
    memory.close()
    loaded = HeardMelodyMemory(directory / "filters.sqlite")
    assert loaded.state.stored_phrases == 1
    loaded.close()
    return "predicted/prior/low-confidence input not stored; learn=False breaks recording without self-teaching"


def check_weak_query():
    memory = trained()
    states = []
    for index, (note, stamp) in enumerate(zip(NOTES, TIMES)):
        weak = index in (9, 13)
        states.append(memory.observe(note, float(stamp+10000), .62 if weak else .95,
                                     .62 if weak else .95))
    assert states[8].state == "locked"
    assert states[9].state == "locked" and states[9].next_note == NOTES[10]
    assert states[13].state == "locked" and states[13].next_note == NOTES[14]
    assert states[9].confidence < .86  # weak query carries an explicit penalty
    memory.reset_context()
    assert memory.state.stored_phrases == 1  # weak events split all training runs <12
    for turn in range(3):
        memory.reset_context(save=False)
        states = [memory.observe(note, float(stamp+20000+turn*10000), .62, .62)
                  for note, stamp in zip(NOTES, TIMES)]
        assert all(state.state != "locked" and state.next_note == -1 for state in states)
        assert not memory._notes
    memory.reset_context(save=False)
    states = []
    for index, (note, stamp) in enumerate(zip(NOTES, TIMES)):
        weak = index in (9, 10, 11)
        states.append(memory.observe(note, float(stamp+60000), .62 if weak else .95,
                                     .62 if weak else .95, learn=False))
    assert states[8].state == "locked" and states[10].state == "locked"
    assert states[11].state != "locked" and states[11].next_note == -1
    return "up to two weaker independent queries preserve match without learning; eight strong required; all-weak and three-weak rejected"


def check_storage(directory):
    corrupt = directory / "corrupt.sqlite"
    corrupt.write_bytes(b"not a sqlite database")
    memory = HeardMelodyMemory(corrupt)
    assert memory.last_error and memory.state.state == "searching"
    feed(memory)
    memory.close()
    assert corrupt.read_bytes() == b"not a sqlite database"
    version = directory / "version.sqlite"
    with closing(sqlite3.connect(version)) as connection, connection:
        connection.execute("CREATE TABLE metadata(version INTEGER)")
        connection.execute("INSERT INTO metadata VALUES(999)")
    memory = HeardMelodyMemory(version)
    assert memory.last_error
    memory.close()

    class SmallMemory(HeardMelodyMemory):
        MAX_PHRASES = 3

    path = directory / "bounded.sqlite"
    memory = SmallMemory(path)
    for turn in range(5):
        notes = tuple((note+turn) % 21 for note in NOTES)
        feed(memory, notes=notes, start=turn*10000.)
        memory.reset_context()
    assert memory.state.stored_phrases == 3
    # Checkpoint alias IDs must not leave duplicate DB rows after final dedupe.
    feed(memory, notes=tuple((note+4) % 21 for note in NOTES), times=TIMES*1.25, start=60000.)
    memory.reset_context()
    assert memory.state.stored_phrases == 3
    memory.close()
    loaded = SmallMemory(path)
    assert not loaded.last_error and loaded.state.stored_phrases == 3
    with closing(sqlite3.connect(path)) as connection:
        assert connection.execute("SELECT COUNT(*) FROM phrases").fetchone()[0] == 3
    loaded.close()
    return "corrupt/versioned files fail open without overwrite; bounded storage and duplicate checkpoints"


def check_background_writes(directory):
    entered, release = threading.Event(), threading.Event()

    class PausedWriter(HeardMelodyMemory):
        def _write_loop(self):
            entered.set()
            release.wait(3.)
            super()._write_loop()

    memory = PausedWriter(directory / "slow.sqlite")
    assert entered.wait(1.)
    original = memory._connect

    def only_background():
        assert threading.current_thread() is memory._writer
        return original()

    memory._connect = only_background
    started = time.perf_counter()
    feed(memory)
    elapsed = time.perf_counter() - started
    assert elapsed < .5 and not memory._phrases
    assert memory._pending_writes
    release.set()
    memory.close()
    assert not memory.last_error and not memory._writer.is_alive()
    loaded = HeardMelodyMemory(directory / "slow.sqlite")
    assert loaded.state.stored_phrases == 1
    loaded.close()
    return {"slow_writer_does_not_block_observe": True, "record_16_events_ms": elapsed*1000,
            "close_flushes_and_closes_database": True}


def check_cost():
    memory = trained()
    durations = []
    for turn in range(40):
        memory.reset_context(save=False)
        for note, stamp in zip(NOTES, TIMES):
            started = time.perf_counter_ns()
            memory.observe(note, float(stamp + turn*10000), .95, .95, learn=False)
            durations.append((time.perf_counter_ns()-started)/1e6)
    return {"observations": len(durations), "p95_ms": float(np.percentile(durations,95)),
            "max_ms": max(durations), "sqlite_writes_on_observe_thread": False}


def check_full_library_cost():
    memory = HeardMelodyMemory(None)
    rng = np.random.default_rng(466)
    prefix = tuple(NOTES[:8])
    for index in range(256):
        notes = prefix + tuple(int(v) for v in rng.integers(0, 21, 120))
        record = memory._validated(f"{index:032x}", notes, [n*240. for n in range(128)], index)
        memory._phrases[record.identity] = record
    memory._reindex()
    durations = []
    for turn in range(20):
        memory.reset_context(save=False)
        for index, note in enumerate(prefix):
            started = time.perf_counter_ns()
            state = memory.observe(note, turn*10000+index*240, .95, .95, learn=False)
            durations.append((time.perf_counter_ns()-started)/1e6)
        assert state.state == "searching" and state.next_note == -1
    assert len(memory._phrases) == 256
    result = {"stored_phrases": 256, "notes_per_phrase": 128,
            "over_128_candidate_ambiguity_fails_open": True,
            "p95_ms": float(np.percentile(durations,95)), "max_ms": max(durations)}
    memory._phrases = dict(list(memory._phrases.items())[:128])
    memory._reindex()
    durations = []
    for turn in range(12):
        memory.reset_context(save=False)
        for index, note in enumerate(prefix):
            started = time.perf_counter_ns()
            state = memory.observe(note, turn*10000+index*240, .95, .95, learn=False)
            elapsed = (time.perf_counter_ns()-started)/1e6
            if index == 7:
                durations.append(elapsed)
        assert state.state == "matching" and state.next_note == -1
    result["maximum_128_candidate_fit_p95_ms"] = float(np.percentile(durations, 95))
    result["maximum_128_candidate_fit_max_ms"] = max(durations)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="domiso-heard-test-") as temporary:
        directory = Path(temporary)
        checks = [check_persistence(directory), check_cancellation(), check_ambiguity(),
                  check_learning_filters(directory), check_storage(directory), check_weak_query()]
        report = {"ok": True, "checks": checks, "tempo": check_tempo(), "cost": check_cost(),
                  "background_io": check_background_writes(directory),
                  "full_library_cost": check_full_library_cost(),
                  "audio_opened": False, "keys_sent": False}
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
