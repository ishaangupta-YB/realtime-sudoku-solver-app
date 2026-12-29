# Digit test fixtures

Written by `ml/make_test_grids.py`; do not edit by hand.

- `<name>.png`: a synthetic 450x450 rectified grid, as the grid detector
  would hand it over.
- `<name>_cells.png`: the 9x9 mosaic of 28x28 crops that `ml/preprocess.py`
  cuts from it. The Dart `CellExtractor` must reproduce it byte for byte.
- `index.json`: the true digits (0 = empty) and which cells the reference
  found ink in.

Printed digits are rendered with the `heldout` fonts in
`ml/fonts_manifest.txt`, from github.com/google/fonts at the commit pinned in
`ml/fetch_data.py` (SIL Open Font License 1.1 under `ofl/`, Apache License 2.0
under `apache/`). Handwritten digits are from the MNIST test set (Yann LeCun,
Corinna Cortes, Christopher Burges; Creative Commons Attribution-Share Alike
3.0).
