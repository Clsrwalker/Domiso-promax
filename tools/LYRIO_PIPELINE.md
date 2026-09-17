# Lyrio Pipeline

`lyrio_pipeline.py` provides a repeatable flow:

1. Analyze MIDI
2. Recommend best profile
3. Auto-convert to Lyrio txt
4. Generate manual-arrangement analysis report
5. Compare outputs by playability

## Commands

### Analyze only

```powershell
python tools/lyrio_pipeline.py analyze "C:\path\song.mid" --json
```

### Convert only

```powershell
python tools/lyrio_pipeline.py convert "C:\path\song.mid" --profile auto --out-dir "d:\lyrio\txt"
```

### Full pipeline (recommended)

```powershell
python tools/lyrio_pipeline.py pipeline "C:\path\song.mid" --profile auto --out-dir "d:\lyrio\txt" --report-dir "d:\lyrio\txt"
```

### Compare two txt outputs

```powershell
python tools/lyrio_pipeline.py compare "d:\lyrio\txt\auto.txt" "d:\lyrio\txt\manual.txt"
```

## Profiles

- `piano_solo`: melody clarity first, sparse harmony
- `pop_ballad`: balanced default
- `epic_dense`: high density material, stronger layering
- `anime_op`: fast melody-forward profile

Use `--profile auto` to let script choose based on MIDI metrics.

