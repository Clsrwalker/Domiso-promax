# DoMiSo Yihuan

This folder is a Neverness To Everness focused DoMiSo fork. It keeps the newer playback controls and UI workflow while switching the target game and keyboard model.

## Target
- Game: `Neverness To Everness`
- Main process: `HTGame.exe`
- Fallback process: `NTEGame.exe`
- Game folder: `D:\Neverness To Everness`
- Project folder: `D:\domiso\DoMiSo-yihuan`

## What Changed
- Rebranded the app to Yihuan / Neverness To Everness.
- Switched process detection to `HTGame.exe`, with `NTEGame.exe` as a fallback.
- Kept the newer playback features: progress slider, pause/resume from paused position, and playback hotkeys.
- Switched the playable keyboard model to Yihuan's 36-key piano: 21 natural notes plus 15 semitone notes.
- Kept standard DoMiSo accidental syntax: `#` for sharp and `b` for flat, for example `1#`, `3b`, `+5#`.
- Updated the main UI palette to a warm Yihuan-specific style.
- Updated the tray menu to open the Yihuan game folder.

## Usage
1. Start `Neverness To Everness` and enter the piano UI.
2. Open `DoMiSo.ahk` or the compiled executable.
3. Paste a DoMiSo score, or use `File` to open a `txt` / `dms` file.
4. Use `Listen` for MIDI preview.
5. Use `Play` to auto-play into the game.
6. Hotkeys: `F4` live accompaniment, `Shift+F4` one-key output probe, `F5` mute/resume F9 game-key output, `F6` voice switch, `Shift+F6` choose the target voice, `F7` pause, `F8` stop/reset, `F9` start from beginning, `F10` resume, `F11` Human Play, and `F12` Human Chord.

## Output Mute (F5)

- Press `F5` or click `Mute OFF / ON` at any time to suppress or restore F9 game-key output. The F5 button is on the same mode row as F6, F11, and F12. The playhead and progress bar keep moving while muted.
- Restoring output starts with the next scheduled score event at the current position; skipped notes are never replayed or caught up.
- F5 does not pause the score and does not affect F4 live accompaniment, MIDI Listen, or manual keyboard input. F6 voice changes still commit at the next score onset while muted, so output resumes with the currently selected voice.
- F5, F6, F11, and F12 keep their current state when loading, editing, or switching scores. F5 also remains muted across F8 stop, natural completion, a new F9 start, pause/resume, and timeline seeking until the user explicitly turns it off.

## Unknown-song Piano Ensemble (F4)

- Select `Unknown-song Piano` under `Accompaniment (F4)`. No TXT score, song name, or advance knowledge of the other player's part is required.
- In Genshin, open a 21-key instrument and press `F4`. Domiso listens for about one stable bar. With a confirmed chord it joins sparsely; if harmony stays ambiguous but beat and meter are stable, it answers only on downbeats with one octave-related melody note.
- To verify the key path first, keep the 21-key instrument focused and press `Shift+F4`; it sends one middle key only. If this probe sounds but F4 does not, investigate capture/recognition rather than permissions or key mapping.
- The status bar exposes `LISTENING / BEAT LOCKED / HARMONY LOCKED / JOINING / RECOVERING`, BPM, meter, chord, and confidence. `RECOVERING` is silent reacquisition, not hidden off-score output.
- Lost rhythm, lost game focus, prolonged silence, or a missed deadline clears every pending note immediately. The harmony-ambiguous fallback is limited to one octave-related note per bar and cannot invent a chord or emit a multi-note voicing.
- For cleaner recognition, mute game BGM, ambience, voices, and desktop notifications so the loopback contains mainly the live instrument. Restart F4 after changing the Windows output device.
- F4 captures the Windows default game/Console output. If Genshin is routed per-app to a monitor, virtual cable, or another headset, restore it to the default device. Diagnostics distinguish no capture packets, a silent endpoint, audio that is too quiet, and audible input whose beat is not locked; only the first two report `NO AUDIO INPUT`.
- An unfamiliar monophonic melody does not uniquely determine its harmony. The engine therefore uses sparse confirmed-chord roots when possible and a single octave melody answer when it cannot confirm harmony. Genshin instruments have no velocity or pedal, so every output remains a short, restrained key batch.
- The F4 unknown-song engine is independent of the loaded TXT, F9 playback, and F11 Human Play. Drum modes keep their existing behavior.

## MIDI to TXT
- The Genshin target now includes `literal_melodylock_ensemble`, which emits synchronized Melody Lead A and Harmony/Bass B ensemble TXT files.
- Progress JSON updates retry transient Windows file locks. A status-file failure is non-fatal and no longer aborts TXT generation.
- Conversion logs force UTF-8 so non-ASCII song names and errors remain readable.

## Per-Game TXT Lists
- Yihuan, Genshin, and Sky keep separate file paths, selected indices, and recent folders.
- Changing Game on the main UI switches the active list. The `Library` selector in TXT List switches the game and list together.
- `Folder` filters generated files for the active game. `Add` remains unfiltered, and a file may be added to more than one list.
- On first launch, the legacy `[txtlist]` is classified into the three profiles while the old section remains intact for rollback.
- Lists store paths only; score files are never moved, copied, or rewritten.

## Voice Switch
- Optimized TXT scores can contain explicit `; Voice A`, `; Voice B`, and `; Voice C` section labels.
- `Voice A` is melody, `Voice B` is harmony, and `Voice C` is bass.
- Press `F6` during F9 score playback to switch between the full arrangement and the selected target at the next note/chord onset.
- Press `Shift+F6` to choose `Melody A`, `Harmony B`, `Bass C`, or `Accompaniment B+C`. The default target is `Accompaniment B+C`.
- Existing TXT files are read only; Domiso does not rewrite them.
- The F6 selection persists across score changes. Scores without the selected explicit Voice labels safely play in Full mode for that score while keeping the selected F6 state for the next compatible score.
- Voice switching applies to F9 game auto-play, not MIDI Listen or F4 live accompaniment.

## Human Play (F11)
- `F11` adds score-aware live-performance behavior to F9 auto-play without rewriting the TXT/DMS score.
- It uses uneven note-to-note hesitation and recovery, phrase breaths, touch-length variation, hand lag, missed inner-note catch-up, false starts, phrase-aware retries, and short melody-only recovery.
- In safe rests it can add diatonic neighbor turns or ascending/descending scale runs that finish before the next original melody note.
- Generated notes use a separate runtime queue. Turning F11 off cancels improvisation while preserving delayed copies of original score notes.
- Human Play requires `Voice FULL`; it does not affect F4 accompaniment or MIDI Listen.

## Yihuan 36-Key Layout
- Natural-note rows:
  - High octave: `Q W E R T Y U`
  - Middle octave: `A S D F G H J`
  - Low octave: `Z X C V B N M`
- Semitone rule:
  - `Shift + key` plays the higher semitone shown by the game UI.
  - `Ctrl + key` plays the lower semitone shown by the game UI.
- DoMiSo note range supported by this app is MIDI `48-83`, equivalent to `-1` through `+7` with accidentals inside the three octaves.

## Notes
- This copy is intended as a local customized fork.
- Auto-update is disabled to avoid pulling releases from the original Genshin project.
- For semitone-heavy scores, use the Yihuan-compatible generator or write DoMiSo accidentals directly.

