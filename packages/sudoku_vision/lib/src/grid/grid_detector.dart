import '../types.dart';
import 'classical_grid_detector.dart';

/// Finds the sudoku grid in a frame and rectifies it.
abstract class GridDetector {
  factory GridDetector() => ClassicalGridDetector();

  /// Returns null when no grid is confidently found.
  GridDetection? detect(GrayFrame frame);

  void dispose();
}
