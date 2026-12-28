# Contracts

These APIs are frozen for Phase 1. The source of truth is the code; this file
explains intent.

## `sudoku_solver` (`lib/sudoku_solver.dart`)

- `SolveResult solveSudoku(Uint8List cells)`: 81 row-major cells, 0 = empty.
  Returns `solved` only when exactly one solution exists. Synchronous and
  isolate-safe. Never throws on bad input; returns `invalidPuzzle`.
- `bool verifySolution(Uint8List puzzle, Uint8List solution)`: independent
  rule check. Shares no logic with the solver.

## `sudoku_vision` (`lib/sudoku_vision.dart`)

- `GrayFrame`: upright 8-bit luma with `rowStride`. Plain data.
- `GridDetector().detect(GrayFrame) -> GridDetection?`: `corners` in frame
  pixels ordered TL, TR, BR, BL; `warped` is 450 x 450 gray, tightly packed,
  covering the outer grid border edge to edge. Null when unsure: a missed
  frame is cheap, a wrong grid is not.
- `DigitRecognizer(modelBytes).recognize(warped) -> List<CellReading>`: 81
  readings, row-major; digit 0 = empty; confidence 0..1.
- Both classes are created and used inside one isolate and must be disposed.
  Replace the throwing factory with one that returns your implementation.

## Model (`packages/sudoku_vision/assets/digits.onnx`)

- Input `1x1x28x28` float32 in 0..1, white digit on black background.
- Output `1x10` logits. Class 0 = empty cell, 1..9 = digits.
- Must load with OpenCV 4.13 `dnn.readNetFromONNX`.
- Must cover printed digits in common newspaper and book fonts; handwritten
  digits are a stretch goal.

## `app` (`lib/frame_source.dart`)

- `FrameSource`: `frames` stream of `GrayFrame`, `start()`, `stop()`.
  Rotation is applied before a frame is emitted.
