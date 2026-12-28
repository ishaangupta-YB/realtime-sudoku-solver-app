// Accuracy on the project's benchmark: the 40 real photos in
// `fixtures/images/`, rectified by the real GridDetector. The model never
// trained on these photos.
import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_vision/src/digits/opencv_digit_recognizer.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../grid/support.dart';
import 'fixtures.dart' show loadModel, turned;

void main() {
  test('reads the benchmark photos', () {
    final detector = GridDetector();
    final recognizer = OpenCvDigitRecognizer(loadModel());
    final fixtures = loadFixtures();
    var detected = 0;
    var perfect = 0;
    var wrong = 0;
    var digitAsDigit = 0;
    var digitAsEmpty = 0;
    var emptyAsDigit = 0;
    var sureWrong = 0;
    final perFile = <String>[];
    for (final fixture in fixtures) {
      final detection = detector.detect(fixture.frame);
      if (detection == null) continue;
      detected++;
      final readings = recognizer.recognize(detection.warped);
      // The labels describe the upright puzzle; a photo may show it turned.
      final order = turned(
        List<int>.generate(81, (i) => i),
        recognizer.quarterTurns,
      );
      var wrongHere = 0;
      for (var cell = 0; cell < 81; cell++) {
        final reading = readings[order[cell]];
        final truth = fixture.cells[cell];
        if (reading.digit == truth) continue;
        wrongHere++;
        if (truth == 0) {
          emptyAsDigit++;
        } else if (reading.digit == 0) {
          digitAsEmpty++;
        } else {
          digitAsDigit++;
        }
        if (reading.confidence >= 0.9) sureWrong++;
      }
      wrong += wrongHere;
      if (wrongHere == 0) {
        perfect++;
      } else {
        perFile.add('${fixture.name}: $wrongHere');
      }
    }
    detector.dispose();
    recognizer.dispose();

    // ignore: avoid_print
    print(
      'real photos: ${fixtures.length} photos, $detected detected, '
      '$perfect with all 81 cells right, $wrong of ${detected * 81} cells '
      'wrong ($digitAsDigit digit as other digit, $digitAsEmpty digit as '
      'empty, $emptyAsDigit empty as digit), $sureWrong wrong with '
      'confidence >= 0.9\n${perFile.join(', ')}',
    );
    expect(fixtures, hasLength(40));
    expect(detected, greaterThanOrEqualTo(39));
    expect(wrong, lessThanOrEqualTo(wrongBudget));
    expect(perfect, greaterThanOrEqualTo(perfectFloor));
  });
}

/// Guards against regressions; the measured figures are in the handoff note.
const wrongBudget = 12;
const perfectFloor = 32;
