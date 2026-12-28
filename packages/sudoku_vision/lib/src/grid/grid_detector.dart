import '../types.dart';

/// Finds the sudoku grid in a frame and rectifies it.
abstract class GridDetector {
  factory GridDetector() => throw UnimplementedError('Phase 1B');

  /// Returns null when no grid is confidently found.
  GridDetection? detect(GrayFrame frame);

  void dispose();
}
