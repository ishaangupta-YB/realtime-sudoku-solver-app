import 'dart:typed_data';

import '../types.dart';
import 'opencv_digit_recognizer.dart';

/// Reads the 81 cells of a rectified grid.
abstract class DigitRecognizer {
  /// [modelBytes] is the content of `assets/digits.onnx`.
  factory DigitRecognizer(Uint8List modelBytes) = OpenCvDigitRecognizer;

  /// [warped] is [GridDetection.warped]. Returns 81 readings, row-major.
  List<CellReading> recognize(Uint8List warped);

  void dispose();
}
