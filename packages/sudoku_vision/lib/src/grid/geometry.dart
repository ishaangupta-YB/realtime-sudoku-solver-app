import 'dart:math' as math;
import 'dart:typed_data';

/// A point or direction in image pixels.
class Vec2 {
  const Vec2(this.x, this.y);
  final double x;
  final double y;

  Vec2 operator +(Vec2 o) => Vec2(x + o.x, y + o.y);
  Vec2 operator -(Vec2 o) => Vec2(x - o.x, y - o.y);
  Vec2 operator *(double s) => Vec2(x * s, y * s);
  double dot(Vec2 o) => x * o.x + y * o.y;
  double cross(Vec2 o) => x * o.y - y * o.x;
  double get length => math.sqrt(x * x + y * y);
}

/// An infinite line through [point] along the unit vector [dir].
class Line2 {
  const Line2(this.point, this.dir);
  final Vec2 point;
  final Vec2 dir;

  double distanceTo(Vec2 p) => (p - point).cross(dir).abs();
}

Vec2 centroid(List<Vec2> pts) {
  var sx = 0.0, sy = 0.0;
  for (final p in pts) {
    sx += p.x;
    sy += p.y;
  }
  return Vec2(sx / pts.length, sy / pts.length);
}

/// Orders four points top-left, top-right, bottom-right, bottom-left.
///
/// The points are sorted clockwise (as seen on screen) around their centroid
/// and rotated so that the one with the smallest x + y comes first.
List<Vec2> orderCorners(List<Vec2> pts) {
  assert(pts.length == 4);
  final c = centroid(pts);
  final sorted = [...pts]
    ..sort(
      (a, b) => math
          .atan2(a.y - c.y, a.x - c.x)
          .compareTo(math.atan2(b.y - c.y, b.x - c.x)),
    );
  var first = 0;
  for (var i = 1; i < 4; i++) {
    if (sorted[i].x + sorted[i].y < sorted[first].x + sorted[first].y) {
      first = i;
    }
  }
  return [for (var i = 0; i < 4; i++) sorted[(first + i) % 4]];
}

/// Unsigned area of a simple polygon.
double polygonArea(List<Vec2> pts) {
  var s = 0.0;
  for (var i = 0; i < pts.length; i++) {
    s += pts[i].cross(pts[(i + 1) % pts.length]);
  }
  return s.abs() / 2;
}

bool isConvexQuad(List<Vec2> q) {
  var sign = 0;
  for (var i = 0; i < 4; i++) {
    final c = (q[(i + 1) % 4] - q[i]).cross(q[(i + 2) % 4] - q[(i + 1) % 4]);
    if (c == 0) return false;
    final s = c > 0 ? 1 : -1;
    if (sign == 0) {
      sign = s;
    } else if (s != sign) {
      return false;
    }
  }
  return true;
}

/// The four vertices of [poly] spanning the largest area, or null if [poly]
/// has fewer than four vertices. [poly] must be convex and in boundary order.
List<Vec2>? largestQuad(List<Vec2> poly) {
  final n = poly.length;
  if (n < 4) return null;
  List<Vec2>? best;
  var bestArea = -1.0;
  for (var a = 0; a < n; a++) {
    for (var b = a + 1; b < n; b++) {
      for (var c = b + 1; c < n; c++) {
        for (var d = c + 1; d < n; d++) {
          final q = [poly[a], poly[b], poly[c], poly[d]];
          final area = polygonArea(q);
          if (area > bestArea) {
            bestArea = area;
            best = q;
          }
        }
      }
    }
  }
  return best;
}

Vec2? intersect(Line2 a, Line2 b) {
  final den = a.dir.cross(b.dir);
  if (den.abs() < 1e-9) return null;
  final t = (b.point - a.point).cross(b.dir) / den;
  return a.point + a.dir * t;
}

/// Total-least-squares line fit with Huber reweighting.
///
/// [xy] holds interleaved x, y coordinates; the first [count] points are
/// used. Returns null for fewer than two points or a degenerate cloud.
Line2? fitLine(Float64List xy, int count, {double huber = 1.345}) {
  if (count < 2) return null;
  final w = Float64List(count)..fillRange(0, count, 1.0);
  Line2? line;
  for (var iter = 0; iter < 6; iter++) {
    var sw = 0.0, mx = 0.0, my = 0.0;
    for (var i = 0; i < count; i++) {
      sw += w[i];
      mx += w[i] * xy[2 * i];
      my += w[i] * xy[2 * i + 1];
    }
    if (sw <= 0) return line;
    mx /= sw;
    my /= sw;
    var sxx = 0.0, sxy = 0.0, syy = 0.0;
    for (var i = 0; i < count; i++) {
      final dx = xy[2 * i] - mx, dy = xy[2 * i + 1] - my;
      sxx += w[i] * dx * dx;
      sxy += w[i] * dx * dy;
      syy += w[i] * dy * dy;
    }
    if (sxx + syy < 1e-12) return line;
    final theta = 0.5 * math.atan2(2 * sxy, sxx - syy);
    line = Line2(Vec2(mx, my), Vec2(math.cos(theta), math.sin(theta)));
    for (var i = 0; i < count; i++) {
      final d = line.distanceTo(Vec2(xy[2 * i], xy[2 * i + 1]));
      w[i] = d <= huber ? 1.0 : huber / d;
    }
  }
  return line;
}
