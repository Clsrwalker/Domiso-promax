from __future__ import annotations

from dataclasses import asdict, dataclass

import torch
from torch import Tensor, nn

from .common import INSTRUMENTS, NOTE_COUNT
from .features import FEATURE_DIM


@dataclass(frozen=True)
class ModelConfig:
    feature_dim: int = FEATURE_DIM
    encoder_dim: int = 160
    hidden_dim: int = 128
    gru_layers: int = 2
    note_count: int = NOTE_COUNT
    instrument_count: int = len(INSTRUMENTS)

    def to_dict(self) -> dict:
        return asdict(self)


class CausalFollowerModel(nn.Module):
    def __init__(self, config: ModelConfig | None = None) -> None:
        super().__init__()
        self.config = config or ModelConfig()
        self.normalizer = nn.LayerNorm(self.config.feature_dim)
        self.encoder = nn.Sequential(
            nn.Linear(self.config.feature_dim, self.config.encoder_dim),
            nn.SiLU(),
            nn.Dropout(0.08),
            nn.Linear(self.config.encoder_dim, self.config.encoder_dim),
            nn.SiLU(),
        )
        self.gru = nn.GRU(
            self.config.encoder_dim,
            self.config.hidden_dim,
            num_layers=self.config.gru_layers,
            batch_first=True,
            dropout=0.08 if self.config.gru_layers > 1 else 0.0,
        )
        self.attack_head = nn.Linear(self.config.hidden_dim, 1)
        self.pitch_head = nn.Linear(self.config.hidden_dim, self.config.note_count)
        self.active_head = nn.Linear(self.config.hidden_dim, self.config.note_count)
        self.retrigger_head = nn.Linear(self.config.hidden_dim, self.config.note_count)
        self.melody_head = nn.Linear(self.config.hidden_dim, self.config.note_count)
        self.instrument_head = nn.Linear(self.config.hidden_dim, self.config.instrument_count)

    def initial_hidden(self, batch: int, *, device: torch.device | None = None) -> Tensor:
        return torch.zeros(
            self.config.gru_layers,
            batch,
            self.config.hidden_dim,
            device=device,
        )

    def forward(self, features: Tensor, hidden: Tensor | None = None) -> tuple[dict[str, Tensor], Tensor]:
        encoded = self.encoder(self.normalizer(features))
        states, next_hidden = self.gru(encoded, hidden)
        outputs = {
            "attack": self.attack_head(states),
            "pitch": self.pitch_head(states),
            "active": self.active_head(states),
            "retrigger": self.retrigger_head(states),
            "melody": self.melody_head(states),
            "instrument": self.instrument_head(states.mean(dim=1)),
        }
        return outputs, next_hidden


class OnnxFollowerWrapper(nn.Module):
    def __init__(self, model: CausalFollowerModel) -> None:
        super().__init__()
        self.model = model

    def forward(self, features: Tensor, hidden: Tensor) -> tuple[Tensor, Tensor, Tensor, Tensor, Tensor, Tensor, Tensor]:
        outputs, next_hidden = self.model(features, hidden)
        return (
            outputs["attack"],
            outputs["pitch"],
            outputs["active"],
            outputs["retrigger"],
            outputs["melody"],
            outputs["instrument"],
            next_hidden,
        )


def parameter_count(model: nn.Module) -> int:
    return sum(parameter.numel() for parameter in model.parameters())
