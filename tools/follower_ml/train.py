from __future__ import annotations

import argparse
import json
import time
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F
from torch import Tensor
from torch.utils.data import DataLoader

from .common import INSTRUMENTS, NOTE_COUNT
from .dataset import SyntheticFollowerDataset
from .features import CausalFeatureExtractor, FEATURE_DIM
from .metrics import EventMetrics, binary_onset_events
from .model import CausalFollowerModel, ModelConfig, parameter_count


def focal_bce(logits: Tensor, targets: Tensor, *, alpha: float, gamma: float = 2.0) -> Tensor:
    loss = F.binary_cross_entropy_with_logits(logits, targets, reduction="none")
    probabilities = torch.sigmoid(logits)
    p_t = probabilities * targets + (1.0 - probabilities) * (1.0 - targets)
    alpha_t = alpha * targets + (1.0 - alpha) * (1.0 - targets)
    return (alpha_t * torch.pow(1.0 - p_t, gamma) * loss).mean()


def masked_multilabel_bce(logits: Tensor, targets: Tensor, mask: Tensor, positive_weight: float) -> Tensor:
    weights = torch.ones(logits.shape[-1], device=logits.device) * positive_weight
    loss = F.binary_cross_entropy_with_logits(logits, targets, pos_weight=weights, reduction="none")
    expanded = mask.expand_as(loss)
    return (loss * expanded).sum() / expanded.sum().clamp_min(1.0)


def loss_for(outputs: dict[str, Tensor], targets: dict[str, Tensor]) -> tuple[Tensor, dict[str, float]]:
    attack_target = targets["onset"].amax(dim=-1, keepdim=True)
    event_mask = (targets["onset"].amax(dim=-1, keepdim=True) >= 0.99).to(outputs["pitch"].dtype)
    attack = focal_bce(outputs["attack"], attack_target, alpha=0.82, gamma=1.6)
    pitch = masked_multilabel_bce(outputs["pitch"], targets["onset"], event_mask, 8.0)
    active = F.binary_cross_entropy_with_logits(outputs["active"], targets["active"])
    retrigger = masked_multilabel_bce(outputs["retrigger"], targets["retrigger"], event_mask, 10.0)
    melody = masked_multilabel_bce(outputs["melody"], targets["melody"], event_mask, 10.0)
    instrument = F.cross_entropy(outputs["instrument"], targets["instrument"])
    total = attack * 2.5 + pitch * 1.4 + active * 0.35 + retrigger * 0.30 + melody * 0.45 + instrument * 0.10
    details = {
        "attack": float(attack.detach()),
        "pitch": float(pitch.detach()),
        "active": float(active.detach()),
        "retrigger": float(retrigger.detach()),
        "melody": float(melody.detach()),
        "instrument": float(instrument.detach()),
    }
    return total, details


def move_targets(targets: dict[str, Tensor], device: torch.device) -> dict[str, Tensor]:
    return {name: value.to(device, non_blocking=True) for name, value in targets.items()}


