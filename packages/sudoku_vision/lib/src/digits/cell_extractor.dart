import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../types.dart';

/// Side length of one model input.
const int cellInputSize = 28;

/// The 81 model inputs cut from one rectified grid.
class ExtractedCells {
  ExtractedCells(this.crops, this.hasInk);

  /// 81 crops of [cellInputSize] x [cellInputSize] bytes, row-major: the
  /// glyph's darkness, brightest where the ink is darkest, on black. A cell
  /// without ink is all zero.
  final Uint8List crops;

  /// Whether a digit-sized blob was found near the centre of each cell.
  final List<bool> hasInk;
}

/// Cuts the cells out of a rectified grid and removes the grid lines.
///
/// Must stay step-for-step identical to `ml/preprocess.py`: the model is
/// trained on that script's output. `cell_extractor_test.dart` compares the
/// two.
class CellExtractor {
  static const int _cell = warpedSize ~/ 9;
  static const int _box = 20;
  static const int _backgroundKernel = 21;
  static const int _inkPercent = 85;
  static const int _darkPercentile = 3;
  static const int _inkDepthPercent = 28;
  static const int _lineRun = 47;
  static const int _maxSpan = 60;
  // A glyph's longer and shorter side. Not height and width: the page may
  // lie sideways in the frame.
  static const int _minLong = 13;
  static const int _maxLong = 46;
  static const int _minShort = 3;
  static const int _maxShort = 44;
  static const int _minArea = 20;
  static const int _maxCentreOffset = 14;
  static const int _fragmentMargin = 4;
  static const int _fragmentMinArea = 4;
  static const int _cellInset = 3;

