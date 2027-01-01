import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../types.dart';
import 'geometry.dart';
import 'grid_detector.dart';
import 'grid_score.dart';

/// One binarisation attempt: Gaussian blur kernel, adaptive-threshold offset
/// and the dilation applied before contour search (0 for none).
class _Pass {
  const _Pass(this.blur, this.offset, this.dilate);
  final int blur;
  final double offset;
  final int dilate;
}

/// Contour-based detector.
///
/// The frame is shrunk to [workSize] and searched; if that finds nothing it is
/// searched again at up to [fineSize], where the hairlines of a grid that is
/// small in the frame survive. Each search binarises with an adaptive threshold
/// and looks for large outer contours whose convex hull is a quadrilateral.
/// Each candidate has its sides fitted to the contour, then to the gray-level
/// outer edge of the border, and is accepted only if the rectified binary
/// image shows the lines of a 9x9 grid and nothing finer.
class ClassicalGridDetector implements GridDetector {
  /// Longest side of the image the search runs on.
  static const int workSize = 640;

  /// Longest side of the image of the second search.
  static const int fineSize = 1280;

  /// Side of the rectified binary image used for scoring, minus one.
  static const int _scoreSide = 252;

  // Tried in order; the later ones rescue faint, broken or blurred borders.
  static const List<_Pass> _passes = [
    _Pass(5, 7, 0),
    _Pass(3, 4, 0),
    _Pass(3, 4, 3),
    _Pass(5, 7, 3),
    _Pass(3, 2, 5),
    _Pass(5, 2, 3),
  ];

  /// The second search is for small grids in good focus; what rescues broken
  /// borders is left to the first.
  static const List<_Pass> _finePasses = [_Pass(5, 7, 0), _Pass(3, 4, 3)];

  static const double _minAreaFraction = 0.02;

