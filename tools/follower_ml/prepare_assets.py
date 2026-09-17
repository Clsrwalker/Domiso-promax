from __future__ import annotations

import argparse
from pathlib import Path

from .common import prepare_assets


def main() -> int:
    parser = argparse.ArgumentParser(description="Prepare the 63 licensed Genshin note samples.")
    parser.add_argument("source_root", type=Path)
    parser.add_argument("output_root", type=Path)
    args = parser.parse_args()
    records = prepare_assets(args.source_root.resolve(), args.output_root.resolve())
    print(f"prepared {len(records)} samples in {args.output_root.resolve()}")
    for instrument in sorted({record.instrument for record in records}):
        subset = [record for record in records if record.instrument == instrument]
        onset_ms = [record.onset_sample * 1000.0 / record.sample_rate for record in subset]
        print(
            f"{instrument}: {len(subset)} notes, onset {min(onset_ms):.1f}..{max(onset_ms):.1f} ms"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

