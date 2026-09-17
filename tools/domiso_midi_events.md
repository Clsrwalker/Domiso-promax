# Native MIDI preparation protocol v1

Entry point: `domiso_midi_prepare.py`, packaged as `midi_runtime/DomisoMidiEngine.exe`.

```text
DomisoMidiEngine INPUT.mid --target genshin --recipe literal_melodylock --output JOB.events --status-file JOB.ini --cancel-file JOB.cancel
```

Targets: `genshin`, `sky`, `yihuan`, `other`. Defaults are `literal_melodylock`,
`sky_melodylock`, `yihuan_melodylock` respectively. `--list-recipes --target TARGET`
lists the supported recipes. Every registered script has its own numeric adapter;
none is silently replaced with a different algorithm. `original` is an additional
direct mode with source tempo, note timings, velocities and sustain pedal. It
folds pitches into the game's range and maps melody/highest-median track to A,
bass/lowest-median track to C, remaining tracks to B; it ignores percussion channel
10. MIDI type 2 and SMPTE division receive a clear error instead of wrong timing.

The arrangement recipes retain their existing quantization, note selection and
tempo processing. They return A/B/C numeric segments **before any TXT serializer
or output-path routine runs**. Velocity is 96 because these existing arrangement
segments do not retain source velocity. Ensemble/duet recipes expose the two
parts as A/B; the live interactive player has no external-sync count-in. The Noki
36-key recipe's entire arrangement is shifted +12 from its historical C2-B4
window to the native game's C3-B5 key window. Handpan returns `layout=sky_handpan8`
and requires its corresponding instrument/key map.

## Event artifact

UTF-8 with BOM, LF separated, tab-separated fields. The writer atomically renames
a fully written and flushed temporary file. The first line is mandatory:

```text
DOMISO_EVENTS	1
META	duration_ms	14000.000
META	bpm	120
META	note_count	48
META	event_count	48
META	recipe	literal_melodylock
META	profile	literal_melodylock
META	target	genshin
META	layout	genshin
META	source	D:\music\song.mid
META	source_path	D:\music\song.mid
META	source_hash	<sha256 of MIDI bytes>
META	engine_version	1.0.0
TEMPO	0.000	120
TEMPO	2000.000	60
NOTE	0.000	375.000	72	96	A
```

NOTE columns: type, start milliseconds, end milliseconds, MIDI pitch, velocity,
voice (`A` / `B` / `C`). All timing is **before UI speed scaling**. Preserve
individual repeated/overlapping note intervals; the receiver must release keys
with ownership/reference counts so one overlap ending does not stop another.
At identical times, process release before a new attack of the same key. Voices
map to existing native masks 1/2/4. Rows sort by start, voice, pitch, end.
TEMPO columns: type, start milliseconds, BPM (decimal). All resulting changes
are included. Values do not include the user's playback speed adjustment.

The receiver must validate header/version, target, recipe, engine_version,
source hash, note count, numeric ranges, maximum duration and the current job
generation before installing an artifact. Use a distinct job output filename;
cache only verified ready artifacts by source hash + target + recipe + profile +
engine version. Invalidate existing caches when any algorithm changes and bump
ENGINE_VERSION. Cancellation/reselection must discard older process results.

## Status and lifecycle

`JOB.ini` is UTF-16 with BOM for Windows `IniRead`, also atomically replaced:

```ini
[prepare]
status=ready
progress=100
recipe=literal_melodylock
output=D:\cache\JOB.events
duration_ms=14000.0
note_count=48
```

`status` is `working`, `ready`, `failed` or `cancelled`. Failed/cancelled includes
`error=` with one line. Process exit: 0 ready; 2 failure; 3 cancelled. The output
file is removed on failure/cancellation. Check process exit plus validated ready
artifact, not progress alone. Preparation uses one process and no children;
terminating its process handle provides immediate cancellation. The optional
cancel-file is checked at stage boundaries, so it provides cooperative
cancellation only. The native caller should terminate for immediate response.
Forcible termination can leave a uniquely named `.tmp`; it is never a ready result.

## Explicit export and original manual conversion

`--export-txt OUTPUT.txt` explicitly creates a TXT score using the selected recipe;
it is never invoked for playback. `original` does not have a TXT export because
the legacy format cannot preserve its arbitrary timing without quantization.

`DomisoMidiEngine --generate ...` accepts the existing
`domiso_generate_select.py` arguments (`INPUT --target --scripts --out-dir
--report-dir --progress-file --manifest-file`). It runs the actual original
exporters in process; existing multiple part files, reports and manifests remain
available, without needing a separately installed Python interpreter.

## Packaging and verification

Runtime requirements: Python standard library, `mido`, the modules printed by
`python tools/domiso_midi_prepare.py --list-modules`, and their imported pipeline
dependencies. PyInstaller should include every printed module as a hidden import
and collect `mido`; dynamic imports must not be omitted. Direct preparation does
not require `domiso_orchestra`. Some legacy export validation optionally uses it
when available in the original project layout.

Focused tests: `python -m unittest test_domiso_midi_prepare -v` from `tools`.
They cover all 31 registered recipe adapters with every TXT boundary forbidden,
variable tempo and first-tempo defaults, repeated overlapping notes, sustain,
source track/velocity mapping, protocol/status/error/cancel behavior, target
validation and explicit export. No real game input is sent by these tests.