  /// Side of the smallest grid worth finding, in frame pixels: below this the
  /// digits are too small to read.
  static const double _minSide = 140;
  static const int _candidatesPerPass = 12;
  static const double _minHullFill = 0.85;
  static const double _minSideRatio = 0.3;
  static const double _minOppositeRatio = 0.4;
  static const double _maxCornerCos = 0.7;
  static const int _minOnLines = 135;
  static const int _maxBetweenLines = 16;
  static const double _maxDensity = 0.33;
  static const double _maxFrameEdgeFraction = 0.02;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
  }

  @override
  GridDetection? detect(GrayFrame frame) {
    if (_disposed) throw StateError('GridDetector used after dispose');
    final fw = frame.width, fh = frame.height;
    if (fw < 32 || fh < 32) return null;
    if (frame.rowStride < fw ||
        frame.luma.length < frame.rowStride * (fh - 1) + fw) {
      throw ArgumentError('GrayFrame buffer is smaller than its dimensions');
    }

    final owned = <cv.Mat>[];
    cv.Mat keep(cv.Mat m) {
      owned.add(m);
      return m;
    }

    try {
      final full = keep(cv.Mat.zeros(fh, fw, cv.MatType.CV_8UC1));
      final dst = full.data;
      if (frame.rowStride == fw) {
        dst.setRange(0, fw * fh, frame.luma);
      } else {
        for (var y = 0; y < fh; y++) {
          final o = y * frame.rowStride;
          dst.setRange(y * fw, (y + 1) * fw, frame.luma, o);
        }
      }

      final longest = math.max(fw, fh);
      final corners =
          _search(full, math.min(1.0, workSize / longest), _passes, keep) ??
          // Not worth it when the first search already saw nearly every pixel.
          (longest > workSize * 1.25
              ? _search(
                  full,
                  math.min(1.0, fineSize / longest),
                  _finePasses,
                  keep,
                )
              : null);
      if (corners == null) return null;
      return GridDetection(
        corners: [for (final p in corners) Point2(p.x, p.y)],
        warped: _warp(full, corners, warpedSize, warpedSize.toDouble()),
      );
    } finally {
      for (final m in owned) {
        m.dispose();
      }
    }
  }

  /// Looks for a grid in [full] shrunk by [scale]. Corners are in the pixels
  /// of [full].
  List<Vec2>? _search(
    cv.Mat full,
    double scale,
    List<_Pass> passes,
    cv.Mat Function(cv.Mat) keep,
  ) {
    final fw = full.cols, fh = full.rows;
    final small = scale < 1
        ? keep(
            cv.resize(full, (
              (fw * scale).round(),
              (fh * scale).round(),
            ), interpolation: cv.INTER_AREA),
          )
        : full;
    final w = small.cols, h = small.rows;
    final smooth = keep(cv.gaussianBlur(small, (3, 3), 0));
    final edgeImage = _Gray(Uint8List.fromList(smooth.data), w, h);
    final minArea = math.max(
      _minAreaFraction * w * h,
      math.pow(_minSide * scale, 2).toDouble(),
    );
    // Never wider than the first search needs: a larger one is slow, and the
    // grids only the second search finds have small cells.
    final blockSize = math.max(
      11,
      (math.min(workSize, math.max(w, h)) * 0.045).toInt() | 1,
    );

    final blurred = <int, cv.Mat>{3: smooth};
    for (final pass in passes) {
      final src = blurred[pass.blur] ??= keep(
        cv.gaussianBlur(small, (pass.blur, pass.blur), 0),
      );
      final bin = keep(
        cv.adaptiveThreshold(
          src,
          255,
          cv.ADAPTIVE_THRESH_GAUSSIAN_C,
          cv.THRESH_BINARY_INV,
          blockSize,
          pass.offset,
        ),
      );
      var search = bin;
      if (pass.dilate > 0) {
        final kernel = keep(
          cv.getStructuringElement(cv.MORPH_RECT, (pass.dilate, pass.dilate)),
        );
        search = keep(cv.dilate(bin, kernel));
      }

      final (contours, hierarchy) = cv.findContours(
        search,
        cv.RETR_LIST,
        cv.CHAIN_APPROX_NONE,
      );
      try {
        // A contour enclosing minArea has at least this many boundary
        // pixels; skipping shorter ones avoids an area call per speck.
        final minPoints = 2 * math.sqrt(minArea);
        final candidates = <(double, cv.VecPoint)>[];
        for (final c in contours) {
          if (c.length < minPoints) continue;
          final area = cv.contourArea(c);
          if (area >= minArea) candidates.add((area, c));
        }
        candidates.sort((a, b) => b.$1.compareTo(a.$1));

        for (final (_, contour) in candidates.take(_candidatesPerPass)) {
          final quad = _locate(
            contour,
            edgeImage,
            inset: pass.dilate > 0 ? (pass.dilate - 1) / 2 : 0,
          );
          if (quad == null || !_plausibleShape(quad, w, h, minArea)) continue;
          if (!_looksLikeSudoku(quad, search, bin)) continue;

          // Undo the resize: pixel centres sit at integer coordinates.
          final sx = fw / w, sy = fh / h;
          return [
            for (final p in quad)
              Vec2((p.x + 0.5) * sx - 0.5, (p.y + 0.5) * sy - 0.5),
          ];
        }
      } finally {
        contours.dispose();
        hierarchy.dispose();
      }
    }
    return null;
  }

  /// Corners of the grid outlined by [contour], ordered TL, TR, BR, BL.
  List<Vec2>? _locate(
    cv.VecPoint contour,
    _Gray gray, {
    required double inset,
  }) {
    final hullMat = cv.convexHull(contour);
    final hull = cv.VecPoint.fromMat(hullMat);
    List<Vec2> poly;
    double hullArea;
    try {
      hullArea = cv.contourArea(hull);
      final perimeter = cv.arcLength(hull, true);
      var eps = 0.004;
      while (true) {
        final approx = cv.approxPolyDP(hull, eps * perimeter, true);
        poly = [for (final p in approx) Vec2(p.x.toDouble(), p.y.toDouble())];
        approx.dispose();
        if (poly.length <= 14) break;
        eps *= 1.5;
      }
    } finally {
      hull.dispose();
      hullMat.dispose();
    }
    final rough = largestQuad(poly);
    if (rough == null || polygonArea(rough) < _minHullFill * hullArea) {
      return null;
    }

    final fitted = _fitToContour(
      orderCorners(rough),
      contour,
      inset,
      gray.width,
      gray.height,
    );
    if (fitted == null) return null;
    return _fitToEdge(orderCorners(fitted), gray);
  }

  /// Replaces the hull vertices by intersections of lines fitted to the
  /// contour points along each side, using only the part of a side near each
  /// corner so that bowed paper does not pull the corner off.
  List<Vec2>? _fitToContour(
    List<Vec2> q,
    cv.VecPoint contour,
    double inset,
    int width,
    int height,
  ) {
    final n = contour.length;
    final mat = cv.Mat.fromVec(contour);
    final Float64List pts;
    try {
      final raw = mat.data;
      final ints = Int32List.sublistView(raw);
      pts = Float64List(2 * n);
      var onFrameEdge = 0;
      for (var i = 0; i < n; i++) {
        final x = ints[2 * i], y = ints[2 * i + 1];
        if (x <= 0 || y <= 0 || x >= width - 1 || y >= height - 1) {
          onFrameEdge++;
        }
        pts[2 * i] = x.toDouble();
        pts[2 * i + 1] = y.toDouble();
      }
      // The border runs out of the frame, so at least one side is a guess.
      if (onFrameEdge > _maxFrameEdgeFraction * n) return null;
    } finally {
      mat.dispose();
    }
    final centre = centroid(q);
    final buf = Float64List(2 * n);

    Line2? side(Vec2 a, Vec2 b, double t0, double t1) {
      final d = b - a;
      final len = d.length;
      if (len < 1) return null;
      final u = d * (1 / len);
      final maxDist = math.max(3.0, 0.03 * len);
      var m = 0;
      for (var i = 0; i < n; i++) {
        final rx = pts[2 * i] - a.x, ry = pts[2 * i + 1] - a.y;
        final t = rx * u.x + ry * u.y;
        if (t <= t0 * len || t >= t1 * len) continue;
        if ((rx * u.y - ry * u.x).abs() >= maxDist) continue;
        buf[2 * m] = pts[2 * i];
        buf[2 * m + 1] = pts[2 * i + 1];
        m++;
      }
      if (m < 6) return null;
      final line = fitLine(buf, m);
      if (line == null || inset == 0) return line;
      // Dilation grew the blob outwards; move the side back in.
      var normal = Vec2(-line.dir.y, line.dir.x);
      if ((centre - line.point).dot(normal) < 0) normal = normal * -1;
      return Line2(line.point + normal * inset, line.dir);
    }

    final whole = <Line2>[];
    for (var i = 0; i < 4; i++) {
      final l = side(q[i], q[(i + 1) % 4], 0.1, 0.9);
      if (l == null) return null;
      whole.add(l);
    }
    final seed = <Vec2>[];
    for (var i = 0; i < 4; i++) {
      final p = intersect(whole[(i + 3) % 4], whole[i]);
      if (p == null) return null;
      seed.add(p);
    }

    final out = <Vec2>[];
    final limit = 0.06 * math.sqrt(math.max(1.0, polygonArea(seed)));
    for (var i = 0; i < 4; i++) {
      final prev = (i + 3) % 4, next = (i + 1) % 4;
      final la = side(seed[i], seed[prev], 0.04, 0.30) ?? whole[prev];
      final lb = side(seed[i], seed[next], 0.04, 0.30) ?? whole[i];
      final p = intersect(la, lb);
      if (p == null) return null;
      if ((p.x - seed[i].x).abs() > limit || (p.y - seed[i].y).abs() > limit) {
        return seed;
      }
      out.add(p);
    }
    return out;
  }

  /// Moves each side onto the outer edge of the printed border: the half-way
  /// point between paper and ink along profiles sampled across the side.
  List<Vec2> _fitToEdge(List<Vec2> start, _Gray gray) {
    var q = start;
    const steps = 24;
    final buf = Float64List(2 * steps);
    final kept = Float64List(2 * steps);
    final limit = 0.05 * math.sqrt(math.max(1.0, polygonArea(start)));
    for (final (outer, inner) in const [(0.03, 0.012), (0.012, 0.008)]) {
      final centre = centroid(q);
      final next = <Vec2>[];
      for (var i = 0; i < 4; i++) {
        final lines = <Line2>[];
        for (final b in [q[(i + 3) % 4], q[(i + 1) % 4]]) {
          final a = q[i];
          final d = b - a;
          final len = d.length;
          if (len < 1) return start;
          final u = d * (1 / len);
          var normal = Vec2(u.y, -u.x);
          if (((a + b) * 0.5 - centre).dot(normal) < 0) normal = normal * -1;
          var m = 0;
          for (var s = 0; s < steps; s++) {
            final t = 0.04 + (0.30 - 0.04) * s / (steps - 1);
            final p = _edgePoint(
              gray,
              a + d * t,
              normal,
              math.max(2.5, outer * len),
              math.max(2.5, inner * len),
            );
            if (p == null) continue;
            buf[2 * m] = p.x;
            buf[2 * m + 1] = p.y;
            m++;
          }
          var line = m >= 12 ? fitLine(buf, m) : null;
          if (line != null) {
            var k = 0;
            for (var j = 0; j < m; j++) {
              if (line.distanceTo(Vec2(buf[2 * j], buf[2 * j + 1])) < 1.0) {
                kept[2 * k] = buf[2 * j];
                kept[2 * k + 1] = buf[2 * j + 1];
                k++;
              }
            }
            if (k >= 12) line = fitLine(kept, k) ?? line;
          }
          lines.add(line ?? Line2(a, u));
        }
        final p = intersect(lines[0], lines[1]);
        // Checked on every round: sides that come out nearly parallel meet
        // thousands of pixels away, and the next round would sample all the
        // way there.
        if (p == null || (p - start[i]).length > limit) return start;
        next.add(p);
      }
      q = next;
    }
    return q;
  }

  /// Walks from [outer] pixels outside the side to [inner] pixels inside it
  /// and returns where the profile crosses half-way from paper to ink.
  Vec2? _edgePoint(_Gray g, Vec2 p, Vec2 normal, double outer, double inner) {
    final count = ((outer + inner) / 0.5).floor() + 1;
    final prof = Float64List(count);
    var darkest = 0;
    for (var j = 0; j < count; j++) {
      final o = outer - 0.5 * j;
      prof[j] = g.sample(p.x + o * normal.x, p.y + o * normal.y);
      if (prof[j] < prof[darkest]) darkest = j;
    }
    if (darkest == 0) return null;
    var paper = 0.0;
    for (var j = 0; j <= darkest; j++) {
      if (prof[j] > paper) paper = prof[j];
    }
    final ink = prof[darkest];
    if (paper - ink < 10) return null;
    final mid = (paper + ink) / 2;
    var j = darkest;
    while (j > 0 && prof[j - 1] < mid) {
      j--;
    }
    if (j == 0) return null;
    final f = (prof[j - 1] - mid) / (prof[j - 1] - prof[j] + 1e-6);
    final o = outer - 0.5 * (j - 1) - 0.5 * f;
    return p + normal * o;
  }

  bool _plausibleShape(List<Vec2> q, int w, int h, double minArea) {
    if (polygonArea(q) < minArea) return false;
    for (final p in q) {
      // A corner outside the frame was extrapolated, not seen.
      if (p.x < -0.5 || p.y < -0.5 || p.x > w - 0.5 || p.y > h - 0.5) {
        return false;
      }
    }
    if (!isConvexQuad(q)) return false;
    final s = [for (var i = 0; i < 4; i++) (q[(i + 1) % 4] - q[i]).length];
    final shortest = s.reduce(math.min), longest = s.reduce(math.max);
    if (shortest < _minSideRatio * longest) return false;
    for (var i = 0; i < 2; i++) {
      if (math.min(s[i], s[i + 2]) <
          _minOppositeRatio * math.max(s[i], s[i + 2])) {
        return false;
      }
    }
    for (var i = 0; i < 4; i++) {
      final a = q[(i + 3) % 4] - q[i], b = q[(i + 1) % 4] - q[i];
      if ((a.dot(b) / (a.length * b.length)).abs() > _maxCornerCos) {
        return false;
      }
    }
    return true;
  }

  /// [search] is the binary image the contour came from (possibly dilated);
  /// [bin] is the undilated one, which is what must be free of extra lines.
  bool _looksLikeSudoku(List<Vec2> q, cv.Mat search, cv.Mat bin) {
    const side = _scoreSide + 1;
    final on = scoreGrid(_warp(search, q, side, _scoreSide.toDouble()), side);
    if (on.onLines < _minOnLines) return false;
    final score = identical(search, bin)
        ? on
        : scoreGrid(_warp(bin, q, side, _scoreSide.toDouble()), side);
    return score.betweenLines <= _maxBetweenLines &&
        score.density <= _maxDensity;
  }

  /// Rectifies [q] onto a [size] x [size] image with the corners mapped to
  /// (0, 0), ([extent], 0), ([extent], [extent]) and (0, [extent]).
  Uint8List _warp(cv.Mat src, List<Vec2> q, int size, double extent) {
    final from = cv.VecPoint2f.fromList([
      for (final p in q) cv.Point2f(p.x, p.y),
    ]);
    final to = cv.VecPoint2f.fromList([
      cv.Point2f(0, 0),
      cv.Point2f(extent, 0),
      cv.Point2f(extent, extent),
      cv.Point2f(0, extent),
    ]);
    final m = cv.getPerspectiveTransform2f(from, to);
    final out = cv.warpPerspective(src, m, (size, size));
    try {
      return Uint8List.fromList(out.data);
    } finally {
      out.dispose();
      m.dispose();
      from.dispose();
      to.dispose();
    }
  }
}

/// Tightly packed 8-bit image with bilinear sampling.
class _Gray {
  _Gray(this.data, this.width, this.height);
  final Uint8List data;
  final int width;
  final int height;

  double sample(double x, double y) {
    final cx = x < 0 ? 0.0 : (x > width - 1 ? width - 1.0 : x);
    final cy = y < 0 ? 0.0 : (y > height - 1 ? height - 1.0 : y);
    final x0 = cx.floor(), y0 = cy.floor();
    final x1 = x0 + 1 < width ? x0 + 1 : x0;
    final y1 = y0 + 1 < height ? y0 + 1 : y0;
    final fx = cx - x0, fy = cy - y0;
    final top = data[y0 * width + x0] * (1 - fx) + data[y0 * width + x1] * fx;
    final bot = data[y1 * width + x0] * (1 - fx) + data[y1 * width + x1] * fx;
    return top * (1 - fy) + bot * fy;
  }
}
