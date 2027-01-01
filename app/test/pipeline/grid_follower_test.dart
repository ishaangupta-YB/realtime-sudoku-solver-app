import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_ar/pipeline/grid_follower.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../support/fixtures.dart';
import '../support/handheld.dart';

double _worst(List<Point2> a, List<Point2> b) => [
  for (var i = 0; i < 4; i++)
    math.sqrt(math.pow(a[i].x - b[i].x, 2) + math.pow(a[i].y - b[i].y, 2)),
].reduce(math.max);

Scene _scene(String name) => scenes.firstWhere((s) => s.name == name);

void main() {
  final fixtures = loadFixtures();

  test('follows a grid in a moving hand without detecting it again', () {
    for (final name in ['tremor', 'moving', 'tilt 45']) {
      final shot = HandheldShot(fixtures.first, _scene(name), 3);
      final follower = GridFollower();
      follower.follow(shot.frame(0));
      follower.moveTo(shot.corners(0));
      for (var i = 1; i <= 10; i++) {
        final found = follower.follow(shot.frame(i / 30));
        expect(found, isNotNull, reason: '$name frame $i');
        // A tenth of a cell: errors add up, but slowly.
        expect(
          _worst(found!, shot.corners(i / 30)),
          lessThan(6),
          reason: '$name frame $i',
        );
      }
      follower.dispose();
      shot.dispose();
    }
  });

  test('a hand over a quarter of the page does not stop it', () {
    final shot = HandheldShot(fixtures.first, _scene('tremor'), 4);
    final follower = GridFollower();
    addTearDown(follower.dispose);
    addTearDown(shot.dispose);
    follower.follow(shot.frame(0));
    follower.moveTo(shot.corners(0));
    for (var i = 1; i <= 6; i++) {
      final frame = shot.frame(i / 30);
      for (var y = 640; y < 1280; y++) {
        frame.luma.fillRange(y * 720 + 360, (y + 1) * 720, 150);
      }
      final found = follower.follow(frame);
      expect(found, isNotNull, reason: 'frame $i');
      expect(_worst(found!, shot.corners(i / 30)), lessThan(10));
    }
  });

  test('a cut to another picture is not followed', () {
    final shot = HandheldShot(fixtures.first, _scene('steady'), 5);
    final follower = GridFollower();
    addTearDown(follower.dispose);
    addTearDown(shot.dispose);
    follower.follow(shot.frame(0));
    follower.moveTo(shot.corners(0));
    final random = math.Random(1);
    final noise = GrayFrame(
      luma: Uint8List.fromList([
        for (var i = 0; i < 720 * 1280; i++) random.nextInt(256),
      ]),
      width: 720,
      height: 1280,
      rowStride: 720,
    );
    expect(follower.follow(noise), isNull);
    expect(follower.corners, isNull);
    expect(follower.follow(shot.frame(0)), isNull);
  });

  group('fitPerspective', () {
    const quad = [
      Point2(100, 120),
      Point2(520, 80),
      Point2(560, 600),
      Point2(60, 540),
    ];
    final h = squareToQuad(quad)!;
    Point2 project(List<double> m, Point2 p) {
      final w = m[6] * p.x + m[7] * p.y + m[8];
      return Point2(
        (m[0] * p.x + m[1] * p.y + m[2]) / w,
        (m[3] * p.x + m[4] * p.y + m[5]) / w,
      );
    }

    final grid = [
      for (var i = 0; i < 100; i++) Point2(i % 10 / 9, i ~/ 10 / 9),
    ];

    test('recovers the perspective with a third of the points astray', () {
      final random = math.Random(2);
      final seen = [
        for (var i = 0; i < 100; i++)
          i % 3 == 0
              ? Point2(random.nextDouble() * 640, random.nextDouble() * 640)
              : project(h, grid[i]),
      ];
      final fit = fitPerspective(grid, seen, tolerance: 1.5)!;
      expect(fit.inliers, greaterThanOrEqualTo(66));
      for (var k = 0; k < 4; k++) {
        final p = project(
          fit.matrix,
          const [Point2(0, 0), Point2(1, 0), Point2(1, 1), Point2(0, 1)][k],
        );
        expect(p.x, closeTo(quad[k].x, 0.1));
        expect(p.y, closeTo(quad[k].y, 0.1));
      }
    });

    test('points on one line determine nothing', () {
      final line = [for (var i = 0; i < 20; i++) Point2(i / 19, 0.5)];
      expect(fitPerspective(line, line, tolerance: 1), isNull);
    });
  });
}
