// Feeds real pictures through the real pipeline, in its background
// isolate, and checks every digit it would draw against the labels.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_ar/pipeline/sudoku_pipeline.dart';
import 'package:sudoku_ar/ui/solution_overlay.dart';
import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../support/fixtures.dart';

const _frameMicros = 33333;

/// The only fixtures the pipeline may fail to solve. It must still show
/// nothing wrong for them. Shrink this list when the model improves.
const _unsolved = {
  // Not found by the grid detector (handoff 1B).
  'wichtounet_image34',
  // Digits the looks cannot read surely (4 in image25, 1 in each of the
  // others; handoff 1C), and the puzzle has more than one solution
  // without them.
  'wichtounet_image25',
  'wichtounet_image35',
  'wichtounet_image39',
  'wichtounet_image73',
};

/// Photos that show the page turned: the number of counter-clockwise
/// quarter turns that bring it upright. The fixture's cells describe the
/// upright puzzle and its corners are in the order of the image, so the
/// puzzle's own top-left corner is this many places further on.
const _pageTurns = {'wichtounet_image1024': 1};

Uint8List _cells(String s) =>
    Uint8List.fromList([for (final c in s.codeUnits) c - 48]);

/// What the overlay must show for [puzzle]: the solution's digit on every
/// blank cell and nothing on a printed one.
Uint8List _expected(Uint8List puzzle) {
  final result = solveSudoku(puzzle);
  expect(result.status, SolveStatus.solved);
  return Uint8List.fromList([
    for (var i = 0; i < 81; i++) puzzle[i] == 0 ? result.solution![i] : 0,
  ]);
}

/// Largest distance, in cells, between where a digit is drawn and where
/// the labelled corners put the centre of its cell.
double _registrationError(List<Point2> shown, List<Point2> labelled) {
  final a = gridToFrame(shown)!, b = gridToFrame(labelled)!;
  final side = (cellCentre(b, 1) - cellCentre(b, 0)).distance;
  var worst = 0.0;
  for (var c = 0; c < 81; c++) {
    final d = (cellCentre(a, c) - cellCentre(b, c)).distance / side;
    if (d > worst) worst = d;
  }
  return worst;
}

void main() {
  late SudokuPipeline pipeline;

  setUp(() async {
    pipeline = SudokuPipeline(loadModel: () async => loadModel());
    await pipeline.ready;
  });

  tearDown(() => pipeline.dispose());

  test('fixture photos: every digit shown matches the labels', () async {
    final solved = <String>[], wrong = <String>[], silent = <String>[];
    for (final fixture in loadFixtures()) {
      final frame = fixture.load();
      final expected = _expected(fixture.cells);
      final turns = _pageTurns[fixture.name] ?? 0;
      final corners = [
        for (var i = 0; i < 4; i++) fixture.corners[(i + turns) & 3],
      ];
      pipeline.reset();
      var shown = false, bad = false, dropouts = 0;
      for (var i = 0; i < 45; i++) {
        final s = await pipeline.process(frame, timeMicros: i * _frameMicros);
        if (s.phase != ScanPhase.solved) {
          expect(s.displayedDigits, everyElement(0));
          if (shown) dropouts++;
          continue;
        }
        shown = true;
        expect(verifySolution(s.givens!, s.solution!), isTrue);
        if (!_same(s.displayedDigits, expected)) bad = true;
        expect(
          _registrationError(s.corners!, corners),
          lessThan(0.2),
          reason: '${fixture.name} frame $i',
        );
      }
      // Once shown on a still picture, the overlay never blinks.
      expect(dropouts, 0, reason: fixture.name);
      (bad
              ? wrong
              : shown
              ? solved
              : silent)
          .add(fixture.name);
    }
    stdout.writeln(
      'fixtures: ${solved.length} solved correctly, ${wrong.length} shown '
      'wrong, ${silent.length} not solved $silent',
    );
    expect(wrong, isEmpty);
    expect(_unsolved, containsAll(silent));
  }, timeout: const Timeout(Duration(minutes: 5)));

  final sample = jsonDecode(
    File('assets/samples/sudoku.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final samplePuzzle = _cells(sample['puzzle'] as String);

  test('sample image: solved, and drawn on the labelled grid', () async {
    final frame = loadGray('assets/samples/sudoku.jpg');
    final corners = [
      for (final c in (sample['image'] as Map)['corners'] as List)
        Point2(((c as List)[0] as num).toDouble(), (c[1] as num).toDouble()),
    ];
    late ScanSnapshot s;
    for (var i = 0; i < 10; i++) {
      s = await pipeline.process(frame, timeMicros: i * _frameMicros);
    }
    expect(s.phase, ScanPhase.solved);
    expect(s.displayedDigits, _expected(samplePuzzle));
    expect(s.solution, _cells(sample['solution'] as String));
    expect(_registrationError(s.corners!, corners), lessThan(0.1));
  });

  test('sample video: solved early, never wrong, never blinking', () async {
    final expected = _expected(samplePuzzle);
    final capture = cv.VideoCapture.fromFile('assets/samples/sudoku.mp4');
    addTearDown(capture.dispose);
    var frames = 0, solvedFrames = 0, firstSolved = -1, dropouts = 0;
    double worstJump = 0;
    List<Point2>? previous;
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
      final s = await pipeline.process(
        frame,
        timeMicros: frames * _frameMicros,
      );
      if (s.phase == ScanPhase.solved) {
        if (firstSolved < 0) firstSolved = frames;
        solvedFrames++;
        expect(verifySolution(s.givens!, s.solution!), isTrue);
        expect(s.displayedDigits, expected, reason: 'frame $frames');
        final corners = s.corners!;
        if (previous != null) {
          final side =
              (cellCentre(gridToFrame(corners)!, 1) -
                      cellCentre(gridToFrame(corners)!, 0))
                  .distance;
          for (var k = 0; k < 4; k++) {
            final jump =
                Offset(
                  corners[k].x - previous[k].x,
                  corners[k].y - previous[k].y,
                ).distance /
                side;
            if (jump > worstJump) worstJump = jump;
          }
        }
        previous = corners;
      } else {
        expect(s.displayedDigits, everyElement(0));
        if (firstSolved >= 0) dropouts++;
        previous = null;
      }
      frames++;
    }
    stdout.writeln(
      'video: $frames frames, first solved at $firstSolved, '
      '$solvedFrames solved, $dropouts dropouts, '
      'largest corner step ${worstJump.toStringAsFixed(3)} cells',
    );
    expect(frames, (sample['video'] as Map)['frames']);
    expect(firstSolved, inInclusiveRange(0, 15));
    expect(dropouts, 0);
    // The grid moves smoothly in the clip; a corner that leaps between
    // two frames would be the overlay losing registration.
    expect(worstJump, lessThan(0.5));
  }, timeout: const Timeout(Duration(minutes: 5)));
}

bool _same(Uint8List a, Uint8List b) {
  for (var i = 0; i < 81; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
