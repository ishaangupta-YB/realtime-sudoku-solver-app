# Architecture

## Pipeline

```
FrameSource -> GrayFrame -> GridDetector -> GridDetection
            -> DigitRecognizer -> 81 CellReading -> frame voting
            -> solveSudoku -> verifySolution -> AR overlay
```

- `FrameSource` (app) yields upright grayscale frames from the camera, a
  video file or a still image. File sources exist so the full pipeline can be
  tested without a camera.
- Detection, recognition and solving run in a background isolate. The UI
  isolate only draws. Frames are dropped, never queued.
- A puzzle is accepted only after the same reading wins a vote across several
  frames. The solution is shown only after `verifySolution` passes.
- The overlay maps cell centres of the unit grid to screen with the
  homography from the detected corners, and draws only the cells that were
  empty in the puzzle.

## Choices

- **Flutter**: one codebase with native Android and macOS desktop targets.
- **OpenCV via `opencv_dart`**: FFI bindings, same code on both platforms.
- **Classical grid detection**: the grid is one large quadrilateral, so
  thresholding and contour search are enough and cheap. Revisit only if
  fixture accuracy is not good enough.
- **Small CNN on OpenCV DNN**: no second inference runtime to ship.
- **Pure Dart solver**: no native build step; AOT-compiled.

## Platform support

Android (arm64) and macOS 12+.
