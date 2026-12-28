import 'dart:typed_data';

import '../types.dart';

/// Reads the 81 cells of a rectified grid.
abstract class DigitRecognizer {
  /// [modelBytes] is the content of `assets/digits.onnx`.
  factory DigitRecognizer(Uint8List modelBytes) =>
      throw UnimplementedError('Phase 1C');

  /// [warped] is [GridDetection.warped]. Returns 81 readings, row-major.
  List<CellReading> recognize(Uint8List warped);

  void dispose();
}
