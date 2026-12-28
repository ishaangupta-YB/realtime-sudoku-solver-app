"""Trains DigitNet on the synthetic and real cells in ml/data/cells/ and saves
ml/runs/digits.pt."""

import math
import pathlib

import numpy as np
import torch
import torch.nn.functional as F

from fetch_data import DATA
from model import DigitNet

RUNS = pathlib.Path(__file__).parent / "runs"
SEED = 20261228
EPOCHS = 16
BATCH = 512
REAL_REPEAT = 3  # real photos are few; show them three times per epoch
TURNED_SHARE = 0.2  # of each batch, shown sideways or upside down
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
    batch = F.grid_sample(batch, grid, padding_mode="zeros", align_corners=False)
    # Ink density varies with the print and the exposure: bend the gray
    # levels both ways. The brightest pixel stays 1, as extraction leaves it.
    gamma = torch.exp(rand(-0.6, 0.6)).view(n, 1, 1, 1)
    return batch.clamp(0, 1) ** gamma


def calibrate(model, sets, device):
    """The temperature that makes the softmax confidence honest on held-out
    cells, by minimising their negative log-likelihood.

    Real and synthetic validation cells count the same in total, whatever
    their numbers. Returns (temperature, NLL before, NLL after).
    """
    model.eval()
    logits, labels, weights = [], [], []
    with torch.no_grad():
        for crops, y in sets:
            for start in range(0, len(crops), 4096):
                x = torch.from_numpy(crops[start : start + 4096]).to(device).float().div(255).unsqueeze(1)
                logits.append(model(x).cpu().double())
            labels.append(torch.from_numpy(y.astype(np.int64)))
            weights.append(torch.full((len(y),), 1 / len(y), dtype=torch.double))
    logits, labels, weights = torch.cat(logits), torch.cat(labels), torch.cat(weights)

    def loss(temperature):
        return float((F.cross_entropy(logits / temperature, labels, reduction="none") * weights).sum())

    candidates = np.exp(np.linspace(np.log(0.5), np.log(5), 400))
    best = min(candidates, key=loss)
    return float(best), loss(1.0), loss(best)


def turned_targets():
    """Soft targets [quarter turns, digit] -> 10 classes for a turned glyph.

    A digit on its side or upside down is no digit, so its target is spread
    evenly over 1..9: the model learns to be unsure, which is how the
    recognizer tells which way up the page is. Exceptions are the glyphs
    that are digits when upside down.
    """
    unsure = torch.full((10,), 1 / 9)
    unsure[0] = 0
    targets = unsure.repeat(4, 10, 1)
    targets[0] = torch.eye(10)
    targets[:, 0] = torch.eye(10)[0]  # specks stay specks
    half_turn = targets[2]
    half_turn[6], half_turn[9], half_turn[8] = torch.eye(10)[9], torch.eye(10)[6], torch.eye(10)[8]
    half_turn[1] = (torch.eye(10)[1] + unsure) / 2  # a bare stroke is still a 1
    return targets


def turn_some(x, y, targets, generator):
    """Turns a share of the batch by one to three quarter turns."""
    turns = torch.randint(1, 4, y.shape, device=x.device, generator=generator)
    keep = torch.rand(y.shape, device=x.device, generator=generator) >= TURNED_SHARE
    turns[keep] = 0
    x = x.clone()
    for k in range(1, 4):
        x[turns == k] = torch.rot90(x[turns == k], k, dims=(2, 3))
    return x, targets[turns, y]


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
    real_crops, real_labels = load_cells("real_train")
    crops = np.concatenate([crops] + [real_crops] * REAL_REPEAT)
    labels = np.concatenate([labels] + [real_labels] * REAL_REPEAT)
    blanks = int(len(crops) * BLANK_SHARE)
    crops = np.concatenate([crops, np.zeros((blanks, 28, 28), np.uint8)])
    labels = np.concatenate([labels, np.zeros(blanks, labels.dtype)])
    val_crops, val_labels = load_cells("val")
    real_val = load_cells("real_val")
    real_hard = load_cells("real_val_hard")
    print(f"train {len(crops)} cells, class counts {np.bincount(labels, minlength=10)}")

    x_all = torch.from_numpy(crops).to(device)
    y_all = torch.from_numpy(labels).to(device)
    model = DigitNet().to(device)
    steps = EPOCHS * math.ceil(len(crops) / BATCH)
    optimizer = torch.optim.AdamW(model.parameters(), lr=2e-3, weight_decay=1e-4)
    schedule = torch.optim.lr_scheduler.OneCycleLR(optimizer, max_lr=4e-3, total_steps=steps)
    order_rng = torch.Generator().manual_seed(SEED)
    augment_rng = torch.Generator(device=device).manual_seed(SEED)
    targets = turned_targets().to(device)

    for epoch in range(EPOCHS):
        model.train()
        order = torch.randperm(len(crops), generator=order_rng).to(device)
        total = 0.0
        for start in range(0, len(order), BATCH):
            index = order[start : start + BATCH]
            x = augment(x_all[index].float().div(255).unsqueeze(1), augment_rng)
            x, target = turn_some(x, y_all[index], targets, augment_rng)
            loss = F.cross_entropy(model(x), target)
            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            optimizer.step()
            schedule.step()
            total += loss.item() * len(index)
        val = accuracy(model, val_crops, val_labels, device)
        real = accuracy(model, *real_val, device)
        hard = accuracy(model, *real_hard, device)
        print(
            f"epoch {epoch + 1}: loss {total / len(order):.4f}, "
            f"val cell accuracy synthetic {val:.5f}, real {real:.5f}, degraded real {hard:.5f}",
            flush=True,
        )

    # Bake the temperature into the last layer, so that the exported model's
    # softmax is the calibrated confidence and nothing else has to know.
    temperature, before, after = calibrate(
        model, [(val_crops, val_labels), real_hard], device
    )
    print(f"temperature {temperature:.3f}: validation NLL {before:.4f} -> {after:.4f}")
    with torch.no_grad():
        model.classifier.weight.div_(temperature)
        model.classifier.bias.div_(temperature)

    RUNS.mkdir(exist_ok=True)
    torch.save(model.state_dict(), RUNS / "digits.pt")
    print(f"saved {RUNS / 'digits.pt'}")


if __name__ == "__main__":
    main()
