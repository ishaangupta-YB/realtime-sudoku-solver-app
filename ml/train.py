"""Trains DigitNet on ml/data/cells/train.npz and saves ml/runs/digits.pt."""

import math
import pathlib

import numpy as np
import torch
import torch.nn.functional as F

from fetch_data import DATA
from model import DigitNet

RUNS = pathlib.Path(__file__).parent / "runs"
SEED = 20261228
EPOCHS = 14
BATCH = 512
BLANK_SHARE = 0.03  # all-black crops added as class 0


def load_cells(name):
    """Crops of the cells that had ink, with their labels."""
    data = np.load(DATA / "cells" / f"{name}.npz")
    return data["crops"], data["labels"][data["found"]]


def augment(batch, generator):
    """Small random affine jitter, done on the training device."""
    n = batch.shape[0]

    def rand(low, high):
        return torch.empty(n, device=batch.device).uniform_(low, high, generator=generator)

    angle = rand(-6, 6) * math.pi / 180
    shear = rand(-0.12, 0.12)
    sx, sy = rand(0.88, 1.1), rand(0.88, 1.1)
    theta = torch.zeros(n, 2, 3, device=batch.device)
    theta[:, 0, 0] = torch.cos(angle) / sx
    theta[:, 0, 1] = (-torch.sin(angle) + shear) / sx
    theta[:, 1, 0] = torch.sin(angle) / sy
    theta[:, 1, 1] = torch.cos(angle) / sy
    theta[:, :, 2] = torch.stack([rand(-0.08, 0.08), rand(-0.08, 0.08)], dim=1)
    grid = F.affine_grid(theta, batch.shape, align_corners=False)
    return F.grid_sample(batch, grid, padding_mode="zeros", align_corners=False)


def accuracy(model, crops, labels, device):
    model.eval()
    correct = 0
    with torch.no_grad():
        for start in range(0, len(crops), 4096):
            x = torch.from_numpy(crops[start : start + 4096]).to(device).float().div(255).unsqueeze(1)
            correct += (model(x).argmax(1).cpu().numpy() == labels[start : start + 4096]).sum()
    return correct / len(crops)


def main():
    torch.manual_seed(SEED)
    device = torch.device("mps" if torch.backends.mps.is_available() else "cpu")
    crops, labels = load_cells("train")
    blanks = int(len(crops) * BLANK_SHARE)
    crops = np.concatenate([crops, np.zeros((blanks, 28, 28), np.uint8)])
    labels = np.concatenate([labels, np.zeros(blanks, labels.dtype)])
    val_crops, val_labels = load_cells("val")
    print(f"train {len(crops)} cells, class counts {np.bincount(labels, minlength=10)}")

    x_all = torch.from_numpy(crops).to(device)
    y_all = torch.from_numpy(labels).to(device)
    model = DigitNet().to(device)
    steps = EPOCHS * math.ceil(len(crops) / BATCH)
    optimizer = torch.optim.AdamW(model.parameters(), lr=2e-3, weight_decay=1e-4)
    schedule = torch.optim.lr_scheduler.OneCycleLR(optimizer, max_lr=4e-3, total_steps=steps)
    order_rng = torch.Generator().manual_seed(SEED)
    augment_rng = torch.Generator(device=device).manual_seed(SEED)

    for epoch in range(EPOCHS):
        model.train()
        order = torch.randperm(len(crops), generator=order_rng).to(device)
        total = 0.0
        for start in range(0, len(order), BATCH):
            index = order[start : start + BATCH]
            x = augment(x_all[index].float().div(255).unsqueeze(1), augment_rng)
            loss = F.cross_entropy(model(x), y_all[index])
            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            optimizer.step()
            schedule.step()
            total += loss.item() * len(index)
        val = accuracy(model, val_crops, val_labels, device)
        print(f"epoch {epoch + 1}: loss {total / len(order):.4f}, val cell accuracy {val:.5f}", flush=True)

    RUNS.mkdir(exist_ok=True)
    torch.save(model.state_dict(), RUNS / "digits.pt")
    print(f"saved {RUNS / 'digits.pt'}")


if __name__ == "__main__":
    main()
