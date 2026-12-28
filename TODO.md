# TODO

Tick an item only when it is merged-ready with tests passing.

## Phase 0: foundation

- [x] Toolchain spike: `opencv_dart` with `dnn` passes a test on macOS; debug
      builds succeed for macOS and Android arm64 with `camera`,
      `camera_desktop` and `opencv_dart`
- [x] Repo layout, package contracts, AGENTS.md, CI
- [ ] Live camera frame streaming confirmed on a real device (no camera on the
      build machine)

## Phase 1A: solver (`packages/sudoku_solver/`)

- [x] `solveSudoku` with uniqueness detection
- [x] `verifySolution`, written independently of the solver
- [x] Tests: easy to hardest known puzzles, invalid, unsolvable, multi-solution
- [x] Benchmark with measured timings in the handoff note

## Phase 1B: grid detection (`packages/sudoku_vision/lib/src/grid/`, `fixtures/`)

- [ ] `GridDetector` implementation: locate grid, order corners, warp
- [ ] Labelled fixture photos with licences
- [ ] Tests on fixtures: corner error and detection rate, plus no-grid frames
- [ ] Measured per-frame time in the handoff note

## Phase 1C: digit recognition (`ml/`, `packages/sudoku_vision/lib/src/digits/`, `packages/sudoku_vision/assets/`)

- [ ] Training pipeline and reproducible export to `digits.onnx`
- [ ] `DigitRecognizer` implementation on OpenCV DNN
- [ ] Held-out accuracy, including empty cells, in the handoff note
- [ ] Dart test that loads the model and reads rendered grids

## Phase 1D: app shell (`app/`)

- [ ] Camera permission setup for Android and macOS
- [ ] `FrameSource` implementations: live camera, video file, still image
- [ ] Camera preview screen and visual design, light and dark
- [ ] Widget tests

## Phase 2: integration (`app/`)

- [ ] Background isolate pipeline: detect, recognize, solve, verify
- [ ] Voting across frames before a puzzle is accepted
- [ ] AR overlay projected with the grid perspective
- [ ] Frame rate and latency measured on both platforms

## Phase 3: verification and release

- [ ] Accuracy benchmark over all fixtures
- [ ] macOS end-to-end run from recorded video
- [ ] Android build and device or emulator run
- [ ] Release builds: APK and macOS app
- [ ] README with usage, screenshots and measured results
