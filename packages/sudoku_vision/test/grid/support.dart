import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

/// `fixtures/images` at the repository root; tests run from the package.
final Directory fixtureDir = Directory('../../fixtures/images');

class Fixture {
  Fixture(this.name, this.frame, this.corners, this.datasetCorners, this.cells);
  final String name;
  final GrayFrame frame;

  /// Reviewed outer-border corners, TL TR BR BL.
  final List<Point2> corners;

  /// Corners as published with the dataset.
  final List<Point2> datasetCorners;
  final List<int> cells;
}

List<Point2> _points(dynamic json) => [
  for (final p in json as List)
    Point2((p[0] as num).toDouble(), (p[1] as num).toDouble()),
];

GrayFrame readGray(String path) {
  final mat = cv.imread(path, flags: cv.IMREAD_GRAYSCALE);
  if (mat.isEmpty) throw StateError('cannot read $path');
  final frame = GrayFrame(
    luma: Uint8List.fromList(mat.data),
    width: mat.cols,
    height: mat.rows,
    rowStride: mat.cols,
  );
  mat.dispose();
  return frame;
}

List<Fixture> loadFixtures() {
  final files =
      fixtureDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final f in files)
      () {
        final json = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        final base = f.path.substring(0, f.path.length - 5);
        return Fixture(
          base.split('/').last,
          readGray('$base.jpg'),
          _points(json['corners']),
          _points(json['dataset_corners']),
          (json['cells'] as List).cast<int>(),
        );
      }(),
  ];
}

double distance(Point2 a, Point2 b) =>
    math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

double meanSide(List<Point2> q) {
  var s = 0.0;
  for (var i = 0; i < 4; i++) {
    s += distance(q[i], q[(i + 1) % 4]);
  }
  return s / 4;
}

/// Largest corner distance as a fraction of the mean side of [truth].
double cornerError(List<Point2> found, List<Point2> truth) {
  var worst = 0.0;
  for (var i = 0; i < 4; i++) {
    worst = math.max(worst, distance(found[i], truth[i]));
  }
  return worst / meanSide(truth);
}

bool _inside(List<Point2> q, double x, double y) {
  var sign = 0;
  for (var i = 0; i < 4; i++) {
    final a = q[i], b = q[(i + 1) % 4];
    final c = (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x);
    final s = c >= 0 ? 1 : -1;
    if (sign == 0) {
      sign = s;
    } else if (s != sign) {
      return false;
    }
  }
  return true;
}

/// [frame] with the quad [q], grown by [grow] about its centre, painted over
/// with the frame's median gray. Used to turn a sudoku photo into a photo of
/// the same page without a sudoku.
GrayFrame eraseQuad(GrayFrame frame, List<Point2> q, {double grow = 1.12}) {
  final cx = q.map((p) => p.x).reduce((a, b) => a + b) / 4;
  final cy = q.map((p) => p.y).reduce((a, b) => a + b) / 4;
  final big = [
    for (final p in q) Point2(cx + (p.x - cx) * grow, cy + (p.y - cy) * grow),
  ];
  final hist = List.filled(256, 0);
  for (final v in frame.luma) {
    hist[v]++;
  }
  var median = 0, seen = 0;
  while (seen + hist[median] < frame.luma.length / 2) {
    seen += hist[median++];
  }
  final out = Uint8List.fromList(frame.luma);
  for (var y = 0; y < frame.height; y++) {
    for (var x = 0; x < frame.width; x++) {
      if (_inside(big, x.toDouble(), y.toDouble())) {
        out[y * frame.rowStride + x] = median;
      }
    }
  }
  return GrayFrame(
    luma: out,
    width: frame.width,
    height: frame.height,
    rowStride: frame.rowStride,
  );
}

