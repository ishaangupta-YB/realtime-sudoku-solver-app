import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

import 'frame_analyzer.dart';

/// Follows a grid from one frame to the next by the picture around its line
/// crossings, without looking for the grid again.
///
/// The 100 crossings of a 9 x 9 grid are corners in the picture, known to lie
/// on one plane. Optical flow finds each in the next frame and the
/// perspective that most of them agree on gives the new pose. This works
/// where the detector does not: in motion blur, with a hand over part of the
/// page, or with the grid partly out of the frame.
///
/// Errors add up from frame to frame, so the detector has to correct the pose
/// whenever it can: see [moveTo].
///
/// Create, use and dispose inside one isolate.
class GridFollower {
  /// Longest side of the image the flow is computed on.
  static const int workSize = 640;
  static const int _side = 10;
  static const int _minInliers = 36;

  /// How far a crossing may be from the common perspective, in work pixels.
  static const double _tolerance = 1.5;

  cv.Mat? _previous;
  double _scale = 1;
  int _width = 0;
  int _height = 0;
  List<Point2>? _corners;
  List<Point2>? _before;

  /// Where the grid is in the last frame, or null when it is not followed.
  List<Point2>? get corners => _corners;

  /// Takes the next frame and returns the grid's corners in it, or null when
  /// there was nothing to follow or it was lost.
  List<Point2>? follow(GrayFrame frame) {
    final image = _shrink(frame);
    final previous = _previous, from = _corners;
    final sameSize = frame.width == _width && frame.height == _height;
    _previous = image;
    _width = frame.width;
    _height = frame.height;
    final found = previous != null && from != null && sameSize
        ? _flow(previous, image, from)
        : null;
    previous?.dispose();
    _before = from;
    _corners = found;
    return found;
  }

  /// Puts the grid at [corners] in the last frame: the detector knows better.
  void moveTo(List<Point2> corners) => _corners = corners;

  /// Forgets the grid.
  void lose() {
    _corners = null;
    _before = null;
  }

  List<Point2>? _flow(cv.Mat previous, cv.Mat next, List<Point2> from) {
    final h = squareToQuad(from);
    if (h == null) return null;
    // Expect the hand to go on moving as it did. Crossings all look alike, so
    // the search has to start nearer the right one than its neighbour.
    final before = _before;
    final guess = before == null
        ? null
        : squareToQuad([
            for (var i = 0; i < 4; i++)
              Point2(2 * from[i].x - before[i].x, 2 * from[i].y - before[i].y),
          ]);
    final grid = <Point2>[];
    final starts = <cv.Point2f>[], guesses = <cv.Point2f>[];
    for (var i = 0; i < _side * _side; i++) {
      final g = Point2((i % _side) / 9, (i ~/ _side) / 9);
      final p = _project(h, g);
      if (p.x < 2 || p.y < 2 || p.x > _width - 3 || p.y > _height - 3) {
        continue;
      }
      final q = guess == null ? p : _project(guess, g);
      grid.add(g);
      starts.add(cv.Point2f(p.x * _scale, p.y * _scale));
      guesses.add(cv.Point2f(q.x * _scale, q.y * _scale));
    }
    if (grid.length < _minInliers) return null;

    final a = cv.VecPoint2f.fromList(starts);
    final b = cv.VecPoint2f.fromList(guesses);
    final status = cv.VecUChar(), errors = cv.VecF32();
    final seen = <Point2>[], at = <Point2>[];
    try {
      cv.calcOpticalFlowPyrLK(
        previous,
        next,
        a,
        b,
        status: status,
        err: errors,
        winSize: (15, 15),
        maxLevel: 2,
        criteria: (cv.TERM_COUNT + cv.TERM_EPS, 20, 0.02),
        flags: cv.OPTFLOW_USE_INITIAL_FLOW,
      );
      for (var i = 0; i < grid.length; i++) {
        if (status[i] == 0) continue;
        final p = b[i];
        if (p.x < 1 || p.y < 1 || p.x > next.cols - 2 || p.y > next.rows - 2) {
          continue;
        }
        at.add(grid[i]);
        seen.add(Point2(p.x, p.y));
      }
    } finally {
      a.dispose();
      b.dispose();
      status.dispose();
      errors.dispose();
      for (final p in starts) {
        p.dispose();
      }
      for (final p in guesses) {
        p.dispose();
      }
    }
    final fit = fitPerspective(at, seen, tolerance: _tolerance);
    if (fit == null || fit.inliers < math.max(_minInliers, grid.length ~/ 2)) {
      return null;
    }
    final out = [
      for (final g in const [
        Point2(0, 0),
        Point2(1, 0),
        Point2(1, 1),
        Point2(0, 1),
      ])
        () {
          final p = _project(fit.matrix, g);
          return Point2(p.x / _scale, p.y / _scale);
        }(),
    ];
    return _sane(from, out) ? out : null;
  }

