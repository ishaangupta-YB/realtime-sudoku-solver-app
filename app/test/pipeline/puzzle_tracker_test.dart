import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_ar/pipeline/frame_analyzer.dart';
import 'package:sudoku_ar/pipeline/puzzle_tracker.dart';
import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

const _puzzleA =
    '530070000600195000098000060800060003400803001700020006060000280000419005000080079';
const _puzzleB =
    '607009000580104003000003875000200006051000004000941300000012038005300120000800000';
const _frame = 33000;

Uint8List _cells(String s) =>
    Uint8List.fromList([for (final c in s.codeUnits) c - 48]);

const _square = [
  Point2(100, 100),
  Point2(500, 100),
  Point2(500, 500),
  Point2(100, 500),
];

List<Point2> _moved(double dx, double dy) => [
  for (final p in _square) Point2(p.x + dx, p.y + dy),
];

FrameReading _reading(
  Uint8List digits, {
  List<Point2> corners = _square,
  Map<int, int> misread = const {},
}) {
  final d = Uint8List.fromList(digits);
  misread.forEach((cell, value) => d[cell] = value);
  return FrameReading(
    corners: corners,
    digits: d,
    confidences: Float32List(81)..fillRange(0, 81, 0.99),
  );
}

void _expectShowsSolutionOf(ScanSnapshot s, Uint8List puzzle) {
  expect(s.phase, ScanPhase.solved);
  final solution = solveSudoku(puzzle).solution!;
  expect(verifySolution(s.givens!, s.solution!), isTrue);
  final shown = s.displayedDigits;
  for (var i = 0; i < 81; i++) {
    expect(shown[i], puzzle[i] == 0 ? solution[i] : 0, reason: 'cell $i');
  }
}

