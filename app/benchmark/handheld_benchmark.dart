// Time to solution and overlay alignment with a hand-held camera:
//
//   cd app && flutter test benchmark/handheld_benchmark.dart
//
// Films fixture photos with the simulated camera of
// `test/support/handheld.dart` and runs the whole pipeline on the frames.
//   HANDHELD_EVERY=1    every fixture instead of every 4th
//   HANDHELD_SCENE=far  only the scenes whose name contains this
//   HANDHELD_SEED=7     other movements
//   HANDHELD_PAGES=rendered  sudokus drawn as on a screen, not the photos
//
// Times are in frames of a 30 fps camera, not in this machine's milliseconds.
// "lag" is the overlay against the page where it is one frame later, when
// the result reaches the screen; "fit" is against the frame itself. Both are
// the worst cell's distance, in cells. "gaps" counts the photos with a blank
// cell still left open at the end, "over" those where a right digit was drawn
// over its printed twin, "drops" the frames the overlay blinked.
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_ar/pipeline/pipeline_worker.dart';
import 'package:sudoku_ar/pipeline/puzzle_tracker.dart';
import 'package:sudoku_ar/ui/solution_overlay.dart';
import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../test/support/fixtures.dart';
import '../test/support/handheld.dart';
import '../test/support/rendered_pages.dart';

const _frames = 45;
const _fps = 30.0;

/// Largest distance of a cell centre from where it is, in cells, whichever
/// corner is called the first.
double _misfit(List<Point2> shown, List<Point2> truth) {
  final b = gridToFrame(truth)!;
  final cell = (cellCentre(b, 40) - cellCentre(b, 39)).distance;
  var best = double.infinity;
  for (var k = 0; k < 4; k++) {
    final a = gridToFrame([for (var i = 0; i < 4; i++) shown[(i + k) & 3]]);
    if (a == null) continue;
    var worst = 0.0;
    for (final c in const [0, 8, 40, 72, 80]) {
      worst = math.max(
        worst,
        (cellCentre(a, c) - cellCentre(b, c)).distance / cell,
      );
    }
    best = math.min(best, worst);
  }
  return best;
}

class _Result {
  final outline = <int>[], solved = <int>[];
  final fit = <double>[], lag = <double>[], work = <double>[];
  final wrong = <String>[], silent = <String>[];
  final missing = <int>[];
  int over = 0, shots = 0, dropouts = 0, shownFrames = 0;
}

_Result _run(Scene scene, List<Fixture> fixtures, Uint8List model, int seed) {
  cv.setNumThreads(2);
  final out = _Result();
  final processor = FrameProcessor(model);
  for (var n = 0; n < fixtures.length; n++) {
    final fixture = fixtures[n];
    final solution = solveSudoku(fixture.cells).solution!;
    final shot = HandheldShot(fixture, scene, seed + n);
    processor.reset();
    var outline = -1, solved = -1, bad = false, visible = 0;
    var gaps = 0;
    var over = false;
    String? fault;
    for (var i = 0; i < _frames; i++) {
      final t = i / _fps;
      final frame = shot.frame(t);
      final watch = Stopwatch()..start();
      final s = processor.process(frame, (t * 1e6).round());
      out.work.add(watch.elapsedMicroseconds / 1000);
      if (!shot.inView(t) && visible == 0) continue;
      visible++;
      if (s.corners != null && outline < 0) outline = visible;
      if (s.phase != ScanPhase.solved) {
        if (solved >= 0) out.dropouts++;
        continue;
      }
      if (solved < 0) solved = visible;
      out.shownFrames++;
      final shown = s.displayedDigits;
      // The labels are of the upright page; so is the snapshot.
      gaps = 0;
      for (var c = 0; c < 81; c++) {
        if (shown[c] == 0) {
          if (fixture.cells[c] == 0) gaps++;
        } else if (shown[c] == solution[c]) {
          if (fixture.cells[c] != 0) over = true;
        } else {
          bad = true;
          fault ??=
              'frame $i cell $c print ${fixture.cells[c]} '
              'shown ${shown[c]} truth ${solution[c]}';
        }
      }
      out.fit.add(_misfit(s.corners!, shot.corners(t)));
      out.lag.add(
        _misfit(
          s.cornersAt(((t + 1 / _fps) * 1e6).round())!,
          shot.corners(t + 1 / _fps),
        ),
      );
    }
    shot.dispose();
    // Nothing to measure when the grid does not fit the picture.
    if (visible < _frames ~/ 2) continue;
    out.shots++;
    if (outline >= 0) out.outline.add(outline);
    if (solved >= 0) out.solved.add(solved);
    if (solved < 0) out.silent.add(fixture.name.split('image').last);
    if (bad) out.wrong.add('${fixture.name} ($fault)');
    if (gaps > 0) out.missing.add(gaps);
    if (over) out.over++;
  }
  processor.dispose();
  return out;
}

String _pick(List<num> values, double p, [int digits = 0]) {
  if (values.isEmpty) return '-';
  final s = [...values]..sort();
  return s[((s.length - 1) * p).round()].toStringAsFixed(digits);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('hand-held', () async {
    final every = int.parse(Platform.environment['HANDHELD_EVERY'] ?? '4');
    final only = Platform.environment['HANDHELD_SCENE'] ?? '';
    final seed = int.parse(Platform.environment['HANDHELD_SEED'] ?? '1000');
    final scratch = Directory.systemTemp.createTempSync('handheld');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final all = Platform.environment['HANDHELD_PAGES'] == 'rendered'
        ? await renderPages(scratch)
        : loadFixtures();
    final fixtures = [for (var i = 0; i < all.length; i += every) all[i]];
    final model = loadModel();
    final chosen = [
      for (final s in scenes)
        if (s.name.contains(only)) s,
    ];
    final results = List<_Result?>.filled(chosen.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < chosen.length) {
        final k = next++;
        final scene = chosen[k];
        results[k] = await Isolate.run(
          () => _run(scene, fixtures, model, seed),
        );
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    final out = StringBuffer()
      ..writeln(
        '${'scene'.padRight(10)} solved  outline p50/p90  solved p50/p90/max  '
        'wrong  over  gaps  drops  fit p50/p95   lag p50/p95   work p50/p95',
      );
    final wrong = <String>[];
    for (var k = 0; k < chosen.length; k++) {
      final r = results[k]!;
      wrong.addAll([for (final w in r.wrong) '${chosen[k].name}/$w']);
      out.writeln(
        '${chosen[k].name.padRight(10)} '
        '${'${r.solved.length}/${r.shots}'.padRight(7)} '
        '${'${_pick(r.outline, .5)}/${_pick(r.outline, .9)}'.padRight(16)} '
        '${'${_pick(r.solved, .5)}/${_pick(r.solved, .9)}/${_pick(r.solved, 1)}'.padRight(19)} '
        '${'${r.wrong.length}'.padRight(6)} '
        '${'${r.over}'.padRight(5)} '
        '${'${r.missing.length}'.padRight(5)} '
        '${'${r.dropouts}'.padRight(6)} '
        '${'${_pick(r.fit, .5, 2)}/${_pick(r.fit, .95, 2)}'.padRight(13)} '
        '${'${_pick(r.lag, .5, 2)}/${_pick(r.lag, .95, 2)}'.padRight(13)} '
        '${_pick(r.work, .5)}/${_pick(r.work, .95)}'
        '${r.silent.isEmpty ? '' : '  unsolved ${r.silent.join(',')}'}',
      );
    }
    stdout.write(out);
    expect(wrong, isEmpty, reason: 'a wrong solution was shown');
  }, timeout: const Timeout(Duration(minutes: 20)));
}
