"""Builds real-photo cell datasets in ml/data/cells/ from the v2_train split
of the Sudoku Dataset (github.com/wichtounet/sudoku_dataset, CC-BY-4.0).

The photos are rectified by the app's own GridDetector, through
`flutter test test/digits/warp_photos_test.dart`, so `flutter` must be on
PATH. The v2_test split is the project's benchmark (`fixtures/images/`): its
photos are never opened here. Its labels are read for one purpose, to leave
out every training photo that shows a puzzle the benchmark also shows, since
the dataset photographs the same printed page several times.
"""

import json
import os
import pathlib
import subprocess

import cv2
import numpy as np

from fetch_data import DATA, ROOT
from preprocess import WARPED, extract_cells

DATASET = DATA / "sudoku_dataset"
WARPS = DATA / "real" / "train_warps"
PACKAGE = ROOT.parent / "packages" / "sudoku_vision"
VARIANTS = 24  # re-rectifications per training photo, besides the detector's
VAL_EVERY = 5  # every 5th puzzle is validation, not training
SEED = 5_000_000

# Photos taken with the page turned: quarter turns counter-clockwise that
# bring the rectified grid upright. The labels describe the upright puzzle.
TURNS = {
    "image1031": 1,
    "image1036": 1,
    "image1038": 1,
    "image1039": 1,
    "image1043": 1,
    "image1083": 2,
}


def split_names(name):
    return [line.strip() for line in (DATASET / "datasets" / f"{name}.desc").read_text().split()]


def puzzle(name):
    """The labels of a photo, the same for every photo and turn of a page."""
    rows = (DATASET / "images" / f"{name}.dat").read_text().split("\n")[2:11]
    grid = np.array([[int(v) for v in row.split()] for row in rows])
    return min(tuple(np.rot90(grid, turns).ravel()) for turns in range(4))


def photos():
    """(training photos, validation photos) from v2_train.

    A puzzle is in one set only, and no puzzle of the benchmark is in either,
    so validation and benchmark measure pages the model has never seen.
    """
    benchmark = {puzzle(pathlib.Path(path).stem) for path in split_names("v2_test")}
    pages = {}
    for path in sorted(split_names("v2_train")):
        key = puzzle(pathlib.Path(path).stem)
        if key not in benchmark:
            pages.setdefault(key, []).append(DATASET / path)
    train, val = [], []
    for index, key in enumerate(sorted(pages)):
        (val if index % VAL_EVERY == 0 else train).extend(pages[key])
    return train, val


def labels_in_frame(name):
    """The 81 labels laid out as the rectified grid shows them."""
    rows = (DATASET / "images" / f"{name}.dat").read_text().split("\n")[2:11]
    upright = np.array([[int(v) for v in row.split()] for row in rows])
    return np.rot90(upright, -TURNS.get(name, 0)).ravel()


def rectify():
    WARPS.mkdir(parents=True, exist_ok=True)
    listing = WARPS / "list.txt"
    listing.write_text("\n".join(str(p) for p in sum(photos(), [])) + "\n")
    env = dict(os.environ, WARP_LIST=str(listing), WARP_OUT=str(WARPS))
    subprocess.run(
        ["flutter", "test", "test/digits/warp_photos_test.dart"], cwd=PACKAGE, env=env, check=True
    )


def variant(rng, photo, corners):
    """The photo rectified again with slightly different corners and focus."""
    side = np.linalg.norm(corners - np.roll(corners, -1, axis=0), axis=1).mean()
    moved = corners + np.clip(rng.normal(0, 0.004, (4, 2)), -0.012, 0.012) * side
    target = np.float32([[0, 0], [WARPED, 0], [WARPED, WARPED], [0, WARPED]])
    matrix = cv2.getPerspectiveTransform(moved.astype(np.float32), target)
    warped = cv2.warpPerspective(
        photo, matrix, (WARPED, WARPED), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE
    ).astype(np.float32)
    if rng.random() < 0.5:
        warped = cv2.GaussianBlur(warped, (0, 0), rng.uniform(0.3, 1.6))
    warped = warped * rng.uniform(0.7, 1.0) + rng.normal(0, rng.uniform(0, 5), warped.shape)
    return np.clip(warped, 0, 255).astype(np.uint8)


def cells(warped, name):
    crops, found = extract_cells(warped)
    upright = np.rot90(crops[found], TURNS.get(name, 0), axes=(1, 2))
    return upright, found, labels_in_frame(name)


def save(split, results):
    found = np.stack([r[1] for r in results])
    np.savez_compressed(
        DATA / "cells" / f"{split}.npz",
        crops=np.concatenate([r[0] for r in results]),
        found=found,
        labels=np.stack([r[2] for r in results]),
        handwritten=np.zeros(found.shape, bool),
    )
    print(f"{split}: {len(results)} grids, {int(found.sum())} cells with ink")


def main():
    rectify()
    detected = json.loads((WARPS / "corners.json").read_text())
    train_photos, val_photos = photos()
    train, val = [], []
    for path in val_photos:
        if detected.get(path.stem) is not None:
            val.append(cells(cv2.imread(str(WARPS / f"{path.stem}.png"), cv2.IMREAD_GRAYSCALE), path.stem))
    for index, path in enumerate(train_photos):
        name = path.stem
        if detected.get(name) is None:
            continue
        exact = cv2.imread(str(WARPS / f"{name}.png"), cv2.IMREAD_GRAYSCALE)
        train.append(cells(exact, name))
        photo = cv2.imread(str(path), cv2.IMREAD_GRAYSCALE)
        rng = np.random.default_rng(SEED + index)
        corners = np.float32(detected[name])
        train.extend(cells(variant(rng, photo, corners), name) for _ in range(VARIANTS))
    (DATA / "cells").mkdir(parents=True, exist_ok=True)
    save("real_train", train)
    save("real_val", val)


if __name__ == "__main__":
    main()
