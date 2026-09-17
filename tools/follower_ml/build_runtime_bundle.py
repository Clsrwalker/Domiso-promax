from __future__ import annotations

import argparse
import json
import shutil
from pathlib import Path

import torch

from .common import INSTRUMENTS, NOTE_COUNT, SAMPLE_RATE, sha256_file
from .features import FEATURE_DIM, FFT_SIZE, HOP_SAMPLES, MEL_BINS, WINDOW_SAMPLES


def main() -> int:
    parser = argparse.ArgumentParser(description="Build a hashed follower model bundle.")
    parser.add_argument("output_root", type=Path)
    parser.add_argument("--harmonic-checkpoint", type=Path, required=True)
    parser.add_argument("--harmonic-onnx", type=Path, required=True)
    parser.add_argument("--leaping-checkpoint", type=Path, required=True)
    parser.add_argument("--leaping-onnx", type=Path, required=True)
    parser.add_argument("--lyre-checkpoint", type=Path, required=True)
    parser.add_argument("--lyre-onnx", type=Path, required=True)
    args = parser.parse_args()
    args.output_root.mkdir(parents=True, exist_ok=True)
    inputs = {
        "HarmonicKey": (args.harmonic_checkpoint, args.harmonic_onnx),
        "LeapingSpiritPiano": (args.leaping_checkpoint, args.leaping_onnx),
        "Lyre": (args.lyre_checkpoint, args.lyre_onnx),
    }
    models: dict[str, dict] = {}
    for instrument, (checkpoint_path, onnx_path) in inputs.items():
        checkpoint = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
        destination = args.output_root / f"{instrument}.onnx"
        if onnx_path.resolve() != destination.resolve():
            shutil.copyfile(onnx_path, destination)
        config = checkpoint["model_config"]
        models[instrument] = {
            "file": destination.name,
            "sha256": sha256_file(destination),
            "threshold": float(checkpoint["threshold"]),
            "hidden_layers": int(config["gru_layers"]),
            "hidden_dim": int(config["hidden_dim"]),
            "checkpoint_epoch": int(checkpoint["epoch"]),
            "validation": checkpoint["metrics"],
        }
    manifest = {
        "format": 1,
        "sample_rate": SAMPLE_RATE,
        "hop_samples": HOP_SAMPLES,
        "window_samples": WINDOW_SAMPLES,
        "fft_size": FFT_SIZE,
        "mel_bins": MEL_BINS,
        "feature_dim": FEATURE_DIM,
        "note_count": NOTE_COUNT,
        "instruments": list(INSTRUMENTS),
        "models": models,
    }
    manifest_path = args.output_root / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(manifest_path)
    for instrument, record in models.items():
        print(f"{instrument}: {record['sha256']} F1={record['validation']['event_f1']:.4f}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
