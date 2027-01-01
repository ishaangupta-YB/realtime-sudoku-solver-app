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
- Once found, the grid is followed from frame to frame by optical flow on its
  100 line crossings (`GridFollower`). The detector then only looks around
  where the grid should be and corrects the position; when it misses, in blur
  or behind a hand, the followed position serves for up to a second.
- A puzzle is accepted after two looks in a row that read all 81 cells the
  same and are sure of every digit, or else after a vote over six or more. The
  solution is shown only after `verifySolution` passes. Once settled, only
  every third frame is read again.
- The result for a frame is ready when a later frame is already on screen, so
  the overlay is drawn where the grid will be in that one, from its speed and
  the last change of it (`ScanSnapshot.cornersAt`).
- Light lines on a dark page, as on a screen in dark mode, are read from the
  negative.
- The overlay maps cell centres of the unit grid to screen with the
  homography from the detected corners, and draws only the cells that were
  empty in the puzzle.

## Choices

- **Flutter**: one codebase with native Android, iOS and macOS desktop targets.
- **OpenCV via `opencv_dart`**: FFI bindings, same code on every platform.
- **Classical grid detection**: the grid is one large quadrilateral, so
  thresholding and contour search are enough and cheap. A learned detector
  such as YOLO answers a different question: it gives a box around the grid,
  while the overlay needs its corners to a fraction of a cell.
- **No ARKit or ARCore**: they place things in a room, and need a moment of
  movement to find a surface first. Here the page itself is the reference and
  is found in every frame, moving page or moving phone alike, with the same
  code on every platform.
- **Small CNN on OpenCV DNN**: no second inference runtime to ship.
- **Pure Dart solver**: no native build step; AOT-compiled.

## Platform support

Android (arm64), iOS 15+ and macOS 12+.

What differs in the camera frames:

| | Rotation | Front camera |
| --- | --- | --- |
| Android | Turned upright by the app | Preview mirrored, frames not |
| iOS | Already upright | Preview and frames mirrored |
| macOS | Already upright | Neither (mirroring is switched off) |

`CameraFrameSource` evens these out, so later stages always get upright,
un-mirrored frames that match the preview.
