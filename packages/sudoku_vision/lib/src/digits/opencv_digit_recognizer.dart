import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../types.dart';
import 'cell_extractor.dart';
import 'digit_recognizer.dart';

/// [DigitRecognizer] that runs `digits.onnx` on OpenCV DNN.
class OpenCvDigitRecognizer implements DigitRecognizer {
  OpenCvDigitRecognizer(Uint8List modelBytes)
    : _net = cv.Net.fromOnnxBytes(modelBytes);

  static const int _classes = 10;

  final cv.Net _net;
  final CellExtractor _extractor = CellExtractor();
  bool _disposed = false;

  @override
  List<CellReading> recognize(Uint8List warped) {
    if (_disposed) throw StateError('DigitRecognizer used after dispose');
    final cells = _extractor.extract(warped);
    // A cell with no ink is empty without asking the model.
    final readings = List<CellReading>.filled(81, const CellReading(0, 1));
    final inked = [
      for (var cell = 0; cell < 81; cell++)
        if (cells.hasInk[cell]) cell,
    ];
    if (inked.isEmpty) return readings;

    const area = cellInputSize * cellInputSize;
    final images = cv.VecMat.fromList([
      for (final cell in inked)
        cv.Mat.fromList(
          cellInputSize,
          cellInputSize,
          cv.MatType.CV_8UC1,
          Uint8List.sublistView(cells.crops, cell * area, (cell + 1) * area),
        ),
    ]);
    final blob = cv.blobFromImages(images, scalefactor: 1 / 255);
    _net.setInput(blob);
    final output = _net.forward();
    final bytes = output.data;
    final logits = bytes.buffer.asFloat32List(
      bytes.offsetInBytes,
      inked.length * _classes,
    );
    for (var i = 0; i < inked.length; i++) {
      readings[inked[i]] = _reading(logits, i * _classes);
    }
    output.dispose();
    blob.dispose();
    images.dispose();
    return readings;
  }

  /// Arg-max class with its softmax probability.
  static CellReading _reading(Float32List logits, int offset) {
    var best = 0;
    for (var c = 1; c < _classes; c++) {
      if (logits[offset + c] > logits[offset + best]) best = c;
    }
    var sum = 0.0;
    for (var c = 0; c < _classes; c++) {
      sum += math.exp(logits[offset + c] - logits[offset + best]);
    }
    return CellReading(best, 1 / sum);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _net.dispose();
    _extractor.dispose();
  }
}
