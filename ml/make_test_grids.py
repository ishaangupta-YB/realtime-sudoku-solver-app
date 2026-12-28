"""Writes the fixtures for the Dart tests in
packages/sudoku_vision/test/digits/fixtures/: synthetic photos in fonts and
handwriting the model never trained on, their labels, and the crops that
preprocess.py extracts from them (to hold the Dart port to the reference)."""

import json
import pathlib

import cv2

import synth
from preprocess import extract_cells

OUT = pathlib.Path(__file__).parents[1] / "packages/sudoku_vision/test/digits/fixtures"
PRINTED, HANDWRITTEN = 12, 4
SEED = 4_000_000


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    fonts = synth.font_paths("heldout")
    handwriting = synth.mnist_digits(train=False)
    index = []
    for i in range(PRINTED + HANDWRITTEN):
        kind = "printed" if i < PRINTED else "handwritten"
        rate = 0.0 if kind == "printed" else 1.0
        warped, labels, _ = synth.sample(SEED + i, fonts, handwriting, rate)
        crops, found = extract_cells(warped)
        mosaic = crops.reshape(9, 9, 28, 28).transpose(0, 2, 1, 3).reshape(252, 252)
        name = f"{kind}_{i:02d}"
        cv2.imwrite(str(OUT / f"{name}.png"), warped)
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
