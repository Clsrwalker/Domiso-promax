# Domiso causal follower model

This package trains the acoustic part of Domiso's F4 melody follower.  The
network is deliberately limited to the 21 Genshin keys and is causal: it never
uses future audio.  Score following and output safety stay outside the model.

The licensed development samples come from `Specy/genshin-music` (MIT).  The
source MP3 files and generated training cache are not included in a Domiso
release.  Only the trained ONNX model and its manifest are distributable
runtime assets.

Run commands from the repository root:

```powershell
python -m tools.follower_ml.prepare_assets `
  third_party/genshin-music artifacts/follower_ml/assets
```

Train one causal model per source instrument (the release used 40--44 epochs,
256-frame batches, and an RTX 4080 SUPER):

```powershell
python -m tools.follower_ml.train artifacts/follower_ml/assets artifacts/follower_ml/harmonic `
  --instrument HarmonicKey --epochs 44
python -m tools.follower_ml.train artifacts/follower_ml/assets artifacts/follower_ml/leaping `
  --instrument LeapingSpiritPiano --epochs 43
python -m tools.follower_ml.train artifacts/follower_ml/assets artifacts/follower_ml/lyre `
  --instrument Lyre --epochs 40
```

Export and validate each checkpoint with `evaluate.py --onnx ...
--only-instrument ...`, then create the hash-checked manifest with
`build_runtime_bundle.py`.  The final online parity gate is:

```powershell
python -m tools.follower_ml.test_runtime `
  --manifest artifacts/follower_ml/runtime/manifest.json `
  --assets artifacts/follower_ml/assets --sequences 24
```

The v4.3.0 network has a causal MLP encoder, two 128-unit GRU layers, and
separate global-attack, 21-pitch, active-note, retrigger, melody, and
instrument heads (267,792 parameters).  Training mixes real key samples into
coherent random-walk phrases and chords, then varies gain, reflections,
colored noise, transients, and compression. Decision targets are 20 ms after
the acoustic onset so the right-aligned 40 ms pitch window never sees future
audio.

Held-out augmented streaming replay for the release models:

| Instrument | Precision | Recall | Event F1 | Median acoustic delay |
|---|---:|---:|---:|---:|
| Harmonic Key | 0.774 | 0.807 | 0.790 | 20 ms |
| Leaping Spirit Piano | 0.797 | 0.891 | 0.841 | 20 ms |
| Windsong Lyre | 0.886 | 0.910 | 0.898 | 20 ms |

ONNX Runtime CPU inference averaged about 0.06 ms per 10 ms frame and stayed
below 0.15 ms at p99 in that replay. These synthetic held-out metrics detect
regressions; they do not claim that arbitrary game mixes will achieve the same
score. F4 keeps the previous spectral path as a runtime fallback.

v4.4.2 adds two causal runtime layers without changing the ONNX weights:

- a global attack cluster that prevents adjacent pitch-head crossings from one
  chord/attack becoming a fabricated rapid melody run; and
- an F4-lifetime `SessionMelodyMemory` that learns only high-confidence events,
  estimates BPM, stores interval/rhythm transitions up to order six, and uses a
  repeated-phrase prediction only to re-rank pitches already present in the
  current acoustic event.

The Session state lives in the helper process, so stopping F4 clears it. The
same 24-sequence augmented replay after global clustering measured 0.773,
0.830, and 0.882 all-note event F1 respectively, with the median acoustic delay
unchanged at 20 ms. This gate intentionally counts every chord member, while
the production output is one melody note per global attack; clustered member
recall is therefore expected to be lower than the raw multi-pitch network
table above.

v4.4.3 keeps the same ONNX weights but preserves up to four acoustically
supported candidates per onset. Acoustic, Session, and light contour evidence
are fused before the hard melody choice; an unsupported prediction still cannot
create a note. The AHK bridge receives calibrated confidence, candidate scores,
and the decision margin/source, then applies a weak-event gate and a bounded
ambiguity delay.

v4.4.7 adds a short-lived score-to-model prior without changing the ONNX
weights. Once the online TXT follower is locked, AHK sends the next Voice-A key
and alignment confidence with an 80 ms TTL. The decoder may rescue that exact
key below the ordinary event threshold only when the same frame has a strong
causal attack, at least 68% of the normal pitch evidence, melody support, and a
posterior within 10% of the strongest live key. It may also resolve a near-tied
live chord candidate. The guide cannot create an onset, select an acoustically
absent TXT note, or replace a clear live variation.
Score-owned events are excluded from Session learning and score-alignment
observations, and a guide expires unless an independent acoustic event refreshed
the alignment within 1.2 seconds.

## Opt-in acoustic/reference experiment (2026-09-15)

The development path combines streaming onset descriptors, game-timbre NNLS
candidate evidence, and time-aligned own-output waveform references. It is not
WebRTC AEC3. An independently running legacy decoder provides fallback when a
reference cannot be verified. No trained model weights were changed.

`start_f4_reference.ps1` opens the source application with this path explicitly
enabled. Select the peer's instrument in the existing F4 settings; select our own
instrument independently using `-SelfInstrument Same`, `HarmonicKey`,
`LeapingSpiritPiano`, or `Lyre`. `Same` uses the peer's selected instrument and is
not automatic timbre detection. `-CheckOnly` validates without opening the app or
audio devices. Normal source launches and existing release EXEs retain the
bundled follower host.

```powershell
.\tools\start_f4_reference.ps1 -SelfInstrument Same -CheckOnly
.\tools\start_f4_reference.ps1 -SelfInstrument Lyre
```

The launcher requires the development bank at
`artifacts/f4-optimization-20260915/acoustic_templates.npz`. Rebuild it locally:

```powershell
python -m tools.follower_ml.acoustic_frontend artifacts/follower_ml/assets `
  artifacts/f4-optimization-20260915/acoustic_templates.npz
```

This bank contains sample waveforms and is not included in release assets.
The paired benchmark uses 111 fixed synthetic WAVs; a separate 36-case feedback
simulation lets emitted notes generate future own audio. These share the
training sample library and do not establish real multiplayer accuracy.

See [results, limitations and test commands](../../artifacts/f4-optimization-20260915/PROGRESS.md).
Large render delays, changed timbre/reverb, coincident same-note attacks, and
long own tails after capture discontinuities still require real-game validation.
