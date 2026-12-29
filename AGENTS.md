# Agent instructions

Read this, `TODO.md`, `docs/ARCHITECTURE.md` and `docs/CONTRACTS.md` before
changing anything.

## Rules

- Work only in this repository, on your own branch, and open a PR. Never push
  to `main`.
- The public APIs in `docs/CONTRACTS.md` are frozen. If you need a change,
  stop and say so in your PR description instead of changing them.
- Stay inside the paths your phase owns (listed in `TODO.md`). Do not edit
  another phase's files.
- In `TODO.md`, tick only items in your own section.
- When you finish, add `docs/handoff/<phase-id>.md`: what was built, how to
  run and test it, measured numbers, known gaps.
- Commit small and often with imperative subjects, e.g.
  `Add bitmask solver`. No AI attribution trailers.
- Never commit secrets, datasets, build output or model checkpoints. The only
  committed model file is `packages/sudoku_vision/assets/digits.onnx`.
- Every third-party image, font or dataset needs a licence that allows
  redistribution, recorded next to it.

## Correctness bar

- A solution may be shown only after `verifySolution` passes.
- Report measured accuracy and timings. Do not state numbers you did not
  measure.
- New code needs tests. A bug fix needs a test that failed before it.

## Checks before every push

```sh
# packages/sudoku_solver
dart format . && dart analyze --fatal-infos && dart test
# packages/sudoku_vision and app
dart format . && flutter analyze && flutter test
```

## Environment notes

- Flutter 3.50.1, Dart 3.14. `opencv_dart` builds OpenCV from source through
  CMake on first build (several minutes); it needs `cmake` and `ninja`.
- OpenCV modules are selected under `hooks.user_defines.dartcv4` in the
  pubspec of the package being built. `dnn` is off unless listed there.
- On Apple silicon build Android with `--target-platform android-arm64`. The
  x86_64 ABI fails there because the NDK's `yasm` is an Intel binary.
- Keep `hooks.user_defines.dartcv4.ios.deployment_target` in
  `app/pubspec.yaml` at 14.0: OpenCV 4.13 built for iOS 15 or later cannot
  open video files.
- Test the app in an iOS simulator with `app/tool/run_app_test_ios.sh`.
- iOS camera access needs `NSCameraUsageDescription` in
  `app/ios/Runner/Info.plist`.
- macOS camera access needs `NSCameraUsageDescription` and the
  `com.apple.security.device.camera` entitlement.
