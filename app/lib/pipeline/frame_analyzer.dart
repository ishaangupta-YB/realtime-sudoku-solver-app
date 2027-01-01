import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

/// What one frame says about the grid in it.
class FrameReading {
  const FrameReading({
    required this.corners,
    required this.digits,
    required this.confidences,
    this.quarterTurns = 0,
    this.orientationChecked = true,
  });

  /// Outer grid corners in frame pixels, ordered so that the first is the
  /// top-left corner of the puzzle as printed, then clockwise.
  final List<Point2> corners;

  /// 81 cells, row-major, 0 = empty.
  final Uint8List digits;

  /// Confidence of each entry of [digits], 0..1.
  final Float32List confidences;

  /// What the recognizer says about the order above: the number of
  /// counter-clockwise quarter turns that would bring the page upright.
  /// 0 when [corners] and [digits] are already in the order of the page.
  final int quarterTurns;

  /// False when the recognizer was told the orientation instead of asked,
  /// so that [quarterTurns] is 0 by assumption, not by observation.
  final bool orientationChecked;

  /// The same reading with corners and cells renumbered as if the grid had
  /// been turned counter-clockwise by [turns] quarter turns.
  FrameReading turned(int turns) {
    var c = corners;
    var d = digits;
    var f = confidences;
    for (var k = turns & 3; k > 0; k--) {
      c = [for (var i = 0; i < 4; i++) c[(i + 1) & 3]];
      final nd = Uint8List(81);
      final nf = Float32List(81);
      for (var row = 0; row < 9; row++) {
        for (var col = 0; col < 9; col++) {
          final from = col * 9 + (8 - row);
          nd[row * 9 + col] = d[from];
          nf[row * 9 + col] = f[from];
        }
      }
      d = nd;
      f = nf;
    }
    return FrameReading(
      corners: c,
      digits: d,
      confidences: f,
      quarterTurns: (quarterTurns - turns) & 3,
      orientationChecked: orientationChecked,
    );
  }
}

/// A copy of [frame] for OpenCV. Writing into the matrix is many times faster
/// than `Mat.fromList`, which converts value by value.
cv.Mat matOf(GrayFrame frame) {
  final w = frame.width, h = frame.height;
  final mat = cv.Mat.zeros(h, w, cv.MatType.CV_8UC1);
  final pixels = mat.data;
  if (frame.rowStride == w) {
    pixels.setRange(0, w * h, frame.luma);
  } else {
    for (var y = 0; y < h; y++) {
      pixels.setRange(y * w, (y + 1) * w, frame.luma, y * frame.rowStride);
    }
  }
  return mat;
}

/// Whether the lines and digits of a [warped] grid are lighter than its
/// background. Ink covers the smaller part of every cell, so it pulls the
/// mean away from the median to its own side. Judged cell by cell, a shadow
/// across the page makes no difference.
bool inkIsLighter(Uint8List warped) {
  const cell = warpedSize ~/ 9;
  final histogram = Int32List(256);
  var balance = 0.0;
  for (var row = 0; row < 9; row++) {
    for (var col = 0; col < 9; col++) {
      histogram.fillRange(0, 256, 0);
      var n = 0, sum = 0;
      for (var y = row * cell; y < (row + 1) * cell; y += 2) {
        for (var x = col * cell; x < (col + 1) * cell; x += 2) {
          final v = warped[y * warpedSize + x];
          histogram[v]++;
          sum += v;
          n++;
        }
      }
      var median = 0;
      for (var seen = histogram[0]; 2 * seen < n; seen += histogram[median]) {
        median++;
      }
      balance += sum / n - median;
    }
  }
  return balance > 0;
}

/// Largest shift of a corner between two looks at the same grid, as a
/// fraction of the grid side. About 1.6 px in the rectified image; the
/// recognizer is trained for corner errors three times larger.
const double defaultJitter = 0.0035;

/// Detects the grid in a frame and reads its cells.
///
/// The same pixels always give the same reading, right or wrong, so a
/// still image would win any vote with its mistakes. To make the looks
/// independent, each one after the first rectifies the grid from corners
/// moved by a fraction of a cell: a cell that is read differently when the
/// crop shifts by a pixel or two does not get a stable vote.
///
/// Create, use and dispose inside one isolate.
class FrameAnalyzer {
  FrameAnalyzer(Uint8List modelBytes, {this.jitter = defaultJitter})
    : _detector = GridDetector(),
      _recognizer = DigitRecognizer(modelBytes);

  final double jitter;
  final GridDetector _detector;
  final DigitRecognizer _recognizer;

  /// Returns null when the frame shows no grid.
  ///
  /// [look] selects the corner shift: 0 for none. [quarterTurns] is the
  /// orientation the page is expected to have: the number of
  /// counter-clockwise quarter turns that bring it upright. The reading is
  /// made in that order, and [FrameReading.quarterTurns] says how far the
  /// recognizer thinks it is off. With [trustOrientation] the recognizer is
  /// not asked: it reads the digits in that order only, which is faster.
  FrameReading? analyze(
    GrayFrame frame, {
    int look = 0,
    int quarterTurns = 0,
    bool trustOrientation = false,
  }) {
    final detection = _detector.detect(frame);
    if (detection == null) return null;
    return read(
      frame,
      detection,
      look: look,
      quarterTurns: quarterTurns,
      trustOrientation: trustOrientation,
    );
  }