  final cv.Mat _background = cv.getStructuringElement(cv.MORPH_RECT, (
    _backgroundKernel,
    _backgroundKernel,
  ));
  final cv.Mat _horizontal = cv.getStructuringElement(cv.MORPH_RECT, (
    _lineRun,
    1,
  ));
  final cv.Mat _vertical = cv.getStructuringElement(cv.MORPH_RECT, (
    1,
    _lineRun,
  ));
  final cv.Mat _square = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));

  ExtractedCells extract(Uint8List warped) {
    if (warped.length != warpedSize * warpedSize) {
      throw ArgumentError.value(
        warped.length,
        'warped.length',
        'expected $warpedSize x $warpedSize bytes',
      );
    }
    final source = cv.Mat.fromList(
      warpedSize,
      warpedSize,
      cv.MatType.CV_8UC1,
      warped,
    );
    final flat = _flatten(source);
    source.dispose();
    final histogram = Int32List(256);
    final flatBytes = flat.data;
    for (var i = 0; i < flatBytes.length; i++) {
      histogram[flatBytes[i]]++;
    }
    // Paper is most of the image, so the median is the paper level.
    final paper = _level(histogram, (flatBytes.length - 1) ~/ 2);
    final dark = _level(
      histogram,
      (flatBytes.length - 1) * _darkPercentile ~/ 100,
    );
    final ink = _removeGridLines(_binarize(flat, paper, dark));
    final flatPixels = flatBytes;

    final labelMat = cv.Mat.empty();
    final statMat = cv.Mat.empty();
    final centroids = cv.Mat.empty();
    final count = cv.connectedComponentsWithStats(
      ink,
      labelMat,
      statMat,
      centroids,
      8,
      cv.MatType.CV_32S,
      cv.CCL_DEFAULT,
    );
    final labelBytes = labelMat.data;
    final labels = labelBytes.buffer.asInt32List(
      labelBytes.offsetInBytes,
      warpedSize * warpedSize,
    );
    final statBytes = statMat.data;
    final stats = statBytes.buffer.asInt32List(
      statBytes.offsetInBytes,
      count * 5,
    );

    final main = List<int>.filled(81, -1);
    final mainArea = List<int>.filled(81, 0);
    final perCell = List<List<int>>.generate(81, (_) => []);
    for (var label = 1; label < count; label++) {
      final x = stats[label * 5];
      final y = stats[label * 5 + 1];
      final w = stats[label * 5 + 2];
      final h = stats[label * 5 + 3];
      final area = stats[label * 5 + 4];
      if (w > _maxSpan || h > _maxSpan || area < _fragmentMinArea) continue;
      // Twice the centre, to stay in integers.
      final cx2 = 2 * x + w;
      final cy2 = 2 * y + h;
      final col = _min(cx2 ~/ (2 * _cell), 8);
      final row = _min(cy2 ~/ (2 * _cell), 8);
      final cell = row * 9 + col;
      perCell[cell].add(label);
      final dx2 = (cx2 - (2 * col + 1) * _cell).abs();
      final dy2 = (cy2 - (2 * row + 1) * _cell).abs();
      if (_max(w, h) >= _minLong &&
          _max(w, h) <= _maxLong &&
          _min(w, h) >= _minShort &&
          _min(w, h) <= _maxShort &&
          area >= _minArea &&
          dx2 <= 2 * _maxCentreOffset &&
          dy2 <= 2 * _maxCentreOffset &&
          area > mainArea[cell]) {
        main[cell] = label;
        mainArea[cell] = area;
      }
    }

    const inputArea = cellInputSize * cellInputSize;
    final crops = Uint8List(81 * inputArea);
    final hasInk = List<bool>.filled(81, false);
    for (var cell = 0; cell < 81; cell++) {
      final mainLabel = main[cell];
      if (mainLabel < 0) continue;
      hasInk[cell] = true;
      final row = cell ~/ 9;
      final col = cell % 9;
      var x0 = stats[mainLabel * 5];
      var y0 = stats[mainLabel * 5 + 1];
      var x1 = x0 + stats[mainLabel * 5 + 2];
      var y1 = y0 + stats[mainLabel * 5 + 3];
      // Pull in broken-off pieces of the same glyph: anything inside the
      // cell that lies within _fragmentMargin of what is already chosen.
      final left = col * _cell + _cellInset;
      final top = row * _cell + _cellInset;
      final right = (col + 1) * _cell - _cellInset;
      final bottom = (row + 1) * _cell - _cellInset;
      final chosen = <int>[mainLabel];
      var grew = true;
      while (grew) {
        grew = false;
        for (final label in perCell[cell]) {
          if (chosen.contains(label)) continue;
          final x = stats[label * 5];
          final y = stats[label * 5 + 1];
          final w = stats[label * 5 + 2];
          final h = stats[label * 5 + 3];
          if (x >= left &&
              y >= top &&
              x + w <= right &&
              y + h <= bottom &&
              x <= x1 + _fragmentMargin &&
              x + w >= x0 - _fragmentMargin &&
              y <= y1 + _fragmentMargin &&
              y + h >= y0 - _fragmentMargin) {
            chosen.add(label);
            grew = true;
            x0 = _min(x0, x);
            y0 = _min(y0, y);
            x1 = _max(x1, x + w);
            y1 = _max(y1, y + h);
          }
        }
      }
      final w = x1 - x0;
      final h = y1 - y0;
      final chosenPixels = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        final from = (y0 + y) * warpedSize + x0;
        for (var x = 0; x < w; x++) {
          if (chosen.contains(labels[from + x])) chosenPixels[y * w + x] = 1;
        }
      }
      // The glyph keeps its gray levels: a blurred digit thresholds to a
      // blob, but its darkness still shows the strokes. The mask, grown by
      // one pixel to keep the soft edge, cuts away neighbours and lines.
      final chosenMat = cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, chosenPixels);
      final maskMat = cv.dilate(chosenMat, _square);
      final mask = maskMat.data;
      final darkness = Int32List(w * h);
      var darkest = 0;
      for (var y = 0; y < h; y++) {
        final from = (y0 + y) * warpedSize + x0;
        for (var x = 0; x < w; x++) {
          if (mask[y * w + x] == 0) continue;
          final value = paper - flatPixels[from + x];
          if (value <= 0) continue;
          darkness[y * w + x] = value;
          if (value > darkest) darkest = value;
        }
      }
      final glyph = Uint8List(w * h);
      for (var i = 0; i < glyph.length; i++) {
        glyph[i] = darkness[i] * 255 ~/ darkest;
      }
      chosenMat.dispose();
      maskMat.dispose();
      _fitToInput(glyph, w, h, crops, cell * inputArea);
    }

    flat.dispose();
    ink.dispose();
    labelMat.dispose();
    statMat.dispose();
    centroids.dispose();
    return ExtractedCells(crops, hasInk);
  }

  /// The image with lighting divided out.
  cv.Mat _flatten(cv.Mat source) {
    final blurred = cv.gaussianBlur(source, (3, 3), 0);
    final background = cv.morphologyEx(
      blurred,
      cv.MORPH_CLOSE,
      _background,
      borderType: cv.BORDER_REPLICATE,
    );
    final flat = cv.divide(blurred, background, scale: 255);
    blurred.dispose();
    background.dispose();
    return flat;
  }

  /// The gray level of the pixel [rank] places from the darkest.
  int _level(Int32List histogram, int rank) {
    var level = 0;
    for (var seen = histogram[0]; seen <= rank; seen += histogram[level]) {
      level++;
    }
    return level;
  }

  /// Ink mask (255 = ink) that is independent of lighting and contrast.
  ///
  /// Ink is at most [_inkPercent] of the paper brightness. On a washed-out
  /// photo nothing is that dark; the darkest pixels, grid lines and ink,
  /// then set the scale, and ink is whatever lies at least
  /// [_inkDepthPercent] of the way from paper to them.
  cv.Mat _binarize(cv.Mat flat, int paper, int dark) {
    final byPaper = paper * _inkPercent ~/ 100;
    final byDepth = paper - (paper - dark) * _inkDepthPercent ~/ 100;
    final (_, ink) = cv.threshold(
      flat,
      (byDepth > byPaper ? byDepth : byPaper).toDouble(),
      255,
      cv.THRESH_BINARY_INV,
    );
    return ink;
  }

  /// Erases long straight runs, so a digit touching a line survives.
  cv.Mat _removeGridLines(cv.Mat ink) {
    final rows = cv.morphologyEx(
      ink,
      cv.MORPH_OPEN,
      _horizontal,
      borderType: cv.BORDER_REPLICATE,
    );
    final columns = cv.morphologyEx(
      ink,
      cv.MORPH_OPEN,
      _vertical,
      borderType: cv.BORDER_REPLICATE,
    );
    final lines = cv.bitwiseOR(rows, columns);
    final wide = cv.dilate(lines, _square, borderType: cv.BORDER_REPLICATE);
    final keep = cv.bitwiseNOT(wide);
    final result = cv.bitwiseAND(ink, keep);
    for (final mat in [ink, rows, columns, lines, wide, keep]) {
      mat.dispose();
    }
    return result;
  }

  /// Scales the glyph so its longer side is [_box] and centres it.
  void _fitToInput(Uint8List glyph, int w, int h, Uint8List out, int offset) {
    final longer = _max(w, h);
    final newW = _max(1, (w * _box + longer ~/ 2) ~/ longer);
    final newH = _max(1, (h * _box + longer ~/ 2) ~/ longer);
    final source = cv.Mat.fromList(h, w, cv.MatType.CV_8UC1, glyph);
    final scaled = cv.resize(source, (
      newW,
      newH,
    ), interpolation: longer > _box ? cv.INTER_AREA : cv.INTER_LINEAR);
    final pixels = scaled.data;
    final ox = (cellInputSize - newW) ~/ 2;
    final oy = (cellInputSize - newH) ~/ 2;
    for (var y = 0; y < newH; y++) {
      final to = offset + (oy + y) * cellInputSize + ox;
      out.setRange(to, to + newW, pixels, y * newW);
    }
    source.dispose();
    scaled.dispose();
  }

  void dispose() {
    _background.dispose();
    _horizontal.dispose();
    _vertical.dispose();
    _square.dispose();
  }
}

int _min(int a, int b) => a < b ? a : b;
int _max(int a, int b) => a > b ? a : b;
