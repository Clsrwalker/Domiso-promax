#!/usr/bin/env python3
"""Prepare MIDI for the native player, without a TXT score intermediary.

The numeric events protocol is documented in domiso_midi_events.md. All recipe
adapters call the same arrangement functions used by the existing exporters,
but return before serialization. The ``original`` recipe keeps MIDI timing.
"""
from __future__ import annotations

import argparse
import contextlib
from bisect import bisect_right
from collections import defaultdict, deque
import hashlib
import importlib
import math
import os
from pathlib import Path
import sys
import time
from typing import Callable

import mido
import domiso_generate_select as registry
import midi_to_domiso_dense3layer as core

PROTOCOL_VERSION = 1
ENGINE_VERSION = "1.0.0"
DEFAULT_RECIPES = {"genshin": "literal_melodylock", "sky": "sky_melodylock", "yihuan": "yihuan_melodylock"}
MAX_SOURCE_BYTES = 64 * 1024 * 1024
MAX_NOTES = 500_000
MAX_DURATION_MS = 24 * 60 * 60 * 1000
WHITE_PCS = {0, 2, 4, 5, 7, 9, 11}
PLAYABLE = {
    "genshin": set(p for p in range(48, 84) if p % 12 in WHITE_PCS),
    "sky": set(p for p in range(60, 85) if p % 12 in WHITE_PCS),
    "yihuan": set(range(48, 84)),
}


class Cancelled(Exception):
    pass


def recipes():
    return registry._registry(str(Path(__file__).parent), "input.mid", "", "")


def module_names() -> list[str]:
    return sorted({Path(s.args[0]).stem for s in recipes()} | {"domiso_generate_select", "midi_to_domiso_dense3layer"})


def _clean(value: object) -> str:
    return str(value).replace("\r", " ").replace("\n", " ").replace("\t", " ")


