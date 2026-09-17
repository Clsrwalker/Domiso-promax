# Lyrio 1.0.0

## Lyrio 1.0.0

全新名称与里拉琴图标。基于此前最新功能版本，保留 MIDI / TXT / DMS、游戏 UI、F4 听音与旋律记忆。主程序为 `Lyrio_v1.0.0.exe`，必须保留运行包内所有目录。用户数据保存在 `%LOCALAPPDATA%\Lyrio`，已有 Domiso 现场旋律记忆在首次启用时兼容迁移。以下旧版本条目为更名前的功能沿革。

Native player for Genshin, Sky and Neverness To Everness, with a desktop library, transparent game status HUD and direct MIDI / TXT / DMS loading.

## 4.6.6 F4 remembered melodies and timing

F4 can retain note and rhythm sequences heard during live following, then search them using several newly heard notes. This memory is separate from My Library and from any loaded TXT, MIDI or DMS. It stores note events, not raw audio, in `%LOCALAPPDATA%\Lyrio\F4\heard-melodies.sqlite3`.

Live memory and predictive synchronization are enabled in Settings by default. Prediction still waits for a reliable live match and at least three stable acoustic matches of the player's own sound to measure key-to-sound delay. Without a calibration profile, it waits for actual self-sound evidence instead of assuming a default delay. An unfamiliar melody continues through ordinary reactive following.

Synchronization can schedule one upcoming note from a confirmed remembered passage. It does not run a song autonomously or use the loaded score to replace what was heard. Losing the match, losing game focus or stopping F4 cancels pending predictions. A note already sent cannot be recalled if the other player stops immediately afterward. Repeated phrases, missed notes and overlapping players can still produce ambiguity or errors; this does not promise advance knowledge of unknown music or perfect synchronization.

If a familiar passage changes to a new ending, the next prediction may still follow the remembered ending before the changed note is heard. The offline variation check contains one such incorrect proposal; hearing the divergence cancels subsequent predictions.

## 4.6.5 F4 live-melody and echo fixes

Ordinary F4 follows the melody currently heard. Loading a TXT, MIDI or DMS does not automatically enable score guidance or rewrite detected notes to match that file. F9 score playback remains separate.

The model follower tracks key output and audible self-sound separately. A PLAY notification alone no longer suppresses same-note or octave candidates; self-echo handling requires acoustic evidence. The log's `sent` and `TRACE emit` fields count key-output attempts, not confirmed notes rendered by the game. This also covers following while the game's instrument screen is closed.

Offline regression still contains existing missed repeated notes. Matching audio can also confuse its source when both players use the same instrument and pitch within the echo matching window. These fixes do not establish perfect note recognition or source separation in real gameplay.

## 4.6.4 continuous F4 capture fix

Fixes invalid WASAPI loopback timestamps marking every continuous audio packet as a discontinuity and repeatedly clearing recognition state. Invalid timing now uses an explicitly estimated sample timeline; actual packet loss, overflow and long gaps still reset the recognizer. F4 diagnostics distinguish a silent endpoint from audible input without recognized notes. Basic F4 following works without an own-sound profile; joint recognition still requires valid calibration.

## 4.6.3 calibration startup fix

Fixes an invalid local-app-data variable producing drive-relative calibration job paths in normal launches. Calibration now resolves the real Windows user folder and checks job storage before stopping F4. Starting calibration stops automatic following so that only manually played notes are recorded; enable F4 again after calibration.

## 4.6.2 F4 own-sound calibration

The bundled F4 runtime now supports separate peer/own instrument selection, own-sound calibration, verification, import and optional joint recognition for Harmonic Key, Leaping Spirit Piano and Windsong Lyre. Python is not required. Same- and different-instrument performance still needs real-game evaluation.

In Settings → Live Follow, select both instruments and start calibration. Return to the Genshin instrument screen and play only your own instrument. Follow the transparent top-edge hints: 21 keys twice each, at least 5.9 seconds apart (about 4–6 minutes); completion saves automatically. Standard keys run low to high: `ZXCVBNM`, `ASDFGHJ`, `QWERTYU`. Enable joint recognition after calibration and press F4 in game. Changing the recognition option stops F4; press F4 again to restart.