void main() {
  final a = _cells(_puzzleA);
  final b = _cells(_puzzleB);

  test('shows nothing until enough looks agree', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 5; i++) {
      final s = t.update(_reading(a), i * _frame);
      expect(s.phase, ScanPhase.reading);
      expect(s.solution, isNull);
      expect(s.displayedDigits, everyElement(0));
    }
    expect(t.solveCalls, 0);
    _expectShowsSolutionOf(t.update(_reading(a), 5 * _frame), a);
  });

  test('a misread in single frames is outvoted', () {
    final t = PuzzleTracker();
    late ScanSnapshot s;
    for (var i = 0; i < 8; i++) {
      // Cell 0 is a printed 5; one look in four reads it as 6.
      s = t.update(
        _reading(a, misread: i % 4 == 1 ? {0: 6} : const {}),
        i * _frame,
      );
    }
    _expectShowsSolutionOf(s, a);
  });

  test('a cell the looks split on is settled by the solver or not at all', () {
    // Cell 0 is read as its true 5 half the time and as 3 the other half.
    // Only 5 gives a puzzle with a solution, so it is taken.
    final t = PuzzleTracker();
    late ScanSnapshot s;
    for (var i = 0; i < 8; i++) {
      s = t.update(
        _reading(a, misread: i.isEven ? {0: 3} : const {}),
        i * _frame,
      );
    }
    _expectShowsSolutionOf(s, a);
    expect(s.givens![0], 5);
  });

  test('a puzzle without a unique solution is never shown', () {
    final sparse = Uint8List(81)..setRange(0, 9, [1, 2, 3, 4, 5, 6, 7, 8, 9]);
    final few = PuzzleTracker(config: const TrackerConfig(minGivens: 5));
    final contradictory = Uint8List.fromList(a)..[1] = 5;
    final bad = PuzzleTracker();
    for (var i = 0; i < 30; i++) {
      expect(few.update(_reading(sparse), i * _frame).phase, ScanPhase.reading);
      expect(
        bad.update(_reading(contradictory), i * _frame).phase,
        ScanPhase.reading,
      );
    }
  });

  test('too many unstable cells are not guessed at', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 30; i++) {
      final noise = {
        for (var k = 0; k < 9; k++) k * 9 + (i + k) % 9: 1 + (i + k) % 9,
      };
      final s = t.update(
        _reading(a, misread: i.isEven ? noise : {}),
        i * _frame,
      );
      if (s.phase == ScanPhase.solved) _expectShowsSolutionOf(s, a);
    }
  });

  test('the overlay survives missed and misread frames', () {
    final t = PuzzleTracker();
    var time = 0;
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), time += _frame);
    }
    // Three frames with no grid found, then garbage in a few cells.
    for (var i = 0; i < 3; i++) {
      _expectShowsSolutionOf(t.update(null, time += _frame), a);
    }
    for (var i = 0; i < 5; i++) {
      final s = t.update(
        _reading(a, misread: {0: 9, 13: 2, 40: 7, 80: 1}),
        time += _frame,
      );
      _expectShowsSolutionOf(s, a);
    }
  });

  test('the overlay goes away when the grid stays out of view', () {
    final t = PuzzleTracker();
    var time = 0;
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), time += _frame);
    }
    ScanSnapshot? s;
    for (var i = 0; i < 12; i++) {
      s = t.update(null, time += _frame);
    }
    expect(s!.phase, ScanPhase.searching);
    expect(s.displayedDigits, everyElement(0));
    // Back in view within the memory span: shown again at once.
    _expectShowsSolutionOf(t.update(_reading(a), time += _frame), a);
  });

  test('a different puzzle replaces the old one, never mixed', () {
    final t = PuzzleTracker();
    var time = 0;
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), time += _frame);
    }
    var sawB = false;
    for (var i = 0; i < 12; i++) {
      final s = t.update(_reading(b), time += _frame);
      if (s.phase == ScanPhase.solved) {
        // Whatever is shown over the new grid is the new grid's solution.
        expect(i, greaterThanOrEqualTo(2));
        _expectShowsSolutionOf(s, b);
        sawB = true;
      }
    }
    expect(sawB, isTrue);
  });

  test('the overlay follows a moving grid exactly', () {
    final t = PuzzleTracker();
    var time = 0;
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), time += _frame);
    }
    for (var i = 1; i <= 10; i++) {
      final corners = _moved(12.0 * i, 7.0 * i);
      final s = t.update(_reading(a, corners: corners), time += _frame);
      _expectShowsSolutionOf(s, a);
      for (var k = 0; k < 4; k++) {
        expect(s.corners![k].x, closeTo(corners[k].x, 1e-9));
        expect(s.corners![k].y, closeTo(corners[k].y, 1e-9));
      }
    }
  });

  test('detector noise on a still grid is damped', () {
    final t = PuzzleTracker();
    var time = 0;
    var worst = 0.0;
    for (var i = 0; i < 40; i++) {
      final s = t.update(
        _reading(a, corners: _moved(i.isEven ? 0.4 : -0.4, 0)),
        time += _frame,
      );
      if (i > 10) {
        worst = [
          worst,
          (s.corners![0].x - 100).abs(),
        ].reduce((x, y) => x > y ? x : y);
      }
    }
    expect(worst, lessThan(0.25));
  });

  test('corner order is kept when the detector renumbers the corners', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    final renumbered = [_square[3], _square[0], _square[1], _square[2]];
    expect(t.turnsFor(renumbered, 6 * _frame), 1);
    expect(t.turnsFor(_square, 6 * _frame), 0);
  });

  test('a view read sideways goes back to the detector\'s corner order', () {
    final t = PuzzleTracker();
    final renumbered = [_square[3], _square[0], _square[1], _square[2]];
    expect(t.turnsFor(_square, 0), 0);
    t.update(_reading(a), 0);
    expect(t.turnsFor(renumbered, _frame), 1);
    for (var i = 1; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    expect(t.turnsFor(renumbered, 6 * _frame), 1);
    // The frames turn under the tracker: the old order reads the grid
    // sideways. One such frame may be a misread; two are not.
    final sideways = Uint8List.fromList([
      for (var r = 0; r < 9; r++)
        for (var c = 0; c < 9; c++) a[(8 - c) * 9 + r],
    ]);
    t.update(_reading(sideways), 6 * _frame);
    expect(t.turnsFor(renumbered, 7 * _frame), 1);
    t.update(_reading(sideways), 7 * _frame);
    expect(t.turnsFor(renumbered, 8 * _frame), 0);
    // Read upright again, the puzzle is back at once.
    _expectShowsSolutionOf(t.update(_reading(a), 8 * _frame), a);
  });

  test('an order that solves nothing for seconds is given up', () {
    final t = PuzzleTracker();
    final renumbered = [_square[3], _square[0], _square[1], _square[2]];
    final unreadable = Uint8List(81);
    expect(t.turnsFor(_square, 0), 0);
    t.update(_reading(unreadable), 0);
    var time = _frame;
    for (; time <= 3000000; time += _frame) {
      expect(t.turnsFor(renumbered, time), 1);
      t.update(_reading(unreadable), time);
    }
    expect(t.turnsFor(renumbered, time), 0);
    // The detector's order gets the same time to prove itself.
    expect(t.turnsFor(renumbered, time + _frame), 1);
  });

  test('cells filled in after the puzzle was solved are not drawn over', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    final solution = solveSudoku(a).solution!;
    final filled = Uint8List.fromList(a)
      ..[2] = solution[2]
      ..[3] = solution[3];
    late ScanSnapshot s;
    for (var i = 6; i < 30; i++) {
      s = t.update(_reading(filled), i * _frame);
      expect(s.phase, ScanPhase.solved);
    }
    _expectShowsSolutionOf(s, filled);
  });

  test('reset forgets everything', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    t.reset();
    expect(t.update(_reading(a), 7 * _frame).phase, ScanPhase.reading);
    expect(t.update(null, 8 * _frame).phase, ScanPhase.searching);
  });
}
