# fixtures

Labelled sudoku photos for accuracy tests.

- `images/<name>.jpg`: the photo.
- `images/<name>.json`: `{"cells": [81 ints, row-major, 0 = empty],
  "corners": [[x, y] x 4, TL TR BR BL], "source": "...", "license": "..."}`.

Only add images whose licence allows redistribution, and record it.

## Conventions

- `corners` are the corners of the outer edge of the printed border, in pixels
  of the JPEG as stored, with pixel centres at integer coordinates. A corner
  may lie slightly outside the image when the border runs out of the frame.
- `cells` describe the printed givens, read with the puzzle upright.
- Optional keys: `dataset_corners` (the corners as published by the source,
  kept for an independent comparison), `attribution`, `device`.

## Sources

### `wichtounet_image*` (40 photos)

The 40 photos of the `v2_test` split of the
[Sudoku Dataset](https://github.com/wichtounet/sudoku_dataset) by Baptiste
Wicht, at commit `0db6de0`. Its README states: "The dataset and the images are
released under the CC-BY-4.0 License." The licence text is at
<https://creativecommons.org/licenses/by/4.0/>.

Changes made here:

- `cells` are taken from the dataset's `.dat` files unchanged.
- `corners` were re-measured. The dataset's own outlines (kept as
  `dataset_corners`) are hand-clicked and sit up to about 2 % of the grid side
  off the border. The values in `corners` come from a sub-pixel fit of the
  outer border edge, each checked by eye on a 6x enlargement. They are
  accurate to roughly 0.5 % of the grid side, and they were produced with the
  same kind of edge fit the detector uses, so they are not fully independent
  of it; `dataset_corners` is.
- `wichtounet_image1041.jpg` was rotated 90 degrees counter-clockwise and
  re-encoded so that the puzzle is upright. All other files are byte-identical
  to the source.
- In `wichtounet_image34.jpg` the top border lies on the first pixel row or
  just outside the frame; its top corners are extrapolated.