After volume, instrument or output-device changes, use Verify Calibration and play the prompted low/middle/high keys twice each. Failed verification disables that profile and joint recognition; imported profiles require verification. F8 or leaving the game stops recording. Diagnostics opens `%LOCALAPPDATA%\Lyrio\F4`, containing recordings and reports. Calibration temporarily displays HUD guidance without changing the saved HUD preference. Manual key timing estimates latency; game volume changes require an explicit verification.

## 4.6.1 bounded phrase replay

Fixes F11 treating a missing phrase anchor as zero and restarting the song when an error occurs at a phrase boundary. Automatic retries now use already-played groups of the selected voice, at most six beats and six seconds back, and never restart the entire score. Without a suitable local target, the player pauses, corrects the note and continues. Partial-phrase, whole-phrase and second practice passes remain available.

## 4.6.0 Human Play with voice selection

**F6 and F11 now work together in either activation order.** F6 selects A, B, C or B+C; F11 performs those selected notes with the full range of human behaviors. TXT and directly imported MIDI share this path.

Human Play remembers mistake locations, slows ahead of a retry, varies immediate/delayed/unnoticed awareness, and chooses between carrying on, filling a note, pausing, partial replay or a whole-phrase retry. Upcoming difficulty, accumulated pressure and fatigue influence the performance. Hands recover independently and can disrupt each other. Repeated keys, octave mistakes, premature entries and similar-phrase confusion join the existing wrong notes, false starts and uneven bursts. Phrase tempo drifts and recovers continuously, with slower endings, occasional second practice passes and brief simplification after recovery.

Traits vary by performance; actions depend on the music and state, so every song need not exhibit every error. Practice memory is bounded, scoped by score and selected voice, and lasts for this application run without changing score files.

## 4.5.2 game HUD layout

Playback status, speed and shortcut hints now sit directly below the top progress bar. Centered text, smaller secondary hints and restrained spacing keep the lower game interface clear.

## 4.5.1 interaction fixes

Sidebar navigation, switches and selections now wait for matching player acknowledgements before accepting server state. Page transitions no longer fade from transparent. The target-game selector is wider. Run the executable from the complete extracted package.

## 4.6.0 quick start

Extract the complete Package and keep `midi_runtime`, `ui_runtime`, and `web` beside the executable. MIDI playback and explicit conversion need no separately installed Python. Choose the game, open a MIDI / TXT / DMS with **File**, then press **F9**. Loading adds the file to the library without starting playback.

The desktop window embeds WebView2 to render bundled local assets and transitions; playback remains in the native AHK engine. No browser or internet connection is needed for daily use. The modern interface requires Microsoft Edge WebView2 Runtime and .NET Framework 4.8; missing components fall back to the native interface. Closing the window hides it to the tray; More → Quit ends the application.

- Previous / next follow a stable queue independent of recent-file ordering. Search, game filters, sorting and pagination are available.
- MIDI applies the selected recipe to numeric events without generating or reading TXT. Defaults: `literal_melodylock`, `sky_melodylock`, `yihuan_melodylock`. Choices are remembered per song and game.
- `original` retains source timing, velocity and sustain while mapping pitches to the game's range. Arrangement recipes retain their own quantization and note selection. Sky handpan requires the corresponding in-game instrument.
- **F7** pauses/resumes; **F8** stops/resets or cancels preparation; **F9** starts from the beginning; **F10** toggles the game HUD. F4/F5/F6/F11/F12 retain live follow, mute, voice, human-play and chord behavior.
- The transparent HUD is click-through and appears only over the foreground target game. It works in composited windowed/borderless mode; exclusive fullscreen can prevent overlays from appearing.
- **MIDI** explicitly exports TXT, **Encryption** exports DMS. `original` cannot be losslessly serialized into the legacy score format, so select an arrangement recipe before DMS export. TXT stays editable; DMS shows public information only.
- Exit the old version before using the new one. Copy existing `setting.ini` to the extracted package to preserve preferences and library paths. Packages contain no personal library or caches.

See [Chinese usage](README_cn.md) for the complete shortcut table.

