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
  int _quarterTurns = 0;

  @override
  int get quarterTurns => _quarterTurns;

  @override
  List<CellReading> recognize(Uint8List warped, {int? quarterTurns}) {
    if (quarterTurns != null && (quarterTurns < 0 || quarterTurns > 3)) {
      throw ArgumentError.value(quarterTurns, 'quarterTurns', 'must be 0..3');
    }
    if (_disposed) throw StateError('DigitRecognizer used after dispose');
    final cells = _extractor.extract(warped);
    // A cell with no ink is empty without asking the model.
    final readings = List<CellReading>.filled(81, const CellReading(0, 1));
    final inked = [
      for (var cell = 0; cell < 81; cell++)
        if (cells.hasInk[cell]) cell,
    ];
    if (inked.isEmpty) return readings;

    // The page may be lying sideways or upside down in the frame, so unless
    // the caller knows which, every glyph is read in all four orientations,
    // in one batch.
    final candidates = quarterTurns == null
        ? const [0, 1, 2, 3]
        : [quarterTurns];
    final images = cv.VecMat.fromList([
      for (final turns in candidates)
        for (final cell in inked)
          cv.Mat.fromList(
            cellInputSize,
            cellInputSize,
            cv.MatType.CV_8UC1,
            _turned(cells.crops, cell, turns),
          ),
    ]);
    final blob = cv.blobFromImages(images, scalefactor: 1 / 255);
    _net.setInput(blob);
    final output = _net.forward();
    final bytes = output.data;
    final logits = bytes.buffer.asFloat32List(
      bytes.offsetInBytes,
      candidates.length * inked.length * _classes,
    );
    // The orientation the model is surest about wins for the whole grid.
    var best = <CellReading>[];
    var bestScore = double.negativeInfinity;
    for (var k = 0; k < candidates.length; k++) {
      final turns = candidates[k];
      final turned = [
        for (var i = 0; i < inked.length; i++)
          _reading(logits, (k * inked.length + i) * _classes),
      ];
      var score = 0.0;
      for (final reading in turned) {
        score += math.log(reading.confidence);
      }
      if (score > bestScore) {
        bestScore = score;
        best = turned;
        _quarterTurns = turns;
      }
    }
    for (var i = 0; i < inked.length; i++) {
      readings[inked[i]] = best[i];
    }
    output.dispose();
    blob.dispose();
    images.dispose();
    return readings;
  }

  /// The crop of [cell] turned counter-clockwise by [turns] quarter turns.
  static Uint8List _turned(Uint8List crops, int cell, int turns) {
    const n = cellInputSize;
    final from = cell * n * n;
    if (turns == 0) return Uint8List.sublistView(crops, from, from + n * n);
    final out = Uint8List(n * n);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final (sy, sx) = switch (turns) {
          1 => (x, n - 1 - y),
          2 => (n - 1 - y, n - 1 - x),
          _ => (n - 1 - x, y),
        };
        out[y * n + x] = crops[from + sy * n + sx];
      }
    }
    return out;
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
