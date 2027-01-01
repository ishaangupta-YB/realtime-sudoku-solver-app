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

- [x] `GridDetector` implementation: locate grid, order corners, warp
- [x] Labelled fixture photos with licences
- [x] Tests on fixtures: corner error and detection rate, plus no-grid frames
- [x] Measured per-frame time in the handoff note

## Phase 1C: digit recognition (`ml/`, `packages/sudoku_vision/lib/src/digits/`, `packages/sudoku_vision/assets/`)

- [x] Training pipeline and reproducible export to `digits.onnx`
- [x] `DigitRecognizer` implementation on OpenCV DNN
- [x] Held-out accuracy, including empty cells, in the handoff note
- [x] Dart test that loads the model and reads rendered grids

## Phase 1D: app shell (`app/`)

- [x] Camera permission setup for Android and macOS
- [x] `FrameSource` implementations: live camera, video file, still image
- [x] Camera preview screen and visual design, light and dark
- [x] Widget tests

## Phase 2: integration (`app/`)

- [x] Background isolate pipeline: detect, recognize, solve, verify
- [x] Voting across frames before a puzzle is accepted
- [x] AR overlay projected with the grid perspective
- [ ] Frame rate and latency measured on both platforms (macOS measured, see
      `docs/handoff/2.md`; Android not: no device or emulator on the build
      machine)

## Phase 3: verification and release

- [x] Accuracy benchmark over all fixtures
- [x] macOS end-to-end run from recorded video
- [x] Android build and device or emulator run (emulator only, see `docs/handoff/3C.md`; no physical phone yet)
- [x] Release builds: APK and macOS app
- [x] README with usage, screenshots and measured results

## Phase 4: iPhone (`app/ios/`)

- [x] iOS target: signing left to the user, permissions, icons
- [x] Upright, un-mirrored frames from the iOS cameras (unit tests only)
- [x] Video files open on iOS
- [x] Simulator run over the samples and all fixtures
- [x] iPhone release build in CI (unsigned)
- [ ] Run on a physical iPhone with the live camera

## Phase 5: hand-held speed and alignment (`app/lib/pipeline/`, `app/lib/ui/solution_overlay.dart`, `packages/sudoku_vision/lib/src/grid/`)

- [x] Benchmark with a simulated hand-held camera
- [x] Detector finds small and steep grids and cannot hang
- [x] Grid followed between frames, overlay predicted to the frame on screen
- [x] Accepted after two clear looks
- [ ] Speed and alignment measured on a physical iPhone