## Yihuan target profile
- Game: `Neverness To Everness`
- Main process: `HTGame.exe`
- Fallback process: `NTEGame.exe`
- Game folder: `D:\Neverness To Everness`
- Project folder: `D:\lyrio\Lyrio`

## What Changed
- Rebranded the app to Yihuan / Neverness To Everness.
- Switched process detection to `HTGame.exe`, with `NTEGame.exe` as a fallback.
- Kept the newer playback features: progress slider, pause/resume from paused position, and playback hotkeys.
- Switched the playable keyboard model to Yihuan's 36-key piano: 21 natural notes plus 15 semitone notes.
- Kept standard Lyrio accidental syntax: `#` for sharp and `b` for flat, for example `1#`, `3b`, `+5#`.
- Updated the main UI with white/gray surfaces and clear task sections.
- Updated the tray menu to open the Yihuan game folder.

## Usage
1. Start `Neverness To Everness` and enter the piano UI.
2. Open `Lyrio.ahk` or the compiled executable.
3. Use `File` to open MIDI / TXT / DMS; TXT can still be edited.
4. Use `Listen` for MIDI preview.
5. Use `Play` to auto-play into the game.
6. Hotkeys: `F4` live accompaniment, `Shift+F4` one-key output probe, `F5` mute/resume game output, `F6` voice switch, `Shift+F6` choose the target voice, `F7` pause/resume, `F8` stop/reset, `F9` start from beginning, `F10` HUD visibility, `F11` Human Play, and `F12` Human Chord.

## Output Mute (F5)

- Press `F5` or click `Mute OFF / ON` at any time to suppress or restore F9 game-key output. The F5 button is on the same mode row as F6, F11, and F12. The playhead and progress bar keep moving while muted.
- Restoring output starts with the next scheduled score event at the current position; skipped notes are never replayed or caught up.
- F5 does not pause the score and does not affect F4 live accompaniment, MIDI Listen, or manual keyboard input. F6 voice changes still commit at the next score onset while muted, so output resumes with the currently selected voice.
- F5, F6, F11, and F12 keep their current state when loading, editing, or switching scores. F5 also remains muted across F8 stop, natural completion, a new F9 start, pause/resume, and timeline seeking until the user explicitly turns it off.

## ML Real-Time Melody Follow (F4)

The following entries record earlier implementations. For the ordinary F4 model follower in 4.6.6, the live-melody and acoustic-evidence rules above take precedence over the historical score-guidance and key-timed echo rules.

