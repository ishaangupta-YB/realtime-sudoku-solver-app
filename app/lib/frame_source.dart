import 'package:sudoku_vision/sudoku_vision.dart';

/// Where frames come from. The live camera and the file-backed sources used
/// for end-to-end tests all implement this, so the pipeline is identical.
abstract class FrameSource {
  /// Upright grayscale frames. Slow consumers must not cause buffering:
  /// drop frames rather than queue them.
  Stream<GrayFrame> get frames;

  Future<void> start();
  Future<void> stop();
}
