import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/src/digits/opencv_digit_recognizer.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import 'fixtures.dart';

void main() {
  late DigitRecognizer recognizer;

  setUpAll(() => recognizer = DigitRecognizer(loadModel()));
  tearDownAll(() => recognizer.dispose());

  final fixtures = loadFixtures();
  final printed = fixtures.where((f) => f.kind == 'printed').toList();
  final handwritten = fixtures.where((f) => f.kind == 'handwritten').toList();

  /// Wrong cells over all of [grids], and the cell count.
  (int, int) errors(List<GridFixture> grids) {
    var wrong = 0;
    for (final grid in grids) {
      final readings = recognizer.recognize(grid.warped);
      for (var cell = 0; cell < 81; cell++) {
        if (readings[cell].digit != grid.digits[cell]) wrong++;
      }
    }
    return (wrong, grids.length * 81);
  }

  test('returns 81 readings with digits 0..9 and confidence 0..1', () {
    for (final grid in fixtures) {
      final readings = recognizer.recognize(grid.warped);
      expect(readings, hasLength(81));
      for (final reading in readings) {
        expect(reading.digit, inInclusiveRange(0, 9));
        expect(reading.confidence, inInclusiveRange(0, 1));
      }
    }
  });

  test('reads printed grids in fonts it was not trained on', () {
    final (wrong, cells) = errors(printed);
    printOnFailure('$wrong of $cells cells wrong');
    expect(wrong, lessThanOrEqualTo(printedBudget));
  });

  test('reads grids filled in by hand', () {
    final (wrong, cells) = errors(handwritten);
    printOnFailure('$wrong of $cells cells wrong');
    expect(wrong, lessThanOrEqualTo(handwrittenBudget));
  });

  test('turned() turns a grid counter-clockwise', () {
    final grid = List<int>.generate(81, (i) => i);
    expect(turned(grid, 1).first, 8);
    expect(turned(grid, 1)[72], 0);
    expect(turned(grid, 2).first, 80);
    expect(turned(grid, 4), grid);
  });

  test('reads a page lying sideways or upside down', () {
    final recognizer = OpenCvDigitRecognizer(loadModel());
    var wrong = 0;
    for (final fixture in fixtures.where((f) => f.kind == 'printed')) {
      var image = cv.Mat.fromList(450, 450, cv.MatType.CV_8UC1, fixture.warped);
      for (var turns = 1; turns <= 3; turns++) {
        final next = cv.rotate(image, cv.ROTATE_90_CLOCKWISE);
        image.dispose();
        image = next;
        final readings = recognizer.recognize(Uint8List.fromList(image.data));
        expect(recognizer.quarterTurns, turns, reason: fixture.name);
        final upright = turned(readings, turns);
        for (var cell = 0; cell < 81; cell++) {
          if (upright[cell].digit != fixture.digits[cell]) wrong++;
        }
      }
      image.dispose();
    }
    recognizer.dispose();
    printOnFailure('$wrong of ${12 * 3 * 81} turned cells wrong');
    expect(wrong, lessThanOrEqualTo(3 * printedBudget));
  });

  test('is confident about the cells it gets right', () {
    var correct = 0;
    var confident = 0;
    for (final grid in printed) {
      final readings = recognizer.recognize(grid.warped);
      for (var cell = 0; cell < 81; cell++) {
        if (readings[cell].digit != grid.digits[cell]) continue;
        correct++;
        if (readings[cell].confidence >= 0.9) confident++;
      }
    }
    expect(confident / correct, greaterThan(0.98));
  });

  test('gives the same readings for the same grid', () {
    final warped = printed.first.warped;
    final first = recognizer.recognize(warped);
    final second = recognizer.recognize(warped);
    for (var cell = 0; cell < 81; cell++) {
      expect(second[cell].digit, first[cell].digit);
      expect(second[cell].confidence, first[cell].confidence);
    }
  });

  test('reads a blank page as 81 empty cells', () {
    final blank = Uint8List(warpedSize * warpedSize)..fillRange(0, 202500, 210);
    final readings = recognizer.recognize(blank);
    expect(readings.map((r) => r.digit), everyElement(0));
    expect(readings.map((r) => r.confidence), everyElement(1));
  });

  test('rejects input that is not 450x450', () {
    expect(
      () => recognizer.recognize(Uint8List(449 * 450)),
      throwsArgumentError,
    );
  });

  test('rejects bytes that are not a model', () {
    expect(() => DigitRecognizer(Uint8List(16)), throwsA(anything));
  });

  test('recognises a grid fast enough for live video', () {
    final frames = [for (final grid in fixtures) grid.warped];
    for (final frame in frames) {
      recognizer.recognize(frame);
    }
    const rounds = 10;
    final watch = Stopwatch()..start();
    for (var round = 0; round < rounds; round++) {
      for (final frame in frames) {
        recognizer.recognize(frame);
      }
    }
    final ms = watch.elapsedMicroseconds / 1000 / (rounds * frames.length);
    // ignore: avoid_print
    printOnFailure('recognize: ${ms.toStringAsFixed(2)} ms per grid');
    // Loose bound for slow CI machines; the measured figure is in the handoff.
    expect(ms, lessThan(100));
  });
}

/// Wrong cells allowed over the 12 printed fixtures (972 cells).
const printedBudget = 2;

/// Wrong cells allowed over the 4 handwritten fixtures (324 cells).
const handwrittenBudget = 8;