- v4.4.7 moves locked TXT Voice A from post-event correction into the model's soft-posterior decision. AHK sends an 80 ms guide only when score alignment is reliable, independent acoustic evidence was seen within 1.2 seconds, and the next Voice-A onset is due. The model still requires a strong causal attack, at least 68% of the ordinary pitch threshold for that exact key, and no more than a 10% gap from the strongest live candidate. SCORE events cannot train Session or score alignment, preventing a self-confirming TXT loop. No attack, no matching acoustic energy, a clear live variation, an unlocked score, or bad alignment all remain acoustic-only. `choose SCORE / scorePrior` diagnose every applied score prior.
- v4.4.5 addresses wrong, missing, and extra notes found in live logs. F4 republishes the current TXT Voice A at start; only near-tied live candidates retain the established octave, while a clear real leap is unchanged. The redundant `attack>=0.56` soft-onset gate is removed in favor of the bounded 8 ms confirmation. Ambiguous same-degree octave echoes within 160 ms of local output are blocked, while a clear single candidate still passes. Per-event `decoderDrop / gateDrop / followDrop / emit` traces and an `octEcho` counter make the next recording directly auditable.
- v4.4.4 tightens the no-release fast path and adds a rapid-melody guard for random notes during fast runs. It silently drops only low-confidence, acoustic-only large jumps or reversals within 160 ms; confident fast steps, repeats, and genuine leaps still copy the live source pitch without rewriting the melody. Status adds `rapidDrop / fastBypass` diagnostics.
- v4.4.3 preserves up to four acoustically supported candidates for each real onset and fuses acoustic evidence, the Session phrase prior, and light melodic continuity. Session may recover a just-below-onset candidate but cannot invent an unsupported pitch. Model events are no longer forced to at least 86% confidence: weak evidence is dropped, ambiguous events receive only an approximately 8 ms local confirmation, and locked TXT Voice A corrects only when Top-K contains acoustic support. Status adds `cand / choose / gap / gateDrop` diagnostics.
- v4.4.2 adds an online Session learner scoped exactly to one `F4 on -> F4 off` run. Only high-confidence, non-local-echo peer events enter memory. It estimates BPM and learns transposition-invariant interval/rhythm phrases and repeated sections; a rest longer than four seconds starts a fresh phrase without discarding learned patterns. Stopping F4 terminates the helper and the next Session starts empty.
- Session and TXT Voice-A predictions are candidate priors only. They can re-rank a pitch already present in the current acoustic attack, but cannot synthesize an onset or press a key. Live following also remains audible during `ALIGNING / REACQUIRE`; Voice A supplies position, transpose, rhythm and disambiguation while whole-score contour reseeding recovers skips and repeated sections.
- A global acoustic-attack cluster now merges pitch heads that cross on adjacent 10-30 ms frames of one note/chord. A release, renewed attack peak, or strong new-pitch attack after at least 50 ms is required for another event, preserving real fast passages without a blunt fixed note interval.
- Direct-model articulation is Session-adaptive instead of a fixed 650 ms legato hold. Recent/predicted IOI keeps a key down for about 74% of the interval (75-520 ms), leaving a small breath while an earlier next onset still replaces the key immediately in one Event batch.
- v4.3.1 replaces the fixed 78 ms model tap with melodic key holding: a live model note remains down until the next recognized melody onset replaces it, with a 650 ms safety release at phrase endings. The next onset releases the previous key in the same Event batch; repeated pitches still receive a real up/down retrigger.
- Local echo suppression now follows that hold and lasts up to about 480 ms. The model retrigger path additionally requires a new high-confidence attack peak, so a sustained game-sample tail cannot recursively create repeated taps.
- v4.3.0 adds three dedicated causal ONNX models. Select `Follow - Harmonic Key`, `Follow - Leaping Spirit`, or `Follow - Windsong Lyre` to match the other performer's instrument before pressing F4. Python and a GPU are not required on the target computer.
- Audio is processed in 10 ms hops through a right-aligned 40 ms front end and a recurrent melody model. Offline streaming tests measured a 20 ms median acoustic decision delay; actual audible delay also includes Windows capture, scheduling, network/game rendering, and the selected output device.
- The model predicts 21-key onsets, chord membership, retriggers, and the melody voice. One recognized peer onset therefore creates at most one melody keypress; detected chords guide melody selection but are not mechanically replayed as full chords.
- Every Lyrio keydown sends a note-scoped `PLAY` command back to the helper. Only that pitch is disarmed for its bounded rendered tail, preventing the local game sound from recursively becoming repeated taps while unrelated peer notes remain available.
- A loaded TXT is not the acoustic detector. Explicit Voice A supplies position, transposition, duration, tempo and candidate weighting. Without usable Voice A, Session phrase memory still helps choose among live acoustic candidates. Extra notes from a different arrangement remain live-led.
- Model startup is asynchronous. If the packaged helper, model hash, or loopback endpoint fails to become ready within 6.5 seconds, F4 automatically falls back to the v4.2 spectral follower instead of affecting normal score playback.
- v4.2.0 used a bounded two-note TXT look-ahead. v4.4.2 disables that independent key-output path and retains its alignment candidate only for live-event disambiguation.
- v4.1.9 keeps the first scan and follow-up step at 8 ms. The first frame uses a 432-sample fast Hamming window, followed by the 600-sample confirmation window. Weak onsets receive up to fourteen attempts while the guarded first-frame and ordinary two-frame paths remain available.
- The hard echo window is 0–45 ms; 45–420 ms uses layered confirmation instead of unconditional loss. Only after 90 ms may an exact match to the next changed Voice-A pitch use the guarded first frame, preventing the score from rewriting local output echo into another note.
- When a legato note arrives before the preceding tail can rearm the normal onset gate, Voice-A timing plus a renewed energy attack may open a `legatoProbe` analysis candidate. The probe never emits by itself, cannot use the ordinary first-frame shortcut, and still requires consecutive live-pitch confirmation.
- A new `pitchProbe` handles smooth legato without an obvious energy attack: two consecutive expected-pitch bands must dominate local rebound and competing bands before strict analysis begins. This covers alternating trills and weak notes hidden under a preceding tail.
- The 0–45 ms interval remains unsafe; changed notes at 45–78 ms are no longer discarded and instead require three exact high-confidence frames. Echo recovery masks only the last emitted pitch, so an A-B-A trill can safely return to A instead of being suppressed by historical output.
- Same-note output now emits an up edge, removes the stale release token, then emits the new down edge. Repeated-note techniques are no longer swallowed merely because the previous long-duration key is still held.
- A loaded TXT contributes only an explicitly marked `Voice A`. Voice B/C, chords, bass, and unmarked parts never enter the guide. Without usable Voice A, `DIRECT` mode still shadows the detected live note but applies no TXT correction.
- Voice A locates the melody, estimates global transposition, predicts the next unconsumed melody note, and supplies its reference duration. Only a live note that actually matches Voice A consumes that guide onset. Extra ornaments in a different arrangement remain live-detected notes and cannot steal the next melody position.
- TXT no longer schedules independent predicted notes, catches up misses, or crosses rests. Initial acquisition and `REACQUIRE` keep following live audio while Voice A aligns in the background. Sustained disagreement releases the consumed cursor and reseeds across the whole score using interval contour, covering repeats, backward jumps and forward skips.
- Voice-A duration now holds the physical key for 70–650 ms and is capped before the next score onset, instead of reducing every note to an approximately 82 ms tap. Genshin instruments remain one-shot sounds, so holding cannot extend the sample itself.
- Status shows `DIRECT / ALIGNING / A-SYNCED / REACQUIRE`, `heard`, actual `follow`, Voice A, Session BPM/confidence, next candidate and phrase order, learned events, repeat hits, clustered attacks, live transposition, and recognition latency. Focus loss immediately releases keys and blocks output.
- The release script now emits a standalone EXE by default and does not create a ZIP.
- Profiles contain normalized spectral numbers derived from [Specy/genshin-music](https://github.com/Specy/genshin-music/tree/main/public/assets/audio/genshin), not redistributed MP3 files. Mute BGM, ambience, voices, and desktop notifications for cleaner alignment.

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
- Existing TXT files are read only; Lyrio does not rewrite them.
- The F6 selection persists across score changes. Scores without the selected explicit Voice labels safely play in Full mode for that score while keeping the selected F6 state for the next compatible score.
- Voice switching applies to F9 game auto-play, not MIDI Listen or F4 live accompaniment.

## Human Play (F11)
- `F11` adds score-aware live-performance behavior to F9 auto-play without rewriting the TXT/DMS score.
- It uses uneven note-to-note hesitation and recovery, phrase breaths, touch-length variation, hand lag, missed inner-note catch-up, false starts, phrase-aware retries, and short melody-only recovery.
- In safe rests it can add diatonic neighbor turns or ascending/descending scale runs that finish before the next original melody note.
- Generated notes use a separate runtime queue. Turning F11 off cancels improvisation while preserving delayed copies of original score notes.
- Human Play works with F6 voice selection and F12 chord shaping; it does not affect F4 accompaniment or MIDI Listen.

## Yihuan 36-Key Layout
- Natural-note rows:
  - High octave: `Q W E R T Y U`
  - Middle octave: `A S D F G H J`
  - Low octave: `Z X C V B N M`
- Semitone rule:
  - `Shift + key` plays the higher semitone shown by the game UI.
  - `Ctrl + key` plays the lower semitone shown by the game UI.
- Lyrio note range supported by this app is MIDI `48-83`, equivalent to `-1` through `+7` with accidentals inside the three octaves.

## Notes
- This copy is intended as a local customized fork.
- Auto-update is disabled to avoid pulling releases from the original Genshin project.
- For semitone-heavy scores, use the Yihuan-compatible generator or write Lyrio accidentals directly.

