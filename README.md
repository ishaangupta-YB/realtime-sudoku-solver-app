# Realtime Sudoku Solver

Point a camera at a sudoku and the solution is drawn onto the live picture.
Runs on Android and macOS from one Flutter codebase.

Status: in development. See [TODO.md](TODO.md) for progress and
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the design.

## Layout

| Path | Contents |
| --- | --- |
| `app/` | Flutter app (Android, macOS): camera, pipeline, AR overlay, UI |
| `packages/sudoku_solver/` | Pure Dart solver and solution verifier |
| `packages/sudoku_vision/` | OpenCV grid detection and digit recognition |
| `ml/` | Training code for the digit classifier |
| `fixtures/` | Labelled sudoku photos for accuracy tests |
| `docs/` | Architecture, contracts and per-phase handoff notes |

## Build

Needs Flutter 3.50+, CMake and Ninja. Android also needs the NDK.

```sh
cd app
flutter run -d macos
flutter build apk --target-platform android-arm64
```
