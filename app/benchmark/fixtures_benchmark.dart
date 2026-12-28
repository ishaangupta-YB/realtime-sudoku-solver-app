// Accuracy and timing benchmark over every committed fixture:
//
//   cd app && flutter test benchmark/fixtures_benchmark.dart
//
// Runs the grid detector, the digit recognizer (one look per photo) and the
// whole pipeline (detect, read, vote, solve, verify; 45 looks per photo)
// over `fixtures/images/`, then the pipeline over the sample video, and
// prints one report. Set BENCH_JSON to a path to also get it as JSON,
// BENCH_VERBOSE=1 to list every misread cell, and BENCH_ORIENTATION_LOCK=0
// to time the pipeline without the orientation hint.
//
// Timings are from the Dart VM in JIT mode with native OpenCV; they compare
// runs on one machine. The app's latency is measured by
// `tool/run_app_test.sh --profile`.
//
// The run fails if anything is shown wrong. It sets no other threshold:
// the regression tests do.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_ar/pipeline/frame_analyzer.dart';
import 'package:sudoku_ar/pipeline/pipeline_worker.dart';
import 'package:sudoku_ar/pipeline/puzzle_tracker.dart';
import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../test/support/fixtures.dart';

const _looks = 45;
const _frameMicros = 33333;

double _percentile(List<double> values, double p) {
  if (values.isEmpty) return double.nan;
  final sorted = [...values]..sort();
  return sorted[((sorted.length - 1) * p).round()];
}

/// Percentiles of [ms]; only the count when there is nothing to report,
/// since JSON has no NaN.
Map<String, Object> _timing(List<double> ms) => {
  'n': ms.length,
  if (ms.isNotEmpty) ...{
    'p50_ms': _round(_percentile(ms, 0.5)),
    'p95_ms': _round(_percentile(ms, 0.95)),
    'max_ms': _round(_percentile(ms, 1)),
  },
};

double _round(double v) => v.isNaN ? v : (v * 100).round() / 100;

String _ms(Map<String, Object> t) =>
    'p50 ${t['p50_ms']} ms, p95 ${t['p95_ms']} ms, max ${t['max_ms']} ms '
    '(n=${t['n']})';

double _ms1(void Function() body) {
  final watch = Stopwatch()..start();
  body();
  return watch.elapsedMicroseconds / 1000;
}

/// Largest corner distance as a fraction of the mean labelled side, taking
/// the best of the four ways to number the corners.
double _cornerError(List<Point2> found, List<Point2> truth) {
  var side = 0.0;
  for (var i = 0; i < 4; i++) {
    final a = truth[i], b = truth[(i + 1) & 3];
    side += math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2)) / 4;
  }
  var best = double.infinity;
  for (var shift = 0; shift < 4; shift++) {
    var worst = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = found[(i + shift) & 3], b = truth[i];
      worst = math.max(
        worst,
        math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2)),
      );
    }
    best = math.min(best, worst);
  }
  return best / side;
}

/// What the overlay must draw for [puzzle].
Uint8List _expected(Uint8List puzzle) {
  final result = solveSudoku(puzzle);
  if (result.status != SolveStatus.solved) {
    throw StateError('fixture labels are not a proper puzzle');
  }
  return Uint8List.fromList([
    for (var i = 0; i < 81; i++) puzzle[i] == 0 ? result.solution![i] : 0,
  ]);
}