  GridDetection? detect(GrayFrame frame) => _detector.detect(frame);

  static const int _cropLimit = 480;

  /// Looks for the grid only around [expected], where it should be by now.
  /// Much less to search than the whole frame, and seen at full resolution
  /// when the grid is small.
  ///
  /// With [anywhere], the whole frame is searched when it is not there.
  GridDetection? detectNear(
    GrayFrame frame,
    List<Point2> expected, {
    bool anywhere = false,
  }) {
    var x0 = double.infinity, y0 = double.infinity;
    var x1 = double.negativeInfinity, y1 = double.negativeInfinity;
    for (final p in expected) {
      x0 = math.min(x0, p.x);
      y0 = math.min(y0, p.y);
      x1 = math.max(x1, p.x);
      y1 = math.max(y1, p.y);
    }
    final margin = 0.12 * math.max(x1 - x0, y1 - y0);
    final left = (x0 - margin).floor().clamp(0, frame.width);
    final top = (y0 - margin).floor().clamp(0, frame.height);
    final right = (x1 + margin).ceil().clamp(0, frame.width);
    final bottom = (y1 + margin).ceil().clamp(0, frame.height);
    if (right - left < 32 || bottom - top < 32) {
      return anywhere ? _detector.detect(frame) : null;
    }
    // A grid this large is found in the shrunk frame just as surely, with
    // fewer pixels to look at.
    if (math.max(right - left, bottom - top) > _cropLimit) {
      return _detector.detect(frame);
    }
    final found = _detector.detect(
      GrayFrame(
        luma: Uint8List.sublistView(frame.luma, top * frame.rowStride + left),
        width: right - left,
        height: bottom - top,
        rowStride: frame.rowStride,
      ),
    );
    if (found == null) return anywhere ? _detector.detect(frame) : null;
    return GridDetection(
      corners: [for (final p in found.corners) Point2(p.x + left, p.y + top)],
      warped: found.warped,
    );
  }

  /// A detection made from [corners] known by other means.
  GridDetection rectify(GrayFrame frame, List<Point2> corners) =>
      GridDetection(corners: corners, warped: _warp(frame, corners));

  /// Reads the cells of an already detected grid.
  FrameReading read(
    GrayFrame frame,
    GridDetection detection, {
    int look = 0,
    int quarterTurns = 0,
    bool trustOrientation = false,
  }) {
    final turns = quarterTurns & 3;
    final corners = [
      for (var i = 0; i < 4; i++) detection.corners[(i + turns) & 3],
    ];
    final warped = look == 0 && turns == 0
        ? detection.warped
        : _warp(frame, _shifted(corners, look));
    // The grid was warped in the expected order, so a trusted orientation
    // is "upright" to the recognizer.
    final cells = _recognizer.recognize(
      warped,
      quarterTurns: trustOrientation ? 0 : null,
    );
    final residual = trustOrientation ? 0 : _recognizer.quarterTurns;
    final digits = Uint8List(81);
    final confidences = Float32List(81);
    for (var i = 0; i < 81; i++) {
      digits[i] = cells[i].digit;
      confidences[i] = cells[i].confidence;
    }
    return FrameReading(
      corners: corners,
      digits: digits,
      confidences: confidences,
      quarterTurns: residual,
      orientationChecked: !trustOrientation,
    );
  }

  List<Point2> _shifted(List<Point2> corners, int look) {
    if (look == 0 || jitter == 0) return corners;
    final side = math.sqrt(_area(corners));
    final random = math.Random(look);
    return [
      for (final c in corners)
        () {
          final angle = random.nextDouble() * 2 * math.pi;
          final radius = jitter * side * math.sqrt(random.nextDouble());
          return Point2(
            c.x + radius * math.cos(angle),
            c.y + radius * math.sin(angle),
          );
        }(),
    ];
  }

  static double _area(List<Point2> q) {
    var s = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = q[i], b = q[(i + 1) & 3];
      s += a.x * b.y - a.y * b.x;
    }
    return s.abs() / 2;
  }

  /// Same mapping as the detector: corners to the edges of the output.
  Uint8List _warp(GrayFrame frame, List<Point2> corners) {
    const extent = warpedSize + 0.0;
    final src = matOf(frame);
    final from = cv.VecPoint2f.fromList([
      for (final p in corners) cv.Point2f(p.x, p.y),
    ]);
    final to = cv.VecPoint2f.fromList([
      cv.Point2f(0, 0),
      cv.Point2f(extent, 0),
      cv.Point2f(extent, extent),
      cv.Point2f(0, extent),
    ]);
    final m = cv.getPerspectiveTransform2f(from, to);
    final out = cv.warpPerspective(src, m, (
      warpedSize,
      warpedSize,
    ), borderMode: cv.BORDER_REPLICATE);
    try {
      return Uint8List.fromList(out.data);
    } finally {
      out.dispose();
      m.dispose();
      from.dispose();
      to.dispose();
      src.dispose();
    }
  }

  void dispose() {
    _detector.dispose();
    _recognizer.dispose();
  }
}
