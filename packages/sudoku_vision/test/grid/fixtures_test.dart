import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import 'support.dart';

double _mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;

double _percentile(List<double> v, double p) {
  final s = [...v]..sort();
  return s[((s.length - 1) * p).round()];
}

String _pct(double v) => '${(v * 100).toStringAsFixed(2)}%';

void main() {
  late List<Fixture> fixtures;
  late GridDetector detector;

  setUpAll(() {
    fixtures = loadFixtures();
    detector = GridDetector();
  });
  tearDownAll(() => detector.dispose());

  test('fixtures are complete and well-formed', () {
    expect(fixtures, hasLength(40));
    for (final f in fixtures) {
      expect(f.cells, hasLength(81), reason: f.name);
      expect(f.cells.every((c) => c >= 0 && c <= 9), isTrue, reason: f.name);
      expect(f.cells.where((c) => c != 0).length, greaterThanOrEqualTo(17));
      expect(f.corners, hasLength(4), reason: f.name);
      // TL TR BR BL: clockwise on screen, top-left first.
      final c = f.corners;
      expect(c[0].x < c[1].x && c[3].x < c[2].x, isTrue, reason: f.name);
      expect(c[0].y < c[3].y && c[1].y < c[2].y, isTrue, reason: f.name);
    }
  });

  test('detection rate and corner error on fixture photos', () {
    final errors = <double>[], datasetErrors = <double>[];
    final missed = <String>[];
    for (final f in fixtures) {
      final found = detector.detect(f.frame);
      if (found == null) {
        missed.add(f.name);
        continue;
      }
      expect(found.warped, hasLength(warpedSize * warpedSize));
      final e = cornerError(found.corners, f.corners);
      errors.add(e);
      datasetErrors.add(cornerError(found.corners, f.datasetCorners));
    }
    final rate = errors.length / fixtures.length;
    // ignore: avoid_print
    print(
      'MEASURED detection ${errors.length}/${fixtures.length} '
      '(missed: $missed); '
      'worst-corner error / mean side vs reviewed corners: '
      'mean ${_pct(_mean(errors))} median ${_pct(_percentile(errors, 0.5))} '
      'p95 ${_pct(_percentile(errors, 0.95))} max ${_pct(_percentile(errors, 1))}; '
      'vs dataset outlines: mean ${_pct(_mean(datasetErrors))} '
      'median ${_pct(_percentile(datasetErrors, 0.5))} '
      'p95 ${_pct(_percentile(datasetErrors, 0.95))} '
      'max ${_pct(_percentile(datasetErrors, 1))}',
    );
    expect(rate, greaterThanOrEqualTo(0.95));
    expect(_mean(errors), lessThan(0.005));
    expect(_percentile(errors, 1), lessThan(0.02));
    expect(_mean(datasetErrors), lessThan(0.02));
  });

  test('the same photos with the sudoku erased are rejected', () {
    final accepted = <String>[];
    for (final f in fixtures) {
      if (detector.detect(eraseQuad(f.frame, f.corners)) != null) {
        accepted.add(f.name);
      }
    }
    // ignore: avoid_print
    print('MEASURED false detections ${accepted.length}/${fixtures.length}');
    expect(accepted, isEmpty);
  });

  test('per-frame time', () {
    final erased = [for (final f in fixtures) eraseQuad(f.frame, f.corners)];
    for (final f in fixtures.take(5)) {
      detector.detect(f.frame);
    }
    List<double> time(Iterable<GrayFrame> frames) {
      final ms = <double>[];
      for (var round = 0; round < 3; round++) {
        for (final frame in frames) {
          final sw = Stopwatch()..start();
          detector.detect(frame);
          ms.add(sw.elapsedMicroseconds / 1000);
        }
      }
      return ms;
    }

    final hit = time(fixtures.map((f) => f.frame));
    final miss = time(erased);
    String row(List<double> v) =>
        'mean ${_mean(v).toStringAsFixed(1)} ms '
        'median ${_percentile(v, 0.5).toStringAsFixed(1)} ms '
        'p95 ${_percentile(v, 0.95).toStringAsFixed(1)} ms '
        'max ${_percentile(v, 1).toStringAsFixed(1)} ms';
    // ignore: avoid_print
    print('MEASURED time with grid: ${row(hit)}; without grid: ${row(miss)}');
    // Loose bound that only catches gross regressions on slow CI runners.
    expect(_percentile(hit, 0.5), lessThan(150));
    expect(_percentile(miss, 0.5), lessThan(250));
  });
}
