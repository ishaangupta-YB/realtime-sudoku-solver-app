import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import 'support.dart';

const _square = [
  Point2(140, 60),
  Point2(500, 60),
  Point2(500, 420),
  Point2(140, 420),
];
const _perspective = [
  Point2(170.3, 71.6),
  Point2(488.2, 55.4),
  Point2(531.7, 398.9),
  Point2(118.5, 431.2),
];

List<Point2> _rotated(List<Point2> q, double degrees) {
  final c = math.cos(degrees * math.pi / 180);
  final s = math.sin(degrees * math.pi / 180);
  const cx = 320.0, cy = 240.0;
  return [
    for (final p in q)
      Point2(
        cx + (p.x - cx) * c - (p.y - cy) * s,
        cy + (p.x - cx) * s + (p.y - cy) * c,
      ),
  ];
}

/// Mean gray of the warped image over cell ([row], [col]), avoiding lines.
double _cellMean(Uint8List warped, int row, int col) {
  const cell = warpedSize / 9;
  var sum = 0, n = 0;
  for (var y = (row * cell + 12).round(); y < ((row + 1) * cell - 12); y++) {
    for (var x = (col * cell + 12).round(); x < ((col + 1) * cell - 12); x++) {
      sum += warped[y * warpedSize + x];
      n++;
    }
  }
  return sum / n;
}