  /// A page does not fold over or change size by half between two frames.
  static bool _sane(List<Point2> from, List<Point2> to) {
    double area(List<Point2> q) {
      var s = 0.0;
      for (var i = 0; i < 4; i++) {
        final a = q[i], b = q[(i + 1) & 3];
        s += a.x * b.y - a.y * b.x;
      }
      return s / 2;
    }

    for (final p in to) {
      if (!p.x.isFinite || !p.y.isFinite) return false;
    }
    final ratio = area(to) / area(from);
    return ratio > 0.6 && ratio < 1.6 && squareToQuad(to) != null;
  }

  cv.Mat _shrink(GrayFrame frame) {
    final w = frame.width, h = frame.height;
    final full = matOf(frame);
    _scale = math.min(1, workSize / math.max(w, h));
    if (_scale == 1) return full;
    final small = cv.resize(full, (
      (w * _scale).round(),
      (h * _scale).round(),
    ), interpolation: cv.INTER_AREA);
    full.dispose();
    return small;
  }

  void dispose() {
    _previous?.dispose();
    _previous = null;
    lose();
  }
}

/// A perspective fitted to points, row-major, and how many agree with it.
class PerspectiveFit {
  const PerspectiveFit(this.matrix, this.inliers);
  final List<double> matrix;
  final int inliers;
}

Point2 _project(List<double> h, Point2 p) {
  final w = h[6] * p.x + h[7] * p.y + h[8];
  return Point2(
    (h[0] * p.x + h[1] * p.y + h[2]) / w,
    (h[3] * p.x + h[4] * p.y + h[5]) / w,
  );
}

/// The perspective that maps the unit square onto [q], given as top-left,
/// top-right, bottom-right, bottom-left. Null when there is none with the
/// whole square in front of the viewer.
List<double>? squareToQuad(List<Point2> q) {
  final dx1 = q[1].x - q[2].x, dy1 = q[1].y - q[2].y;
  final dx2 = q[3].x - q[2].x, dy2 = q[3].y - q[2].y;
  final sx = q[0].x - q[1].x + q[2].x - q[3].x;
  final sy = q[0].y - q[1].y + q[2].y - q[3].y;
  final det = dx1 * dy2 - dx2 * dy1;
  if (det.abs() < 1e-9) return null;
  final g = (sx * dy2 - dx2 * sy) / det, h = (dx1 * sy - sx * dy1) / det;
  if (1 + g <= 1e-6 || 1 + h <= 1e-6 || 1 + g + h <= 1e-6) return null;
  return [
    q[1].x - q[0].x + g * q[1].x,
    q[3].x - q[0].x + h * q[3].x,
    q[0].x,
    q[1].y - q[0].y + g * q[1].y,
    q[3].y - q[0].y + h * q[3].y,
    q[0].y,
    g,
    h,
    1,
  ];
}