def atomic_write(path: Path, text: str, encoding: str = "utf-8-sig") -> None:
    """Readers see either the old complete artifact or the new complete one."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{os.getpid()}.{time.monotonic_ns()}.tmp")
    try:
        with tmp.open("w", encoding=encoding, newline="\n") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        for attempt in range(12):
            try:
                os.replace(tmp, path)
                break
            except PermissionError:
                if attempt == 11:
                    raise
                time.sleep(min(.02 * 2 ** attempt, .25))
    finally:
        tmp.unlink(missing_ok=True)


def write_status(path: Path | None, status: str, progress: int, **fields) -> None:
    if path:
        lines = ["[prepare]", f"status={status}", f"progress={progress}"]
        lines.extend(f"{key}={_clean(value)}" for key, value in fields.items())
        # Windows IniRead reads Unicode UTF-16 INI files reliably on all locales.
        atomic_write(path, "\n".join(lines) + "\n", encoding="utf-16")


class Timeline:
    """Piecewise constant BPM; positions may be MIDI ticks or recipe steps."""
    def __init__(self, tempos, units_per_beat: float):
        if not math.isfinite(units_per_beat) or units_per_beat <= 0:
            raise ValueError("MIDI SMPTE time division is not supported; use PPQN MIDI")
        nodes = {0: 120.0}
        for position, bpm in tempos:
            if position < 0 or not math.isfinite(float(bpm)) or bpm <= 0:
                raise ValueError("Invalid MIDI tempo")
            nodes[float(position)] = float(bpm)
        self.positions = sorted(nodes)
        self.bpms = [nodes[p] for p in self.positions]
        self.units_per_beat = units_per_beat
        self.milliseconds = [0.0]
        for index in range(1, len(self.positions)):
            previous = index - 1
            elapsed = (self.positions[index] - self.positions[previous]) * 60000 / self.bpms[previous] / units_per_beat
            self.milliseconds.append(self.milliseconds[-1] + elapsed)

    def ms(self, position: float) -> float:
        i = max(0, bisect_right(self.positions, position) - 1)
        return self.milliseconds[i] + (position - self.positions[i]) * 60000 / self.bpms[i] / self.units_per_beat

    def events(self, duration: float):
        return [(round(ms, 3), bpm) for ms, bpm in zip(self.milliseconds, self.bpms) if ms <= duration]


def read_source(path: Path) -> dict:
    """Read source timing/velocity, FIFO repeated notes, and sustain pedal."""
    if path.stat().st_size > MAX_SOURCE_BYTES:
        raise ValueError("MIDI is larger than 64 MiB")
    mid = mido.MidiFile(path)
    if mid.type == 2:
        raise ValueError("MIDI type 2 contains independent sequences; export as type 0 or 1")
    if mid.ticks_per_beat <= 0:
        raise ValueError("MIDI SMPTE time division is not supported; use PPQN MIDI")
    tempos, notes, maximum = [(0, 120.0)], [], 0
    messages = []
    for track_id, track in enumerate(mid.tracks):
        tick = 0
        for index, msg in enumerate(track):
            tick += msg.time
            if tick < 0:
                raise ValueError("MIDI contains negative event time")
            maximum = max(maximum, tick)
            if msg.is_meta:
                if msg.type == "set_tempo":
                    if msg.tempo <= 0:
                        raise ValueError("MIDI contains zero tempo")
                    tempos.append((tick, mido.tempo2bpm(msg.tempo)))
                continue
            if hasattr(msg, "channel"):
                messages.append((tick, track_id, index, msg))
    # MIDI controls are channel-wide even when a type-1 file stores pedal and
    # note messages in different tracks. Keep source track IDs on the notes.
    active, held = defaultdict(deque), defaultdict(list)
    pedal = defaultdict(bool)

    def finish(note, end):
        note["end"] = max(note["start"] + 1, end)
        notes.append(note)
        if len(notes) > MAX_NOTES:
            raise ValueError("MIDI contains more than 500,000 notes")

    for tick, track_id, _, msg in sorted(messages, key=lambda item: item[:3]):
        channel = msg.channel
        if msg.type == "control_change" and msg.control == 64:
            pedal[channel] = msg.value >= 64
            if not pedal[channel]:
                for note in held.pop(channel, []):
                    finish(note, tick)
        elif msg.type == "control_change" and msg.control in {120, 123}:
            for key in list(active):
                if key[0] == channel:
                    for note in active.pop(key):
                        if msg.control == 123 and pedal[channel]:
                            held[channel].append(note)
                        else:
                            finish(note, tick)
            if msg.control == 120 or not pedal[channel]:
                for note in held.pop(channel, []):
                    finish(note, tick)
        elif msg.type == "control_change" and msg.control == 121:
            pedal[channel] = False
            for note in held.pop(channel, []):
                finish(note, tick)
        elif msg.type == "note_on" and msg.velocity > 0:
            active[(channel, msg.note)].append({"start": tick, "note": msg.note, "vel": msg.velocity, "track": track_id, "channel": channel})
        elif msg.type == "note_off" or (msg.type == "note_on" and msg.velocity == 0):
            queue = active[(channel, msg.note)]
            if queue:
                note = queue.popleft()
                if pedal[channel]:
                    held[channel].append(note)
                else:
                    finish(note, tick)
    for queue in [*active.values(), *held.values()]:
        for note in queue:
            finish(note, max(maximum, note["start"] + mid.ticks_per_beat // 2))
            maximum = max(maximum, notes[-1]["end"])
    if not notes:
        raise ValueError("MIDI contains no note events")
    timeline = Timeline(tempos, mid.ticks_per_beat)
    duration = timeline.ms(maximum)
    if duration > MAX_DURATION_MS:
        raise ValueError("MIDI duration exceeds 24 hours")
    return {"notes": notes, "timeline": timeline, "duration_ms": duration, "tpb": mid.ticks_per_beat}


def _fold(pitch: int, allowed: set[int]) -> int:
    shifted = pitch
    while shifted < min(allowed):
        shifted += 12
    while shifted > max(allowed):
        shifted -= 12
    return min(allowed, key=lambda p: (abs(p - shifted), abs(p - pitch), p))


def original_events(source: dict, target: str) -> dict:
    notes = [n for n in source["notes"] if n["channel"] != 9]
    if not notes:
        raise ValueError("MIDI contains percussion only; no pitched notes for this game")
    by_track = defaultdict(list)
    for note in notes:
        by_track[note["track"]].append(note["note"])
    import statistics
    medians = {track: statistics.median(pitches) for track, pitches in by_track.items()}
    lead = max(medians, key=lambda track: (medians[track], -track))
    bass = min(medians, key=lambda track: (medians[track], track))
    clock = source["timeline"]
    allowed = PLAYABLE.get(target, set(range(128)))
    events = []
    for note in notes:
        voice = "A" if note["track"] == lead else "C" if note["track"] == bass else "B"
        events.append((clock.ms(note["start"]), clock.ms(note["end"]), _fold(note["note"], allowed), note["vel"], voice))
    return {"notes": events, "tempos": clock.events(source["duration_ms"]), "duration_ms": source["duration_ms"], "profile": "original", "layout": target}


def arrange(path: Path, target: str, recipe: str, profile: str = "auto") -> dict:
    spec = next((s for s in recipes() if s.name == recipe and (s.target == target or target == "all")), None)
    if spec is None:
        raise ValueError(f"Recipe {recipe!r} is not available for {target}")
    mod = importlib.import_module(Path(spec.args[0]).stem)
    if recipe == "dense3layer":
        return mod.run(str(path), "", prepare_only=True)
    if recipe == "sky_handpan_melodylock":
        return mod.run(path, Path(), "balanced", "literal", prepare_only=True)
    if recipe.startswith("sky_violin_piano"):
        args = argparse.Namespace(midi=str(path), downloads=str(path.parent), profile=profile,
                                  violin_track="auto", piano_tracks="auto", violin_legato="light",
                                  piano_max_poly=4, min_onset_ms=None,
                                  violin_style="faithful" if recipe.endswith("interpreted") else "balanced")
        return mod.convert(args, prepare_only=True)
    if recipe == "literal_melodylock_ensemble":
        basis = mod.melodylock
    else:
        basis = mod if hasattr(mod, "analyze_midi") else mod.sky
    if profile == "auto":
        metrics = basis.analyze_midi(core.parse_midi(str(path)))
        chooser = mod.recommend_profile if hasattr(mod, "recommend_profile") else basis.recommend_profile
        profile = chooser(metrics)[0]
    if recipe == "literal_melodylock_ensemble":
        return mod.build_ensemble_parts(path, profile, 0, prepare_only=True)
    # Count-in belongs to synchronized external duet exports; interactive F9
    # playback starts its selected A/B voices directly without an added delay.
    result = mod.convert_midi(str(path), "", profile, prepare_only=True)
    if recipe == "yihuan_noki_like":
        # The historical Noki exporter uses C2-B4. The native game's 36 keys
        # occupy C3-B5, so move the complete arrangement by one octave without
        # changing voice selection, spacing, harmony or relative registers.
        result["pitch_offset"] = 12
    return result


def arrangement_events(data: dict, target: str) -> dict:
    """Keep segment attacks and voice identities; never parse a score token."""
    clock = Timeline(data["tempo_steps"], 4)
    duration, notes = 0.0, []
    allowed = PLAYABLE.get(target)
    for voice, segments in data["voices"].items():
        if voice not in {"A", "B", "C"}:
            raise ValueError(f"Unknown arrangement voice: {voice}")
        for start, end, pitches in segments:
            if start < 0 or end < start:
                raise ValueError("Invalid arrangement interval")
            end_ms = clock.ms(end)
            duration = max(duration, end_ms)
            for pitch in pitches:
                pitch += data.get("pitch_offset", 0)
                if allowed is not None and pitch not in allowed:
                    raise ValueError(f"Recipe emitted pitch {pitch} outside {target} layout")
                # Existing arrangement segments intentionally contain no velocity.
                # Use the legacy player's neutral velocity; original mode retains it.
                notes.append((clock.ms(start), end_ms, int(pitch), 96, voice))
    if not notes:
        raise ValueError("Selected arrangement contains no playable notes")
    return {"notes": notes, "tempos": clock.events(duration), "duration_ms": duration,
            "profile": data.get("profile", "auto"), "layout": data.get("layout", target)}


def prepare(path: Path, target: str, recipe: str = "", profile: str = "auto", check: Callable[[], None] = lambda: None) -> dict:
    path = path.resolve(strict=True)
    recipe = recipe or DEFAULT_RECIPES.get(target, "original")
    if path.stat().st_size > MAX_SOURCE_BYTES:
        raise ValueError("MIDI is larger than 64 MiB")
    source_hash = hashlib.sha256(path.read_bytes()).hexdigest()
    check()
    source = read_source(path)
    check()
    result = original_events(source, target) if recipe == "original" else arrangement_events(arrange(path, target, recipe, profile), target)
    check()
    if len(result["notes"]) > MAX_NOTES or result["duration_ms"] > MAX_DURATION_MS:
        raise ValueError("Prepared arrangement exceeds playback limits")
    result["notes"] = sorted(result["notes"], key=lambda n: (n[0], n[4], n[2], n[1]))
    if hashlib.sha256(path.read_bytes()).hexdigest() != source_hash:
        raise ValueError("MIDI changed during preparation; open it again")
    result.update(recipe=recipe, target=target, source=str(path), source_hash=source_hash, engine_version=ENGINE_VERSION)
    return result


def render_events(data: dict) -> str:
    metadata = {"duration_ms": round(data["duration_ms"], 3), "bpm": data["tempos"][0][1],
                "note_count": len(data["notes"]), "event_count": len(data["notes"]), "recipe": data["recipe"], "profile": data["profile"],
                "target": data["target"], "layout": data["layout"], "source": data["source"],
                "source_path": data["source"], "source_hash": data["source_hash"], "engine_version": ENGINE_VERSION}
    rows = [f"DOMISO_EVENTS\t{PROTOCOL_VERSION}"]
    rows.extend(f"META\t{key}\t{_clean(value)}" for key, value in metadata.items())
    rows.extend(f"TEMPO\t{start:.3f}\t{bpm:.9g}" for start, bpm in data["tempos"])
    for start, end, pitch, velocity, voice in data["notes"]:
        if not 0 <= start < end or not 0 <= pitch <= 127 or not 1 <= velocity <= 127:
            raise ValueError("Invalid prepared MIDI note")
        rows.append(f"NOTE\t{start:.3f}\t{end:.3f}\t{pitch}\t{velocity}\t{voice}")
    return "\n".join(rows) + "\n"


def export_txt(path: Path, target: str, recipe: str, profile: str, destination: Path) -> None:
    """Explicit score export only. Playback never calls this function."""
    if recipe == "original":
        raise ValueError("Original timing is a direct-play mode; choose an arrangement for TXT export")
    data = arrange(path, target, recipe, profile)
    mod = importlib.import_module("domiso_pipeline_yihuan_melodylock") if target == "yihuan" else core
    serializer = getattr(mod, "serialize_voice_yihuan", core.serialize_voice)
    spec = next(s for s in recipes() if s.name == recipe)
    recipe_module = importlib.import_module(Path(spec.args[0]).stem)
    serializer = getattr(recipe_module, "serialize_voice_yihuan", serializer)
    serializer = getattr(recipe_module, "serialize_voice_horn", serializer)
    rows = [f"Title:{path.stem}", f"Source:{path.name}", f"Info:recipe={recipe};profile={data['profile']}", "", f"bpm={data['tempo_steps'][0][1]}", ""]
    for index, (voice, segments) in enumerate(data["voices"].items()):
        if index:
            rows.extend(["", "rollback=9999", ""])
        rows.extend([f"; Voice {voice}", *serializer(segments, data["tempo_steps"])])
    atomic_write(destination, "\n".join(rows) + "\n")


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    if "--generate" in argv:
        argv.remove("--generate")
        logging_parser = argparse.ArgumentParser(add_help=False)
        logging_parser.add_argument("--generate-log", type=Path)
        logging, argv = logging_parser.parse_known_args(argv)
        previous = sys.argv
        try:
            sys.argv = ["domiso_generate_select", *argv, "--in-process"]
            if logging.generate_log:
                log_path = logging.generate_log.resolve()
                # MIDI input is a positional argument; do not permit logging to
                # overwrite any supplied existing MIDI file regardless of order.
                for argument in argv:
                    if argument.lower().endswith((".mid", ".midi")) and Path(argument).resolve() == log_path:
                        raise ValueError("The generate log must not overwrite the MIDI input")
                log_path.parent.mkdir(parents=True, exist_ok=True)
                with log_path.open("w", encoding="utf-8", newline="\n", buffering=1) as log:
                    with contextlib.redirect_stdout(log), contextlib.redirect_stderr(log):
                        try:
                            registry.main()
                        except Exception:
                            import traceback
                            traceback.print_exc()
                            return 2
            else:
                registry.main()
        finally:
            sys.argv = previous
        return 0
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input_midi", nargs="?")
    parser.add_argument("--target", choices=["genshin", "sky", "yihuan", "other"], default="genshin")
    parser.add_argument("--recipe", default="")
    parser.add_argument("--profile", default="auto")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--status-file", type=Path)
    parser.add_argument("--cancel-file", type=Path)
    parser.add_argument("--export-txt", type=Path)
    parser.add_argument("--list-recipes", action="store_true")
    parser.add_argument("--list-modules", action="store_true")
    args = parser.parse_args(argv)
    if args.list_modules:
        print("\n".join(module_names()))
        return 0
    if args.list_recipes:
        print(f"{args.target}\toriginal")
        for spec in recipes():
            if spec.target == args.target:
                print(f"{spec.target}\t{spec.name}")
        return 0
    if not args.input_midi or (not args.output and not args.export_txt):
        parser.error("input_midi and --output or --export-txt are required")
    recipe = args.recipe or DEFAULT_RECIPES.get(args.target, "original")

    def check():
        if args.cancel_file and args.cancel_file.exists():
            raise Cancelled("Preparation cancelled")

    try:
        source_path = Path(args.input_midi).resolve(strict=True)
        destinations = [p.resolve() for p in (args.output, args.status_file, args.cancel_file, args.export_txt) if p]
        if source_path in destinations or len(set(destinations)) != len(destinations):
            raise ValueError("Input, output, status, cancellation and export paths must be distinct")
        # Unique job output names are recommended; stale output must not look ready.
        if args.output:
            args.output.unlink(missing_ok=True)
        check()
        write_status(args.status_file, "working", 5, recipe=recipe)
        data = prepare(Path(args.input_midi), args.target, recipe, args.profile, check)
        write_status(args.status_file, "working", 90, recipe=recipe)
        if args.export_txt:
            export_txt(Path(args.input_midi), args.target, recipe, args.profile, args.export_txt)
        check()
        if args.output:
            atomic_write(args.output, render_events(data))
        check()
        write_status(args.status_file, "ready", 100, recipe=recipe, output=args.output or args.export_txt,
                     duration_ms=round(data["duration_ms"], 3), note_count=len(data["notes"]))
        return 0
    except Cancelled as exc:
        if args.output:
            args.output.unlink(missing_ok=True)
        write_status(args.status_file, "cancelled", 0, error=exc)
        return 3
    except Exception as exc:
        if args.output and args.output.resolve() != Path(args.input_midi).resolve():
            args.output.unlink(missing_ok=True)
        if args.status_file and args.status_file.resolve() != Path(args.input_midi).resolve():
            write_status(args.status_file, "failed", 0, error=exc)
        print(_clean(exc), file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
