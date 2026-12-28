# fixtures

Labelled sudoku photos for accuracy tests.

- `images/<name>.jpg`: the photo.
- `images/<name>.json`: `{"cells": [81 ints, row-major, 0 = empty],
  "corners": [[x, y] x 4, TL TR BR BL], "source": "...", "license": "..."}`.

Only add images whose licence allows redistribution, and record it.
