import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_vision/src/grid/geometry.dart';
import 'package:sudoku_vision/src/grid/grid_score.dart';

void main() {
  group('orderCorners', () {
    const tl = Vec2(10, 20), tr = Vec2(110, 25);
    const br = Vec2(105, 130), bl = Vec2(5, 120);

    test('returns TL, TR, BR, BL for every input permutation', () {
      final pts = [tl, tr, br, bl];
      for (var a = 0; a < 4; a++) {
        for (var b = 0; b < 4; b++) {
          for (var c = 0; c < 4; c++) {
            for (var d = 0; d < 4; d++) {
              if ({a, b, c, d}.length != 4) continue;
              final o = orderCorners([pts[a], pts[b], pts[c], pts[d]]);
              expect(o, [tl, tr, br, bl]);
            }
          }
        }
      }
    });

    test('keeps clockwise order for a grid tilted by 30 degrees', () {
      final c = math.cos(math.pi / 6), s = math.sin(math.pi / 6);
      Vec2 rot(Vec2 p) =>
          Vec2(200 + p.x * c - p.y * s, 200 + p.x * s + p.y * c);
      final sq = [
        const Vec2(-100, -100),
        const Vec2(100, -100),
        const Vec2(100, 100),
        const Vec2(-100, 100),
      ].map(rot).toList();
      final o = orderCorners(sq.reversed.toList());
      expect(o, sq);
    });
  });

  test('polygonArea and isConvexQuad', () {
    const sq = [Vec2(0, 0), Vec2(4, 0), Vec2(4, 3), Vec2(0, 3)];
    expect(polygonArea(sq), 12);
    expect(isConvexQuad(sq), isTrue);
    expect(
      isConvexQuad(const [Vec2(0, 0), Vec2(4, 0), Vec2(1, 1), Vec2(0, 3)]),
      isFalse,
    );
    expect(
      isConvexQuad(const [Vec2(0, 0), Vec2(4, 3), Vec2(4, 0), Vec2(0, 3)]),
      isFalse,
    );
  });

  test('largestQuad drops the vertices that cut corners', () {
    const poly = [
      Vec2(0, 0),
      Vec2(50, -1),
      Vec2(100, 0),
      Vec2(101, 50),
      Vec2(100, 100),
      Vec2(0, 100),
    ];
    expect(largestQuad(poly), const [
      Vec2(0, 0),
      Vec2(100, 0),
      Vec2(100, 100),
      Vec2(0, 100),
    ]);
    expect(largestQuad(poly.sublist(0, 3)), isNull);
  });

  test('intersect', () {
    final p = intersect(
      const Line2(Vec2(0, 5), Vec2(1, 0)),
      const Line2(Vec2(3, 0), Vec2(0, 1)),
    )!;
    expect(p.x, closeTo(3, 1e-9));
    expect(p.y, closeTo(5, 1e-9));
    expect(
      intersect(
        const Line2(Vec2(0, 5), Vec2(1, 0)),
        const Line2(Vec2(0, 9), Vec2(1, 0)),
      ),
      isNull,
    );
  });

  group('fitLine', () {
    test('recovers a line and ignores outliers', () {
      final xy = Float64List(2 * 40);
      for (var i = 0; i < 40; i++) {
        xy[2 * i] = i.toDouble();
        xy[2 * i + 1] = 3 + 0.5 * i + (i.isEven ? 0.05 : -0.05);
      }
      for (final i in [5, 17, 30]) {
        xy[2 * i + 1] += 25;
      }
      final line = fitLine(xy, 40)!;
      expect((line.dir.y / line.dir.x), closeTo(0.5, 0.01));
      expect(line.distanceTo(const Vec2(0, 3)), lessThan(0.3));
      expect(line.distanceTo(const Vec2(39, 22.5)), lessThan(0.3));
    });

    test('handles vertical lines and degenerate input', () {
      final xy = Float64List.fromList([7, 0, 7, 10, 7, 20, 7, 30]);
      final line = fitLine(xy, 4)!;
      expect(line.dir.x.abs(), lessThan(1e-9));
      expect(fitLine(xy, 1), isNull);
      expect(fitLine(Float64List.fromList([1, 1, 1, 1, 1, 1]), 3), isNull);
    });
  });

  group('scoreGrid', () {
    const side = 253;
    Uint8List grid(int n) {
      final img = Uint8List(side * side);
      for (var k = 0; k <= n; k++) {
        final c = (k * (side - 1) / n).round();
        for (var i = 0; i < side; i++) {
          for (var t = -1; t <= 1; t++) {
            final j = (c + t).clamp(0, side - 1);
            img[i * side + j] = 255;
            img[j * side + i] = 255;
          }
        }
      }
      return img;
    }

    test('a 9x9 grid has every line and nothing between', () {
      final s = scoreGrid(grid(9), side);
      expect(s.onLines, 180);
      expect(s.betweenLines, 0);
      expect(s.density, inInclusiveRange(0.15, 0.3));
    });

    test('an 18x18 grid has lines between the expected ones', () {
      final s = scoreGrid(grid(18), side);
      expect(s.onLines, 180);
      expect(s.betweenLines, 162);
    });

    test('a 3x3 grid lacks most lines', () {
      expect(scoreGrid(grid(3), side).onLines, 72);
    });

    test('an empty image scores zero', () {
      final s = scoreGrid(Uint8List(side * side), side);
      expect([s.onLines, s.betweenLines, s.density], [0, 0, 0]);
    });
  });
}