@torch.inference_mode()
def evaluate(
    model: CausalFollowerModel,
    features: CausalFeatureExtractor,
    loader: DataLoader,
    device: torch.device,
    threshold: float,
) -> dict[str, float]:
    model.eval()
    totals: list[float] = []
    thresholds = sorted({0.10, 0.15, 0.20, 0.25, 0.30, 0.35, 0.40, 0.50, float(threshold)})
    metrics_by_threshold = {candidate: EventMetrics() for candidate in thresholds}
    instrument_correct = 0
    instrument_total = 0
    for waveform, targets in loader:
        waveform = waveform.to(device)
        targets = move_targets(targets, device)
        outputs, _ = model(features(waveform))
        loss, _ = loss_for(outputs, targets)
        totals.append(float(loss))
        probabilities = (
            torch.sigmoid(outputs["attack"]) * torch.sigmoid(outputs["pitch"])
        ).cpu().numpy()
        target_events = (targets["onset"].cpu().numpy() >= 0.99)
        for batch_index in range(probabilities.shape[0]):
            for candidate, candidate_metrics in metrics_by_threshold.items():
                candidate_metrics.update(
                    binary_onset_events(probabilities[batch_index], candidate),
                    target_events[batch_index],
                )
        instrument_correct += int(
            (outputs["instrument"].argmax(dim=-1) == targets["instrument"]).sum().item()
        )
        instrument_total += int(waveform.shape[0])
    selected_threshold, metrics = max(
        metrics_by_threshold.items(), key=lambda item: (item[1].f1, item[1].recall)
    )
    return {
        "loss": float(np.mean(totals)) if totals else 0.0,
        "event_threshold": selected_threshold,
        "event_precision": metrics.precision,
        "event_recall": metrics.recall,
        "event_f1": metrics.f1,
        "instrument_accuracy": instrument_correct / max(1, instrument_total),
        "tp": metrics.true_positive,
        "fp": metrics.false_positive,
        "fn": metrics.false_negative,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Train Domiso's causal 21-key follower.")
    parser.add_argument("asset_root", type=Path)
    parser.add_argument("output_root", type=Path)
    parser.add_argument("--epochs", type=int, default=12)
    parser.add_argument("--steps-per-epoch", type=int, default=180)
    parser.add_argument("--batch-size", type=int, default=24)
    parser.add_argument("--frames", type=int, default=192)
    parser.add_argument("--validation-samples", type=int, default=384)
    parser.add_argument("--workers", type=int, default=2)
    parser.add_argument("--learning-rate", type=float, default=8e-4)
    parser.add_argument("--threshold", type=float, default=0.50)
    parser.add_argument("--seed", type=int, default=20260819)
    parser.add_argument("--resume", type=Path, default=None, help="Checkpoint to initialize from; --epochs is additional epochs.")
    parser.add_argument("--encoder-dim", type=int, default=160)
    parser.add_argument("--hidden-dim", type=int, default=128)
    parser.add_argument("--gru-layers", type=int, default=2)
    parser.add_argument("--instrument", choices=("all", *INSTRUMENTS), default="all")
    args = parser.parse_args()

    torch.manual_seed(args.seed)
    np.random.seed(args.seed)
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    args.output_root.mkdir(parents=True, exist_ok=True)
    forced_instrument = None if args.instrument == "all" else INSTRUMENTS.index(args.instrument)
    train_dataset = SyntheticFollowerDataset(
        args.asset_root,
        length=args.steps_per_epoch * args.batch_size,
        frames=args.frames,
        seed=args.seed,
        split="train",
        forced_instrument=forced_instrument,
    )
    validation_dataset = SyntheticFollowerDataset(
        args.asset_root,
        length=args.validation_samples,
        frames=args.frames,
        seed=args.seed,
        split="validation",
        forced_instrument=forced_instrument,
    )
    loader_options = {
        "batch_size": args.batch_size,
        "num_workers": args.workers,
        "pin_memory": device.type == "cuda",
        # Recreate workers each epoch so the synthetic seed advances and every
        # epoch contains genuinely new performances.
        "persistent_workers": False,
    }
    train_loader = DataLoader(train_dataset, shuffle=True, **loader_options)
    validation_loader = DataLoader(validation_dataset, shuffle=False, **loader_options)
    feature_extractor = CausalFeatureExtractor().to(device)
    resume_checkpoint = None
    if args.resume is not None:
        resume_checkpoint = torch.load(args.resume, map_location="cpu", weights_only=False)
        model_config = ModelConfig(**resume_checkpoint["model_config"])
    else:
        model_config = ModelConfig(
            encoder_dim=args.encoder_dim,
            hidden_dim=args.hidden_dim,
            gru_layers=args.gru_layers,
        )
    model = CausalFollowerModel(model_config).to(device)
    if resume_checkpoint is not None:
        model.load_state_dict(resume_checkpoint["model"])
    optimizer = torch.optim.AdamW(model.parameters(), lr=args.learning_rate, weight_decay=1e-4)
    if resume_checkpoint is not None and "optimizer" in resume_checkpoint:
        optimizer.load_state_dict(resume_checkpoint["optimizer"])
    scaler = torch.amp.GradScaler("cuda", enabled=device.type == "cuda")
    best_f1 = -1.0
    history: list[dict] = []
    print(
        f"device={device} features={FEATURE_DIM} parameters={parameter_count(model):,} "
        f"train={len(train_dataset)} validation={len(validation_dataset)}"
    )

    first_epoch = int(resume_checkpoint.get("epoch", 0)) + 1 if resume_checkpoint else 1
    last_epoch = first_epoch + args.epochs - 1
    for epoch in range(first_epoch, last_epoch + 1):
        started = time.perf_counter()
        train_dataset.set_epoch(epoch)
        model.train()
        running = 0.0
        for waveform, targets in train_loader:
            waveform = waveform.to(device, non_blocking=True)
            targets = move_targets(targets, device)
            optimizer.zero_grad(set_to_none=True)
            # FFT power can exceed float16 before log compression. Keep the fixed
            # front-end in float32 and autocast only the learned network.
            with torch.no_grad():
                model_features = feature_extractor(waveform)
            with torch.autocast(device_type=device.type, dtype=torch.float16, enabled=device.type == "cuda"):
                outputs, _ = model(model_features)
                loss, _ = loss_for(outputs, targets)
            scaler.scale(loss).backward()
            scaler.unscale_(optimizer)
            torch.nn.utils.clip_grad_norm_(model.parameters(), 3.0)
            scaler.step(optimizer)
            scaler.update()
            running += float(loss.detach())
        metrics = evaluate(model, feature_extractor, validation_loader, device, args.threshold)
        record = {
            "epoch": epoch,
            "train_loss": running / max(1, len(train_loader)),
            **metrics,
            "seconds": time.perf_counter() - started,
        }
        history.append(record)
        print(json.dumps(record, sort_keys=True))
        checkpoint = {
            "format": 1,
            "model_config": model.config.to_dict(),
            "model": model.state_dict(),
            "optimizer": optimizer.state_dict(),
            "epoch": epoch,
            "metrics": metrics,
            "instruments": list(INSTRUMENTS),
            "note_count": NOTE_COUNT,
            "feature_dim": FEATURE_DIM,
            "threshold": metrics["event_threshold"],
        }
        torch.save(checkpoint, args.output_root / "last.pt")
        if metrics["event_f1"] > best_f1:
            best_f1 = metrics["event_f1"]
            torch.save(checkpoint, args.output_root / "best.pt")
    (args.output_root / "history.json").write_text(
        json.dumps(history, indent=2) + "\n", encoding="utf-8"
    )
    print(f"best event F1={best_f1:.4f}: {args.output_root / 'best.pt'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