/// Inverse of the homography taking the unit square to [q] (TL TR BR BL),
/// row-major.
List<double> _unitSquareFrom(List<Point2> q) {
  final x0 = q[0].x, y0 = q[0].y, x1 = q[1].x, y1 = q[1].y;
  final x2 = q[2].x, y2 = q[2].y, x3 = q[3].x, y3 = q[3].y;
  final dx1 = x1 - x2, dx2 = x3 - x2, dx3 = x0 - x1 + x2 - x3;
  final dy1 = y1 - y2, dy2 = y3 - y2, dy3 = y0 - y1 + y2 - y3;
  final den = dx1 * dy2 - dx2 * dy1;
  final g = (dx3 * dy2 - dx2 * dy3) / den;
  final h = (dx1 * dy3 - dx3 * dy1) / den;
  final a = x1 - x0 + g * x1, b = x3 - x0 + h * x3, c = x0;
  final d = y1 - y0 + g * y1, e = y3 - y0 + h * y3, f = y0;
  // Adjugate of [[a b c] [d e f] [g h 1]].
  return [
    e - f * h,
    c * h - b,
    b * f - c * e,
    f * g - d,
    a - c * g,
    c * d - a * f,
    d * h - e * g,
    b * g - a * h,
    a * e - b * d,
  ];
}

/// Renders an [n] x [n] line grid whose outer border edge has corners [q]
/// (TL TR BR BL) in a [width] x [height] frame, with exact geometry.
///
/// Line widths are fractions of the grid side. Every [boldEvery]th line is
/// drawn with [bold]. Cells listed in [filled] (row-major indices) get a dark
/// blob standing in for a digit. [stridePadding] extra bytes follow each row.
/// [extraColumns] adds thin vertical dividers at those fractions of the side.
GrayFrame renderGrid({
  required List<Point2> q,
  int n = 9,
  int width = 640,
  int height = 480,
  double thin = 0.004,
  double bold = 0.012,
  int boldEvery = 3,
  int paper = 215,
  int ink = 40,
  Set<int> filled = const {},
  int stridePadding = 0,
  int noise = 0,
  double frame = 0,
  List<double> extraColumns = const [],
}) {
  final m = _unitSquareFrom(q);
  final stride = width + stridePadding;
  final out = Uint8List(stride * height)..fillRange(0, stride * height, 7);
  final rng = math.Random(7);

  bool inked(double u, double v) {
    if (frame > 0) {
      // A closed outline around the grid, [frame] grid sides away from it.
      final d = math.max((u - 0.5).abs(), (v - 0.5).abs()) - 0.5 - frame;
      if (d >= 0 && d <= bold) return true;
    }
    if (u < 0 || v < 0 || u > 1 || v > 1) return false;
    for (final c in extraColumns) {
      if ((u - c).abs() <= thin / 2) return true;
    }
    for (final t in [u, v]) {
      final k = (t * n).round();
      final w = k == 0 || k == n || (boldEvery > 0 && k % boldEvery == 0)
          ? bold
          : thin;
      // Outer lines lie wholly inside the square, inner ones are centred.
      final d = (t - k / n).abs();
      if (k == 0 || k == n ? d <= w : d <= w / 2) return true;
    }
    final col = (u * n).floor().clamp(0, n - 1);
    final row = (v * n).floor().clamp(0, n - 1);
    if (!filled.contains(row * n + col)) return false;
    final du = u * n - col - 0.5, dv = v * n - row - 0.5;
    return du.abs() < 0.18 && dv.abs() < 0.25;
  }

  const sub = 3;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var hits = 0;
      for (var sy = 0; sy < sub; sy++) {
        for (var sx = 0; sx < sub; sx++) {
          // Pixel centres are at integer coordinates, as in OpenCV.
          final px = x - 0.5 + (sx + 0.5) / sub;
          final py = y - 0.5 + (sy + 0.5) / sub;
          final w = m[6] * px + m[7] * py + m[8];
          final u = (m[0] * px + m[1] * py + m[2]) / w;
          final v = (m[3] * px + m[4] * py + m[5]) / w;
          if (inked(u, v)) hits++;
        }
      }
      var value = paper + (ink - paper) * hits / (sub * sub);
      if (noise > 0) value += rng.nextInt(2 * noise + 1) - noise;
      out[y * stride + x] = value.round().clamp(0, 255);
    }
  }
  return GrayFrame(luma: out, width: width, height: height, rowStride: stride);
}

/// A plausible spread of givens for a rendered 9x9 grid.
final Set<int> sampleGivens = {
  for (var i = 0; i < 81; i++)
    if ((i * 7 + i ~/ 9) % 3 == 0) i,
};
