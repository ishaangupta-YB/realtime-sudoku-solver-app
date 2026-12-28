"""Writes the fixtures for the Dart tests in
packages/sudoku_vision/test/digits/fixtures/: synthetic photos in fonts and
handwriting the model never trained on, their labels, and the crops that
preprocess.py extracts from them (to hold the Dart port to the reference).

With --crops-only the photos and labels already there are kept and only the
crops are extracted again: for a change to preprocess.py that should be
measured on the same photos as before."""

import json
import pathlib
import sys

import cv2

import synth
from preprocess import extract_cells

OUT = pathlib.Path(__file__).parents[1] / "packages/sudoku_vision/test/digits/fixtures"
PRINTED, HANDWRITTEN = 12, 4
SEED = 4_000_000


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    crops_only = "--crops-only" in sys.argv[1:]
    old = json.loads((OUT / "index.json").read_text()) if crops_only else None
    if not crops_only:
        fonts = synth.font_paths("heldout")
        handwriting = synth.mnist_digits(train=False)
    index = []
    for i in range(PRINTED + HANDWRITTEN):
        kind = "printed" if i < PRINTED else "handwritten"
        rate = 0.0 if kind == "printed" else 1.0
        name = f"{kind}_{i:02d}"
        if crops_only:
            warped = cv2.imread(str(OUT / f"{name}.png"), cv2.IMREAD_GRAYSCALE)
            labels = [int(d) for d in old[i]["digits"]]
        else:
            warped, labels, _ = synth.sample(SEED + i, fonts, handwriting, rate)
            cv2.imwrite(str(OUT / f"{name}.png"), warped)
        crops, found = extract_cells(warped)
        mosaic = crops.reshape(9, 9, 28, 28).transpose(0, 2, 1, 3).reshape(252, 252)
        cv2.imwrite(str(OUT / f"{name}_cells.png"), mosaic)
        index.append(
            {
                "name": name,
                "kind": kind,
                "digits": "".join(map(str, labels)),
                "has_ink": "".join("1" if f else "0" for f in found),
            }
        )
    (OUT / "index.json").write_text(json.dumps(index, indent=2) + "\n")
    print(f"wrote {len(index)} grids to {OUT}")


if __name__ == "__main__":
    main()