/// The perspective that takes [from], in the unit square, to [to], ignoring
/// points that do not fit the rest. Null when the points do not determine
/// one.
PerspectiveFit? fitPerspective(
  List<Point2> from,
  List<Point2> to, {
  required double tolerance,
}) {
  final n = from.length;
  if (n < 8) return null;
  final weights = Float64List(n)..fillRange(0, n, 1);
  final errors = Float64List(n);
  List<double>? h;
  // The first fit uses every point, and points that went astray pull it off.
  // They are still the ones furthest from it, so they lose their say as the
  // cut closes in on the error of the better half.
  for (var round = 0; round < 12; round++) {
    h = _leastSquares(from, to, weights);
    if (h == null) return null;
    for (var i = 0; i < n; i++) {
      final p = _project(h, from[i]);
      final dx = p.x - to[i].x, dy = p.y - to[i].y;
      errors[i] = math.sqrt(dx * dx + dy * dy);
    }
    final median = (Float64List.fromList(errors)..sort())[n ~/ 2];
    final cut = math.max(tolerance, 2.5 * median);
    var change = 0.0;
    for (var i = 0; i < n; i++) {
      final c = errors[i] / cut;
      // Tukey's weight: nothing beyond the cut counts at all.
      final weight = c >= 1 ? 0.0 : (1 - c * c) * (1 - c * c);
      change = math.max(change, (weight - weights[i]).abs());
      weights[i] = weight;
    }
    if (change < 0.01) break;
  }
  var inliers = 0;
  for (final e in errors) {
    if (e <= tolerance) inliers++;
  }
  return h == null ? null : PerspectiveFit(h, inliers);
}

/// Weighted direct linear transform with h[8] = 1, on centred coordinates.
List<double>? _leastSquares(
  List<Point2> from,
  List<Point2> to,
  Float64List weights,
) {
  var sw = 0.0, mx = 0.0, my = 0.0;
  for (var i = 0; i < from.length; i++) {
    sw += weights[i];
    mx += weights[i] * to[i].x;
    my += weights[i] * to[i].y;
  }
  if (sw < 4) return null;
  mx /= sw;
  my /= sw;
  var spread = 0.0;
  for (var i = 0; i < from.length; i++) {
    spread += weights[i] * ((to[i].x - mx).abs() + (to[i].y - my).abs());
  }
  spread = spread / sw + 1e-9;

  // Normal equations of the 2n x 8 system, with the right side in column 8.
  final m = List.generate(8, (_) => Float64List(9));
  final row = Float64List(9);
  void add(double w) {
    for (var i = 0; i < 8; i++) {
      final v = w * row[i];
      if (v == 0) continue;
      for (var j = i; j < 9; j++) {
        m[i][j] += v * row[j];
      }
    }
  }

  for (var i = 0; i < from.length; i++) {
    final w = weights[i];
    if (w == 0) continue;
    final x = from[i].x - 0.5, y = from[i].y - 0.5;
    final u = (to[i].x - mx) / spread, v = (to[i].y - my) / spread;
    row
      ..fillRange(0, 9, 0)
      ..[0] = x
      ..[1] = y
      ..[2] = 1
      ..[6] = -u * x
      ..[7] = -u * y
      ..[8] = u;
    add(w);
    row
      ..fillRange(0, 9, 0)
      ..[3] = x
      ..[4] = y
      ..[5] = 1
      ..[6] = -v * x
      ..[7] = -v * y
      ..[8] = v;
    add(w);
  }
  for (var i = 0; i < 8; i++) {
    for (var j = 0; j < i; j++) {
      m[i][j] = m[j][i];
    }
  }
  for (var c = 0; c < 8; c++) {
    var pivot = c;
    for (var i = c + 1; i < 8; i++) {
      if (m[i][c].abs() > m[pivot][c].abs()) pivot = i;
    }
    if (m[pivot][c].abs() < 1e-10) return null;
    final t = m[c];
    m[c] = m[pivot];
    m[pivot] = t;
    for (var i = 0; i < 8; i++) {
      if (i == c) continue;
      final f = m[i][c] / m[c][c];
      if (f == 0) continue;
      for (var j = c; j < 9; j++) {
        m[i][j] -= f * m[c][j];
      }
    }
  }
  final k = [for (var i = 0; i < 8; i++) m[i][8] / m[i][i], 1.0];
  // Undo the scaling of the target, then the centring of the source.
  final a = [
    for (var j = 0; j < 3; j++) spread * k[j] + mx * k[6 + j],
    for (var j = 0; j < 3; j++) spread * k[3 + j] + my * k[6 + j],
    k[6],
    k[7],
    1.0,
  ];
  for (var i = 0; i < 9; i += 3) {
    a[i + 2] -= 0.5 * (a[i] + a[i + 1]);
  }
  if (a[8].abs() < 1e-9) return null;
  return [for (final v in a) v / a[8]];
}
