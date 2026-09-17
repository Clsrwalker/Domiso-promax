from __future__ import annotations

import argparse
import json
import time
from pathlib import Path

import numpy as np
import onnxruntime as ort
import torch
from torch.utils.data import DataLoader

from .common import INSTRUMENTS
from .dataset import SyntheticFollowerDataset
from .features import CausalFeatureExtractor, FEATURE_DIM, HOP_SAMPLES, assert_feature_parity
from .model import CausalFollowerModel, ModelConfig, OnnxFollowerWrapper
from .train import evaluate


def load_checkpoint(path: Path) -> tuple[dict, CausalFollowerModel]:
    checkpoint = torch.load(path, map_location="cpu", weights_only=False)
    model = CausalFollowerModel(ModelConfig(**checkpoint["model_config"]))
    model.load_state_dict(checkpoint["model"])
    model.eval()
    return checkpoint, model


def export_onnx(checkpoint: dict, model: CausalFollowerModel, output: Path) -> None:
    wrapper = OnnxFollowerWrapper(model).eval()
    features = torch.zeros(1, 8, FEATURE_DIM, dtype=torch.float32)
    hidden = model.initial_hidden(1)
    torch.onnx.export(
        wrapper,
        (features, hidden),
        output,
        input_names=["features", "hidden"],
        output_names=["attack", "pitch", "active", "retrigger", "melody", "instrument", "next_hidden"],
        dynamic_axes={
            "features": {0: "batch", 1: "frames"},
            "hidden": {1: "batch"},
            "attack": {0: "batch", 1: "frames"},
            "pitch": {0: "batch", 1: "frames"},
            "active": {0: "batch", 1: "frames"},
            "retrigger": {0: "batch", 1: "frames"},
            "melody": {0: "batch", 1: "frames"},
            "instrument": {0: "batch"},
            "next_hidden": {1: "batch"},
        },
        opset_version=17,
        do_constant_folding=True,
        dynamo=False,
    )


def verify_onnx(model: CausalFollowerModel, onnx_path: Path) -> dict[str, float]:
    rng = np.random.default_rng(20260819)
    features = rng.normal(0.0, 1.0, (1, 37, FEATURE_DIM)).astype(np.float32)
    hidden = np.zeros((model.config.gru_layers, 1, model.config.hidden_dim), dtype=np.float32)
    with torch.inference_mode():
        torch_outputs = OnnxFollowerWrapper(model)(torch.from_numpy(features), torch.from_numpy(hidden))
    session = ort.InferenceSession(str(onnx_path), providers=["CPUExecutionProvider"])
    onnx_outputs = session.run(None, {"features": features, "hidden": hidden})
    errors = [float(np.max(np.abs(reference.numpy() - actual))) for reference, actual in zip(torch_outputs, onnx_outputs)]
    single = features[:, :1]
    state = hidden
    started = time.perf_counter()
    iterations = 1000
    for _ in range(iterations):
        result = session.run(None, {"features": single, "hidden": state})
        state = result[-1]
    elapsed_ms = (time.perf_counter() - started) * 1000.0
    return {
        "max_abs_error": max(errors),
        "mean_frame_inference_ms": elapsed_ms / iterations,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Evaluate and optionally export a follower checkpoint.")
    parser.add_argument("asset_root", type=Path)
    parser.add_argument("checkpoint", type=Path)
    parser.add_argument("--samples", type=int, default=480)
    parser.add_argument("--frames", type=int, default=160)
    parser.add_argument("--batch-size", type=int, default=24)
    parser.add_argument("--onnx", type=Path, default=None)
    parser.add_argument("--only-instrument", choices=INSTRUMENTS, default=None)
    args = parser.parse_args()
    checkpoint, model = load_checkpoint(args.checkpoint)
    feature_extractor = CausalFeatureExtractor()
    results: dict[str, dict] = {}
    for augment_name, augment in (("clean", False), ("augmented", True)):
        for instrument_index, instrument in enumerate(INSTRUMENTS):
            if args.only_instrument is not None and instrument != args.only_instrument:
                continue
            dataset = SyntheticFollowerDataset(
                args.asset_root,
                length=args.samples,
                frames=args.frames,
                split="test",
                augment=augment,
                forced_instrument=instrument_index,
            )
            metrics = evaluate(
                model,
                feature_extractor,
                DataLoader(dataset, batch_size=args.batch_size, shuffle=False),
                torch.device("cpu"),
                float(checkpoint["threshold"]),
            )
            results[f"{augment_name}/{instrument}"] = metrics
    waveform, _ = SyntheticFollowerDataset(
        args.asset_root, length=1, frames=args.frames, split="test"
    )[0]
    parity_error = assert_feature_parity(waveform.numpy())
    report: dict = {
        "checkpoint": str(args.checkpoint.resolve()),
        "checkpoint_epoch": checkpoint["epoch"],
        "checkpoint_metrics": checkpoint["metrics"],
        "feature_parity_max_abs_error": parity_error,
        "slices": results,
    }
    if args.onnx is not None:
        args.onnx.parent.mkdir(parents=True, exist_ok=True)
        export_onnx(checkpoint, model, args.onnx)
        report["onnx"] = verify_onnx(model, args.onnx)
        report["onnx"]["path"] = str(args.onnx.resolve())
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