bool _same(List<int> a, List<int> b) {
  for (var i = 0; i < 81; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void main() {
  test('benchmark', () {
    final verbose = Platform.environment['BENCH_VERBOSE'] == '1';
    final model = loadModel();
    final fixtures = loadFixtures();
    final frames = [for (final f in fixtures) f.load()];
    final report = <String, Object>{'fixtures': fixtures.length};
    final out = StringBuffer();

    // Detector and recognizer, one look per photo.
    final detector = GridDetector();
    final recognizer = DigitRecognizer(model);
    final missed = <String>[];
    final cornerErrors = <double>[];
    final detectMs = <double>[], searchMs = <double>[], hintedMs = <double>[];
    var cells = 0, wrong = 0, perfect = 0, sureWrong = 0, hintedWrong = 0;
    var digitAsDigit = 0, digitAsEmpty = 0, emptyAsDigit = 0;
    var digitCells = 0, digitCellsRight = 0, unsureRight = 0;
    final wrongPerPhoto = <String, int>{};
    final details = <String>[];
    // Warm-up, so the first photo is not charged for start-up.
    for (var i = 0; i < 3; i++) {
      final d = detector.detect(frames[i]);
      if (d != null) recognizer.recognize(d.warped);
    }
    for (var n = 0; n < fixtures.length; n++) {
      final fixture = fixtures[n];
      GridDetection? detection;
      detectMs.add(_ms1(() => detection = detector.detect(frames[n])));
      final found = detection;
      if (found == null) {
        missed.add(fixture.name);
        continue;
      }
      cornerErrors.add(_cornerError(found.corners, fixture.corners));
      late List<CellReading> readings;
      searchMs.add(_ms1(() => readings = recognizer.recognize(found.warped)));
      final turns = recognizer.quarterTurns;
      late List<CellReading> hinted;
      hintedMs.add(
        _ms1(
          () =>
              hinted = recognizer.recognize(found.warped, quarterTurns: turns),
        ),
      );
      // The labels describe the upright page.
      FrameReading upright(List<CellReading> r) => FrameReading(
        corners: found.corners,
        digits: Uint8List.fromList([for (final c in r) c.digit]),
        confidences: Float32List.fromList([for (final c in r) c.confidence]),
      ).turned(turns);
      final page = upright(readings), pageHinted = upright(hinted);
      var wrongHere = 0;
      for (var cell = 0; cell < 81; cell++) {
        final truth = fixture.cells[cell];
        final digit = page.digits[cell];
        final confidence = page.confidences[cell];
        if (pageHinted.digits[cell] != truth) hintedWrong++;
        if (truth != 0) digitCells++;
        if (digit == truth) {
          if (truth != 0) {
            digitCellsRight++;
            if (confidence < 0.9) unsureRight++;
          }
          continue;
        }
        wrongHere++;
        if (truth == 0) {
          emptyAsDigit++;
        } else if (digit == 0) {
          digitAsEmpty++;
        } else {
          digitAsDigit++;
        }
        if (confidence >= 0.9) sureWrong++;
        details.add(
          '${fixture.name} r${cell ~/ 9 + 1}c${cell % 9 + 1}: $truth read as '
          '$digit (${confidence.toStringAsFixed(2)})',
        );
      }
      cells += 81;
      wrong += wrongHere;
      if (wrongHere == 0) {
        perfect++;
      } else {
        wrongPerPhoto[fixture.name] = wrongHere;
      }
    }
    detector.dispose();
    recognizer.dispose();
    final detected = fixtures.length - missed.length;
    report['detector'] = {
      'detected': detected,
      'missed': missed,
      'corner_error_mean': _round(
        100 * cornerErrors.reduce((a, b) => a + b) / cornerErrors.length,
      ),
      'corner_error_max': _round(100 * cornerErrors.reduce(math.max)),
      'time': _timing(detectMs),
    };
    report['recognizer'] = {
      'cells': cells,
      'wrong_cells': wrong,
      'cell_accuracy': (cells - wrong) / cells,
      'grids_fully_right': perfect,
      'digit_as_other_digit': digitAsDigit,
      'digit_as_empty': digitAsEmpty,
      'empty_as_digit': emptyAsDigit,
      'wrong_with_confidence_0.9': sureWrong,
      'right_digits_below_0.9': unsureRight,
      'digit_cells': digitCells,
      'wrong_cells_with_orientation_given': hintedWrong,
      'wrong_per_photo': wrongPerPhoto,
      'time_search': _timing(searchMs),
      'time_orientation_given': _timing(hintedMs),
    };
    out
      ..writeln('== Sudoku benchmark: ${fixtures.length} fixture photos ==')
      ..writeln('Detector')
      ..writeln(
        '  detected            $detected/${fixtures.length}'
        '${missed.isEmpty ? '' : ' (missed: ${missed.join(', ')})'}',
      )
      ..writeln(
        '  corner error        mean '
        '${(report['detector'] as Map)['corner_error_mean']} %, max '
        '${(report['detector'] as Map)['corner_error_max']} % of the side',
      )
      ..writeln('  time per frame      ${_ms(_timing(detectMs))}')
      ..writeln('Recognizer (one look at each detected grid)')
      ..writeln(
        '  per-cell accuracy   ${cells - wrong}/$cells '
        '(${(100 * (cells - wrong) / cells).toStringAsFixed(3)} %), '
        '$wrong wrong',
      )
      ..writeln(
        '  wrong cells         $digitAsDigit digit as other digit, '
        '$digitAsEmpty digit as empty, $emptyAsDigit empty as digit',
      )
      ..writeln(
        '  confidence gate 0.9 $sureWrong wrong cells pass it; '
        '$unsureRight of $digitCellsRight right digits fail it',
      )
      ..writeln('  grids fully right   $perfect/$detected')
      ..writeln(
        '  photos with errors  '
        '${wrongPerPhoto.entries.map((e) => '${e.key}: ${e.value}').join(', ')}',
      )
      ..writeln('  time, 4 orientations ${_ms(_timing(searchMs))}')
      ..writeln(
        '  time, orientation given ${_ms(_timing(hintedMs))} '
        '($hintedWrong wrong cells)',
      );
    if (verbose) {
      for (final line in details) {
        out.writeln('    $line');
      }
    }

    // The whole pipeline, as the worker isolate runs it.
    // BENCH_ORIENTATION_LOCK=0 makes the recognizer search the four
    // orientations on every frame, as it did before the orientation hint.
    final lock = Platform.environment['BENCH_ORIENTATION_LOCK'] != '0';
    final processor = FrameProcessor(
      model,
      config: lock
          ? const TrackerConfig()
          : const TrackerConfig(orientationLockFrames: 1 << 30),
    );
    final solved = <String>[], shownWrong = <String>[], silent = <String>[];
    final frameMs = <double>[], lockedMs = <double>[], firstLook = <double>[];
    var unverified = 0;
    for (var n = 0; n < fixtures.length; n++) {
      final fixture = fixtures[n];
      final expected = _expected(fixture.cells);
      processor.reset();
      var shown = false, bad = false;
      for (var i = 0; i < _looks; i++) {
        final trusted = processor.tracker.trustOrientation(i * _frameMicros);
        late ScanSnapshot s;
        final ms = _ms1(
          () => s = processor.process(frames[n], i * _frameMicros),
        );
        frameMs.add(ms);
        if (trusted) lockedMs.add(ms);
        if (s.phase != ScanPhase.solved) {
          if (s.displayedDigits.any((d) => d != 0)) bad = true;
          continue;
        }
        if (!shown) firstLook.add(i + 1);
        shown = true;
        if (!verifySolution(s.givens!, s.solution!)) unverified++;
        if (!_same(s.displayedDigits, expected)) bad = true;
      }
      (bad
              ? shownWrong
              : shown
              ? solved
              : silent)
          .add(fixture.name);
    }
    report['pipeline'] = {
      'looks_per_photo': _looks,
      'solved_correctly': solved.length,
      'shown_wrong': shownWrong,
      'not_solved': silent,
      'unverified_solutions_shown': unverified,
      'looks_to_solution_p50': _percentile(firstLook, 0.5),
      'looks_to_solution_max': _percentile(firstLook, 1),
      'time_per_frame': _timing(frameMs),
      'time_per_frame_orientation_locked': _timing(lockedMs),
    };
    out
      ..writeln('Pipeline ($_looks looks at each photo)')
      ..writeln('  solved correctly    ${solved.length}/${fixtures.length}')
      ..writeln(
        '  shown wrong         ${shownWrong.length}'
        '${shownWrong.isEmpty ? '' : ' (${shownWrong.join(', ')})'}',
      )
      ..writeln(
        '  not solved          ${silent.length}'
        '${silent.isEmpty ? '' : ' (${silent.join(', ')})'}',
      )
      ..writeln(
        '  looks to solution   p50 ${_percentile(firstLook, 0.5).round()}, '
        'max ${_percentile(firstLook, 1).round()}',
      )
      ..writeln('  time per frame      ${_ms(_timing(frameMs))}');
    if (lockedMs.isNotEmpty) {
      out.writeln('  orientation locked  ${_ms(_timing(lockedMs))}');
    }

    // Sample video.
    final sample = jsonDecode(
      File('assets/samples/sudoku.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final videoExpected = _expected(
      Uint8List.fromList([
        for (final c in (sample['puzzle'] as String).codeUnits) c - 48,
      ]),
    );
    final capture = cv.VideoCapture.fromFile('assets/samples/sudoku.mp4');
    processor.reset();
    var videoFrames = 0, videoSolved = 0, videoWrong = 0, firstSolved = -1;
    final videoMs = <double>[];
    while (true) {
      final (ok, image) = capture.read();
      if (!ok || image.isEmpty) {
        image.dispose();
        break;
      }
      final gray = cv.cvtColor(image, cv.COLOR_BGR2GRAY);
      final frame = GrayFrame(
        luma: Uint8List.fromList(gray.data),
        width: gray.cols,
        height: gray.rows,
        rowStride: gray.cols,
      );
      gray.dispose();
      image.dispose();
      late ScanSnapshot s;
      videoMs.add(
        _ms1(() => s = processor.process(frame, videoFrames * _frameMicros)),
      );
      if (s.phase == ScanPhase.solved) {
        if (firstSolved < 0) firstSolved = videoFrames;
        if (_same(s.displayedDigits, videoExpected) &&
            verifySolution(s.givens!, s.solution!)) {
          videoSolved++;
        } else {
          videoWrong++;
        }
      } else if (s.displayedDigits.any((d) => d != 0)) {
        videoWrong++;
      }
      videoFrames++;
    }
    capture.dispose();
    processor.dispose();
    report['sample_video'] = {
      'frames': videoFrames,
      'solved_frames': videoSolved,
      'wrong_frames': videoWrong,
      'first_solved_frame': firstSolved,
      'time_per_frame': _timing(videoMs),
    };
    out
      ..writeln('Sample video ($videoFrames frames, 1280 x 720)')
      ..writeln(
        '  frames solved       $videoSolved, wrong $videoWrong, first '
        'solved at frame $firstSolved',
      )
      ..writeln('  time per frame      ${_ms(_timing(videoMs))}');

    stdout.write(out);
    final jsonPath = Platform.environment['BENCH_JSON'];
    if (jsonPath != null && jsonPath.isNotEmpty) {
      File(jsonPath).writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(report)}\n',
      );
    }

    expect(shownWrong, isEmpty, reason: 'a wrong solution was shown');
    expect(unverified, 0);
    expect(videoWrong, 0);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
