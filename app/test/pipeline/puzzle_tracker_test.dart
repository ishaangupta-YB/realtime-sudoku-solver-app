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
  Map<int, double> unsure = const {},
}) {
  final d = Uint8List.fromList(digits);
  misread.forEach((cell, value) => d[cell] = value);
  final confidences = Float32List(81)..fillRange(0, 81, 0.99);
  unsure.forEach((cell, value) => confidences[cell] = value);
  return FrameReading(corners: corners, digits: d, confidences: confidences);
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

  test('two looks without any doubt are enough, one is not', () {
    final t = PuzzleTracker();
    final first = t.update(_reading(a), 0);
    expect(first.phase, ScanPhase.reading);
    expect(first.displayedDigits, everyElement(0));
    expect(t.solveCalls, 0);
    _expectShowsSolutionOf(t.update(_reading(a), _frame), a);
  });

  test('looks with a doubt in them need the full vote', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 5; i++) {
      // One digit is not read surely, a different one every time.
      final cell = [0, 1, 4, 9, 12][i];
      final s = t.update(_reading(a, unsure: {cell: 0.7}), i * _frame);
      expect(s.phase, ScanPhase.reading, reason: 'look $i');
      expect(s.displayedDigits, everyElement(0));
    }
    expect(t.solveCalls, 0);
    _expectShowsSolutionOf(
      t.update(_reading(a, unsure: {14: 0.7}), 5 * _frame),
      a,
    );
  });

  test('blurred looks before two clear ones do not hold them up', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 3; i++) {
      t.update(_reading(a, misread: {0: 0, 1: 8, 4: 1}), i * _frame);
    }
    t.update(_reading(a), 3 * _frame);
    _expectShowsSolutionOf(t.update(_reading(a), 4 * _frame), a);
  });

  test('clear looks do not count while the page may be numbered wrong', () {
    final t = PuzzleTracker();
    final first = _reading(a);
    t.update(first, 0);
    for (var i = 1; i < 3; i++) {
      final s = t.update(
        FrameReading(
          corners: first.corners,
          digits: first.digits,
          confidences: first.confidences,
          quarterTurns: 2,
        ),
        i * _frame,
      );
      expect(s.phase, ScanPhase.reading, reason: 'look $i');
    }
  });

  test('a digit that some looks miss is still read', () {
    final t = PuzzleTracker();
    late ScanSnapshot s;
    for (var i = 0; i < 6; i++) {
      // Cell 0 is a printed 5 that every other look sees as empty.
      s = t.update(
        _reading(a, misread: i.isEven ? {0: 0} : const {}),
        i * _frame,
      );
    }
    _expectShowsSolutionOf(s, a);
    expect(s.givens![0], 5);
  });

  test('a cell held back at first is filled once it is seen to be blank', () {
    final t = PuzzleTracker();
    final solution = solveSudoku(a).solution!;
    late ScanSnapshot s;
    for (var i = 0; i < 6; i++) {
      // Cell 2 is blank; a shadow makes half of the looks see something.
      s = t.update(
        _reading(
          a,
          misread: {if (i.isEven) 2: 1 + i},
          unsure: {2: 0.5, 0: 0.7},
        ),
        i * _frame,
      );
    }
    expect(s.phase, ScanPhase.solved);
    expect(s.displayedDigits[2], 0);
    for (var i = 6; i < 24; i++) {
      s = t.update(_reading(a), i * _frame);
    }
    expect(s.displayedDigits[2], solution[2]);
  });

  test('a moving grid is predicted into the next frame', () {
    final t = PuzzleTracker();
    late ScanSnapshot s;
    for (var i = 0; i < 6; i++) {
      s = t.update(
        _reading(a, corners: _moved(12.0 * i, -6.0 * i)),
        i * _frame,
      );
    }
    final next = s.cornersAt(6 * _frame)!;
    final truth = _moved(72, -36);
    for (var k = 0; k < 4; k++) {
      expect(next[k].x, closeTo(truth[k].x, 0.5));
      expect(next[k].y, closeTo(truth[k].y, 0.5));
    }
    // Never for the past, and never far ahead.
    expect(s.cornersAt(0)![0].x, s.corners![0].x);
    expect(s.cornersAt(3000000)![0].x, lessThan(s.corners![0].x + 40));
  });

  test('a still grid is not predicted to move', () {
    final t = PuzzleTracker();
    late ScanSnapshot s;
    for (var i = 0; i < 8; i++) {
      s = t.update(
        _reading(a, corners: _moved(i.isEven ? 0.3 : -0.3, 0)),
        i * _frame,
      );
    }
    expect(s.cornersAt(8 * _frame)![0].x, closeTo(s.corners![0].x, 0.2));
  });

  test('a settled puzzle is followed without reading it', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      expect(t.settled(i * _frame), isFalse);
      t.update(_reading(a), i * _frame);
    }
    expect(t.settled(6 * _frame), isTrue);
    // The detector may number the corners differently on any frame.
    final c = _moved(10, 0);
    final s = t.track([c[1], c[2], c[3], c[0]], 6 * _frame);
    _expectShowsSolutionOf(s, a);
    expect(s.corners![0].x, closeTo(c[0].x, 0.01));
    expect(t.settled(40 * _frame), isFalse, reason: 'not confirmed lately');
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

  test('a cell the looks split on is left to the solver', () {
    // Cell 0 is read as its true 5 half the time and as 3 the other half.
    // Neither is used; the rest of the puzzle still has one solution.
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

  test('a digit the looks agree on without being sure is not used', () {
    // The same misread in every look, giving another puzzle that has
    // exactly one solution: only its low confidence gives it away.
    late int cell, value;
    search:
    for (cell = 0; cell < 81; cell++) {
      if (a[cell] == 0) continue;
      for (value = 1; value <= 9; value++) {
        if (value == a[cell]) continue;
        final other = Uint8List.fromList(a)..[cell] = value;
        if (solveSudoku(other).status == SolveStatus.solved) break search;
      }
    }
    expect(cell, lessThan(81), reason: 'no such misread for this puzzle');
    final right = solveSudoku(a).solution!;

    final sure = PuzzleTracker(), unsure = PuzzleTracker();
    for (var i = 0; i < 30; i++) {
      // Read surely, the wrong puzzle cannot be told from a right one.
      final fooled = sure.update(
        _reading(a, misread: {cell: value}),
        i * _frame,
      );
      if (i >= 5) {
        expect(fooled.phase, ScanPhase.solved);
        expect(fooled.solution, isNot(right));
      }
      final s = unsure.update(
        _reading(a, misread: {cell: value}, unsure: {cell: 0.6}),
        i * _frame,
      );
      if (s.phase == ScanPhase.solved) {
        expect(s.solution, right);
        expect(s.displayedDigits[cell], 0, reason: 'drawn over print');
      }
    }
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

  test('turning a reading renumbers corners and cells together', () {
    final upright = _reading(a);
    final sideways = upright.turned(3);
    expect(sideways.quarterTurns, 1);
    expect(sideways.corners.first, _square[3]);
    // The top row of the page runs down the frame's last column.
    for (var k = 0; k < 9; k++) {
      expect(sideways.digits[k * 9 + 8], a[k]);
    }
    final back = sideways.turned(1);
    expect(back.quarterTurns, 0);
    expect(back.digits, a);
    expect(back.corners, _square);
  });

  test('the first look puts the puzzle the way the recognizer sees it', () {
    final t = PuzzleTracker();
    // The page lies sideways in the frame.
    final sideways = _reading(a).turned(3);
    var s = t.update(sideways, 0);
    expect(s.corners, _square);
    // From then on the frames are read in the order of the page.
    expect(t.turnsFor(sideways.corners, _frame), 1);
    for (var i = 1; i < 6; i++) {
      s = t.update(_reading(a), i * _frame);
    }
    _expectShowsSolutionOf(s, a);
    expect(s.corners!.first.x, closeTo(_square.first.x, 1e-6));
    expect(s.corners!.first.y, closeTo(_square.first.y, 1e-6));
  });

  test('the order changes only when the recognizer insists', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    final sideways = _reading(a).turned(3);
    // One frame judged to be turned is a misread like any other.
    var s = t.update(sideways, 6 * _frame);
    expect(s.corners, sideways.corners);
    _expectShowsSolutionOf(t.update(_reading(a), 7 * _frame), a);
    // Three in a row, turned the same way: the page did turn.
    t.update(sideways, 8 * _frame);
    t.update(sideways, 9 * _frame);
    s = t.update(sideways, 10 * _frame);
    expect(s.corners, _square);
    _expectShowsSolutionOf(s, a);
  });

  group('orientation lock', () {
    FrameReading told(Uint8List digits) => FrameReading(
      corners: _square,
      digits: digits,
      confidences: Float32List(81)..fillRange(0, 81, 0.99),
      orientationChecked: false,
    );

    test('the recognizer is asked until it has agreed three times', () {
      final t = PuzzleTracker();
      expect(t.trustOrientation(0), isFalse);
      for (var i = 0; i < 3; i++) {
        expect(t.trustOrientation(i * _frame), isFalse, reason: 'frame $i');
        t.update(_reading(a), i * _frame);
      }
      expect(t.trustOrientation(3 * _frame), isTrue);
    });

    test('it is asked again every fifteenth frame', () {
      final t = PuzzleTracker();
      var asked = 0;
      for (var i = 0; i < 48; i++) {
        final trusted = t.trustOrientation(i * _frame);
        if (!trusted) asked++;
        t.update(trusted ? told(a) : _reading(a), i * _frame);
      }
      // Frames 0..2, then one in fifteen.
      expect(asked, 6);
    });

    test('a turn seen on a check is not trusted away', () {
      final t = PuzzleTracker();
      for (var i = 0; i < 4; i++) {
        t.update(_reading(a), i * _frame);
      }
      expect(t.trustOrientation(4 * _frame), isTrue);
      final sideways = FrameReading(
        corners: _square,
        digits: a,
        confidences: Float32List(81)..fillRange(0, 81, 0.99),
        quarterTurns: 1,
      );
      t.update(sideways, 4 * _frame);
      expect(t.trustOrientation(5 * _frame), isFalse);
    });

    test('losing the grid ends the lock', () {
      final t = PuzzleTracker();
      for (var i = 0; i < 4; i++) {
        t.update(_reading(a), i * _frame);
      }
      t.update(null, 4 * _frame);
      expect(t.trustOrientation(5 * _frame), isFalse);
    });

    test('a gap between frames ends the lock', () {
      final t = PuzzleTracker();
      for (var i = 0; i < 4; i++) {
        t.update(_reading(a), i * _frame);
      }
      expect(t.trustOrientation(3 * _frame + 200000), isFalse);
    });

    test('after a gap the lock needs agreeing looks again', () {
      final t = PuzzleTracker();
      for (var i = 0; i < 4; i++) {
        t.update(_reading(a), i * _frame);
      }
      final later = 3 * _frame + 200000;
      t.update(_reading(a), later);
      expect(t.trustOrientation(later + _frame), isFalse);
      t.update(_reading(a), later + _frame);
      t.update(_reading(a), later + 2 * _frame);
      expect(t.trustOrientation(later + 3 * _frame), isTrue);
    });

    test('frames that contradict the shown puzzle end the lock', () {
      final t = PuzzleTracker();
      for (var i = 0; i < 8; i++) {
        t.update(_reading(a), i * _frame);
      }
      expect(t.trustOrientation(8 * _frame), isTrue);
      t.update(told(b), 8 * _frame);
      expect(t.trustOrientation(9 * _frame), isFalse);
    });

    test('reset ends the lock', () {
      final t = PuzzleTracker();
      for (var i = 0; i < 4; i++) {
        t.update(_reading(a), i * _frame);
      }
      t.reset();
      expect(t.trustOrientation(4 * _frame), isFalse);
    });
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

  test('a faint entry is not drawn over either', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    // Seen in every look, read surely in none.
    final filled = Uint8List.fromList(a)..[2] = solveSudoku(a).solution![2];
    late ScanSnapshot s;
    for (var i = 6; i < 30; i++) {
      s = t.update(_reading(filled, unsure: {2: 0.6}), i * _frame);
      expect(s.phase, ScanPhase.solved);
    }
    _expectShowsSolutionOf(s, filled);
  });

  test('a wrong entry is not drawn over', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    final solution = solveSudoku(a).solution!;
    final wrong = Uint8List.fromList(a)..[2] = solution[2] % 9 + 1;
    expect(solveSudoku(wrong).status, isNot(SolveStatus.solved));
    // The writing hand hides the page until the earlier looks are too old
    // to vote, but not so long that the puzzle is forgotten.
    const gap = 2500000;
    late ScanSnapshot s;
    for (var i = 6; i < 30; i++) {
      s = t.update(_reading(wrong), gap + i * _frame);
    }
    expect(s.phase, ScanPhase.solved);
    final shown = s.displayedDigits;
    for (var i = 0; i < 81; i++) {
      expect(shown[i], wrong[i] == 0 ? solution[i] : 0, reason: 'cell $i');
    }
  });

  test('a faint entry beside a wrong one is not drawn over', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    final solution = solveSudoku(a).solution!;
    final wrong = Uint8List.fromList(a)
      ..[2] = solution[2] % 9 + 1
      ..[3] = solution[3];
    const gap = 2500000;
    late ScanSnapshot s;
    for (var i = 6; i < 30; i++) {
      s = t.update(_reading(wrong, unsure: {3: 0.6}), gap + i * _frame);
    }
    expect(s.phase, ScanPhase.solved);
    expect(s.displayedDigits[2], 0);
    expect(s.displayedDigits[3], 0);
  });

  test('a blank cell the looks split on keeps its answer', () {
    final t = PuzzleTracker();
    for (var i = 0; i < 6; i++) {
      t.update(_reading(a), i * _frame);
    }
    final solution = solveSudoku(a).solution!;
    // An entry elsewhere makes the page unsolvable; cell 3 is blank but
    // misread in a third of the looks.
    final wrong = Uint8List.fromList(a)..[2] = solution[2] % 9 + 1;
    const gap = 2500000;
    late ScanSnapshot s;
    for (var i = 6; i < 30; i++) {
      s = t.update(
        _reading(wrong, misread: i % 3 == 0 ? {3: 7} : const {}),
        gap + i * _frame,
      );
    }
    for (var i = 30; i < 60; i++) {
      s = t.update(_reading(wrong), gap + i * _frame);
    }
    expect(s.phase, ScanPhase.solved);
    expect(s.displayedDigits[2], 0);
    expect(s.displayedDigits[3], solution[3]);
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
