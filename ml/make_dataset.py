"""Builds the cell datasets in ml/data/cells/ from synthetic photos.

Every split is produced by the same extraction the app runs, so the model
sees exactly what it will see at run time.
"""

import multiprocessing
import sys

import numpy as np

import synth
from fetch_data import DATA
from preprocess import extract_cells

# name: (font role, MNIST train split?, handwriting rate, grids, seed base)
SPLITS = {
    "train": ("train", True, 0.4, 16000, 0),
    "val": ("train", True, 0.4, 1000, 1_000_000),
    # Fonts and handwriting never seen in training:
    "test_printed": ("heldout", False, 0.0, 3000, 2_000_000),
    "test_handwritten": ("heldout", False, 1.0, 2000, 3_000_000),
}

_state = {}


def _init(role, mnist_train, rate):
    _state["fonts"] = synth.font_paths(role)
    _state["handwriting"] = synth.mnist_digits(mnist_train) if rate > 0 else None
    _state["rate"] = rate


def _one(seed):
    warped, labels, handwritten = synth.sample(
        seed, _state["fonts"], _state["handwriting"], _state["rate"]
    )
    crops, found = extract_cells(warped)
    return crops[found], found, labels, handwritten


def build(name):
    role, mnist_train, rate, grids, base = SPLITS[name]
    with multiprocessing.Pool(initializer=_init, initargs=(role, mnist_train, rate)) as pool:
        results = pool.map(_one, range(base, base + grids), chunksize=16)
    out = DATA / "cells"
    out.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(
        out / f"{name}.npz",
        crops=np.concatenate([r[0] for r in results]),  # found cells, grid order
        found=np.stack([r[1] for r in results]),
        labels=np.stack([r[2] for r in results]),
        handwritten=np.stack([r[3] for r in results]),
    )
    found = np.stack([r[1] for r in results])
    print(f"{name}: {grids} grids, {int(found.sum())} cells with ink")


if __name__ == "__main__":
    for split in sys.argv[1:] or SPLITS:
        build(split)
