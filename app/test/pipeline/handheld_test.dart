// The pipeline on pictures from a hand-held camera: solved within a few
// frames, drawn in the right place, and never wrong. The whole matrix is in
// `benchmark/handheld_benchmark.dart`; this is a sample of it.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_ar/pipeline/pipeline_worker.dart';
import 'package:sudoku_ar/pipeline/puzzle_tracker.dart';
import 'package:sudoku_ar/ui/solution_overlay.dart';
import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../support/fixtures.dart';
import '../support/handheld.dart';
import '../support/rendered_pages.dart';

Scene _scene(String name) => scenes.firstWhere((s) => s.name == name);

int _micros(int frame) => (frame / 30 * 1e6).round();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixtures = loadFixtures();
  final model = loadModel();
  late FrameProcessor processor;
  setUp(() => processor = FrameProcessor(model));
  tearDown(() => processor.dispose());

  /// Every digit shown is the solution's. Returns whether any was shown.
  bool check(ScanSnapshot s, Fixture page, String reason) {
    if (s.phase != ScanPhase.solved) {
      expect(s.displayedDigits, everyElement(0), reason: reason);
      return false;
    }
    final solution = solveSudoku(page.cells).solution!;
    final shown = s.displayedDigits;
    for (var c = 0; c < 81; c++) {
      if (shown[c] != 0) expect(shown[c], solution[c], reason: '$reason c$c');
    }
    return true;
  }

  double misfit(List<Point2> shown, List<Point2> truth) {
    final a = gridToFrame(shown)!, b = gridToFrame(truth)!;
    final cell = (cellCentre(b, 40) - cellCentre(b, 39)).distance;
    return [
      for (final c in const [0, 8, 40, 72, 80])
        (cellCentre(a, c) - cellCentre(b, c)).distance / cell,
    ].reduce(math.max);
  }

  for (final name in ['tremor', 'tilt 45', 'far', 'very far', 'shadow']) {
    test('$name: solved within 5 frames and stays on the page', () {
      for (final n in [1, 9, 15]) {
        final page = fixtures[n];
        final shot = HandheldShot(page, _scene(name), 50 + n);
        processor.reset();
        var solvedAt = -1;
        for (var i = 0; i < 20; i++) {
          final s = processor.process(shot.frame(i / 30), _micros(i));
          final reason = '${page.name} frame $i';
          if (!check(s, page, reason)) {
            expect(solvedAt, -1, reason: '$reason: the overlay blinked');
            continue;
          }
          if (solvedAt < 0) solvedAt = i;
          if (i < solvedAt + 3) continue; // The speed is not known yet.
          // Where the page is when the result reaches the screen.
          expect(
            misfit(s.cornersAt(_micros(i + 1))!, shot.corners((i + 1) / 30)),
            lessThan(0.35),
            reason: reason,
          );
        }
        expect(solvedAt, inInclusiveRange(0, 4), reason: page.name);
        shot.dispose();
      }
    });
  }

  test('another page in front of the camera replaces the first', () {
    final first = HandheldShot(fixtures[1], _scene('steady'), 1);
    final second = HandheldShot(fixtures[9], _scene('steady'), 1);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    for (var i = 0; i < 15; i++) {
      processor.process(first.frame(i / 30), _micros(i));
    }
    final solution = solveSudoku(fixtures[9].cells).solution!;
    var newAt = -1;
    for (var i = 15; i < 40; i++) {
      final s = processor.process(second.frame(i / 30), _micros(i));
      if (s.phase != ScanPhase.solved) continue;
      final shown = s.displayedDigits;
      final right = [
        for (var c = 0; c < 81; c++) shown[c] == 0 || shown[c] == solution[c],
      ].every((ok) => ok);
      if (right && newAt < 0) newAt = i - 15;
      if (newAt >= 0) expect(right, isTrue, reason: 'frame $i');
    }
    // A third of a second, most of it to be sure the first page is gone.
    expect(newAt, inInclusiveRange(0, 12));
  });

  test('sudokus on a screen, light and dark', () async {
    final scratch = Directory.systemTemp.createTempSync('pages');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final pages = await renderPages(scratch);
    for (var n = 0; n < pages.length; n += pagePuzzles.length) {
      for (final name in ['tremor', 'shadow']) {
        final shot = HandheldShot(pages[n], _scene(name), n);
        processor.reset();
        var solved = false;
        for (var i = 0; i < 10; i++) {
          final s = processor.process(shot.frame(i / 30), _micros(i));
          solved = check(s, pages[n], '${pages[n].name} $name frame $i');
        }
        expect(solved, isTrue, reason: '${pages[n].name} $name');
        shot.dispose();
      }
    }
  });

  test('no picture keeps the detector busy for long', () {
    // In these, sides fitted to text or a broken border come out nearly
    // parallel. The detector used to sample the image all the way to where
    // they meet, for minutes.
    final detector = GridDetector();
    addTearDown(detector.dispose);
    for (final (page, name, frame, crop) in const [
      ('wichtounet_image1005', 'arriving', 6, 200),
      ('wichtounet_image39', 'shadow', 4, 0),
      ('wichtounet_image176', 'dim', 2, 0),
    ]) {
      final n = fixtures.indexWhere((f) => f.name == page);
      final shot = HandheldShot(fixtures[n], _scene(name), 1000 + n);
      for (var i = 0; i <= frame; i += 2) {
        final f = shot.frame(i / 30);
        final watch = Stopwatch()..start();
        detector.detect(
          GrayFrame(
            luma: f.luma.sublist(crop * frameWidth),
            width: frameWidth,
            height: frameHeight - 2 * crop,
            rowStride: frameWidth,
          ),
        );
        expect(
          watch.elapsedMilliseconds,
          lessThan(400),
          reason: '$page $name frame $i',
        );
      }
      shot.dispose();
    }
  });
}
