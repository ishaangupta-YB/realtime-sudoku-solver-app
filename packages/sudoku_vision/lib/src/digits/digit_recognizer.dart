import 'dart:typed_data';

import '../types.dart';
import 'opencv_digit_recognizer.dart';

/// Reads the 81 cells of a rectified grid.
abstract class DigitRecognizer {
  /// [modelBytes] is the content of `assets/digits.onnx`.
  factory DigitRecognizer(Uint8List modelBytes) = OpenCvDigitRecognizer;

  /// [warped] is [GridDetection.warped]. Returns 81 readings, row-major, in
  /// the order of the image whichever way up the page lies in it.
  ///
  /// Without [quarterTurns] the digits are read in all four orientations and
  /// the one that reads best is used. A caller that already knows how the
  /// page lies passes it as [quarterTurns] (the meaning of the getter
  /// below); only that orientation is then read, which takes about a
  /// quarter of the network time.
  List<CellReading> recognize(Uint8List warped, {int? quarterTurns});

  /// How the page lay in the last grid read: the number of
  /// counter-clockwise quarter turns, 0..3, that bring it upright. After a
  /// call with a known orientation it is that orientation. Unchanged by a
  /// grid without digits.
  int get quarterTurns;

  void dispose();
}