void main() {
  late GridDetector detector;
  setUp(() => detector = GridDetector());
  tearDown(() => detector.dispose());

  group('rendered 9x9 grid', () {
    final cases = <String, List<Point2>>{
      'fronto-parallel': _square,
      'perspective': _perspective,
      'rotated 20 degrees': _rotated(_perspective, 20),
      'rotated -35 degrees': _rotated(const [
        Point2(170, 90),
        Point2(470, 90),
        Point2(470, 390),
        Point2(170, 390),
      ], -35),
    };
    for (final entry in cases.entries) {
      test('${entry.key}: corners within 1 px, in TL TR BR BL order', () {
        final truth = entry.value;
        final frame = renderGrid(q: truth, filled: sampleGivens, noise: 4);
        final found = detector.detect(frame);
        expect(found, isNotNull);
        expect(found!.corners, hasLength(4));
        for (var i = 0; i < 4; i++) {
          expect(
            distance(found.corners[i], truth[i]),
            lessThan(1.0),
            reason: 'corner $i',
          );
        }
      });
    }

    test('warp is 450 x 450, packed, upright and spans border to border', () {
      final frame = renderGrid(q: _perspective, filled: sampleGivens);
      final warped = detector.detect(frame)!.warped;
      expect(warped, hasLength(warpedSize * warpedSize));
      // The border fills the outermost pixels on every side.
      for (var i = 20; i < warpedSize - 20; i += 10) {
        expect(warped[1 * warpedSize + i], lessThan(110), reason: 'top $i');
        expect(warped[448 * warpedSize + i], lessThan(110), reason: 'bottom');
        expect(warped[i * warpedSize + 1], lessThan(110), reason: 'left $i');
        expect(warped[i * warpedSize + 448], lessThan(110), reason: 'right');
      }
      // Cells with a blob are darker than empty ones, at the right place.
      for (var i = 0; i < 81; i++) {
        final mean = _cellMean(warped, i ~/ 9, i % 9);
        if (sampleGivens.contains(i)) {
          expect(mean, lessThan(190), reason: 'cell $i');
        } else {
          expect(mean, greaterThan(205), reason: 'cell $i');
        }
      }
    });

    test('a grid that is small in a large frame', () {
      // 220 px of 1280: hairlines vanish when the frame is shrunk.
      const q = [
        Point2(480.5, 300.2),
        Point2(700.1, 296.4),
        Point2(704.9, 515.8),
        Point2(483.2, 520.6),
      ];
      final frame = renderGrid(
        q: q,
        width: 1280,
        height: 960,
        filled: sampleGivens,
        noise: 3,
      );
      final found = detector.detect(frame);
      expect(found, isNotNull);
      expect(cornerError(found!.corners, q), lessThan(0.01));
    });

    test('row stride padding is ignored', () {
      final plain = detector.detect(renderGrid(q: _perspective))!;
      final padded = detector.detect(
        renderGrid(q: _perspective, stridePadding: 13),
      )!;
      expect(padded.warped, plain.warped);
      for (var i = 0; i < 4; i++) {
        expect(distance(padded.corners[i], plain.corners[i]), 0);
      }
    });

    test('corners scale with a frame larger than the working size', () {
      final truth = [for (final p in _perspective) Point2(p.x * 3, p.y * 3)];
      final frame = renderGrid(q: truth, width: 1920, height: 1440);
      final found = detector.detect(frame)!;
      for (var i = 0; i < 4; i++) {
        expect(distance(found.corners[i], truth[i]), lessThan(1.5));
      }
    });

    test('is found inside a separate closed outline', () {
      const q = [
        Point2(190, 110),
        Point2(450, 110),
        Point2(450, 370),
        Point2(190, 370),
      ];
      for (final frame in [0.08, 0.25]) {
        final found = detector.detect(
          renderGrid(q: q, filled: sampleGivens, frame: frame),
        );
        expect(found, isNotNull, reason: 'outline at $frame');
        for (var i = 0; i < 4; i++) {
          expect(distance(found!.corners[i], q[i]), lessThan(1.0));
        }
      }
    });

    test('same detector gives the same answer on repeated frames', () {
      final frame = renderGrid(q: _perspective, filled: sampleGivens);
      final a = detector.detect(frame)!, b = detector.detect(frame)!;
      expect(b.warped, a.warped);
    });
  });

  group('returns null for', () {
    GrayFrame flat(int v) => GrayFrame(
      luma: Uint8List(640 * 480)..fillRange(0, 640 * 480, v),
      width: 640,
      height: 480,
      rowStride: 640,
    );

    test('a blank frame', () {
      expect(detector.detect(flat(200)), isNull);
      expect(detector.detect(flat(0)), isNull);
    });

    test('noise', () {
      final rng = math.Random(1);
      final luma = Uint8List.fromList(
        List.generate(640 * 480, (_) => rng.nextInt(256)),
      );
      expect(
        detector.detect(
          GrayFrame(luma: luma, width: 640, height: 480, rowStride: 640),
        ),
        isNull,
      );
    });

    test('a checkerboard', () {
      final luma = Uint8List(640 * 480);
      for (var y = 0; y < 480; y++) {
        for (var x = 0; x < 640; x++) {
          luma[y * 640 + x] = ((x ~/ 80 + y ~/ 60).isEven) ? 230 : 30;
        }
      }
      expect(
        detector.detect(
          GrayFrame(luma: luma, width: 640, height: 480, rowStride: 640),
        ),
        isNull,
      );
    });

    for (final n in [1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 15, 16, 18, 27]) {
      test('a $n x $n grid', () {
        for (final boldEvery in [0, 3]) {
          for (final q in [_square, _perspective]) {
            final frame = renderGrid(q: q, n: n, boldEvery: boldEvery);
            expect(detector.detect(frame), isNull, reason: 'bold $boldEvery');
          }
        }
      });
    }

    test('a grid too small in the frame', () {
      const q = [
        Point2(280, 200),
        Point2(380, 200),
        Point2(380, 300),
        Point2(280, 300),
      ];
      expect(detector.detect(renderGrid(q: q)), isNull);
    });

    test('a grid cut off by the frame edge', () {
      final q = [for (final p in _square) Point2(p.x + 260, p.y)];
      expect(detector.detect(renderGrid(q: q)), isNull);
    });

    test('a tilted grid with one corner outside the frame', () {
      final q = _rotated([for (final p in _square) Point2(p.x, p.y - 15)], 40);
      expect(q.any((p) => p.y < 0), isTrue);
      expect(detector.detect(renderGrid(q: q, filled: sampleGivens)), isNull);
    });

    test('a 9 x 9 table with extra column dividers', () {
      for (final offset in [0.2, 0.25, 0.33, 0.5]) {
        final frame = renderGrid(
          q: _square,
          extraColumns: [for (var k = 0; k < 9; k++) (k + offset) / 9],
        );
        expect(detector.detect(frame), isNull, reason: 'offset $offset');
      }
    });

    test('a tiny frame', () {
      expect(
        detector.detect(
          GrayFrame(luma: Uint8List(64), width: 8, height: 8, rowStride: 8),
        ),
        isNull,
      );
    });
  });

  test('rejects a buffer shorter than the frame and use after dispose', () {
    expect(
      () => detector.detect(
        GrayFrame(luma: Uint8List(100), width: 64, height: 64, rowStride: 64),
      ),
      throwsArgumentError,
    );
    final d = GridDetector()..dispose();
    expect(() => d.detect(renderGrid(q: _square)), throwsStateError);
  });
}
