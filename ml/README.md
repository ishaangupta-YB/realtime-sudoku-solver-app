# ml

Trains the digit classifier (Phase 1C) and exports it to
`packages/sudoku_vision/assets/digits.onnx`. See docs/CONTRACTS.md for the
model input and output, and docs/handoff/1C.md for measured results.

```sh
cd ml
python3.12 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python fetch_data.py        # fonts, MNIST, real photos into data/ (ignored)
.venv/bin/python make_dataset.py      # synthetic photos -> cell crops
.venv/bin/python make_real_dataset.py # v2_train photos -> cell crops (needs flutter on PATH)
.venv/bin/python train.py             # runs/digits.pt (ignored)
.venv/bin/python export.py            # digits.onnx, checked in OpenCV DNN
.venv/bin/python evaluate.py          # held-out accuracy and timing
.venv/bin/python make_test_grids.py   # fixtures for the Dart tests (--crops-only keeps the photos)
```

| File | Purpose |
| --- | --- |
| `preprocess.py` | Reference cell extraction. `cell_extractor.dart` is its port and is tested byte for byte against it. |
| `synth.py` | Renders a sudoku page and simulates photographing it. |
| `make_real_dataset.py` | Rectifies the `v2_train` photos with the app's `GridDetector` and extracts their cells. Drops every photo whose puzzle is in `v2_test`, the benchmark in `fixtures/images/`, and never opens a `v2_test` photo. |
| `fonts_manifest.txt` | Fonts used, split into `train` and `heldout`. |

## Third-party data

Nothing downloaded is committed. `fetch_data.py` pins the sources:

- Fonts: github.com/google/fonts at the commit in `fetch_data.py`. Paths under
  `ofl/` are SIL Open Font License 1.1, under `apache/` Apache License 2.0.
- Handwriting: MNIST (Yann LeCun, Corinna Cortes, Christopher Burges),
  Creative Commons Attribution-Share Alike 3.0.
- Real photos: the Sudoku Dataset by Baptiste Wicht,
  github.com/wichtounet/sudoku_dataset at the commit in `fetch_data.py`,
  CC-BY-4.0. Only `v2_train` photos are used for training and validation, and only
  those whose puzzle is not in the benchmark split.
