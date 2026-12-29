import 'dart:typed_data';

import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:test/test.dart';

import 'support/puzzles.dart';

const _solved =
    '483921657967345821251876493548132976729564138'
    '136798245372689514814253769695417382';
const _puzzle =
    '003020600900305001001806400008102900700000008'
    '006708200002609500800203009005010300';

void main() {
  final solved = parse(_solved);
  final puzzle = parse(_puzzle);

  test('accepts a correct solution', () {
    expect(verifySolution(puzzle, solved), isTrue);
    expect(verifySolution(Uint8List(81), solved), isTrue);
    expect(verifySolution(solved, solved), isTrue);
  });

  test('rejects wrong lengths', () {
    expect(verifySolution(puzzle, Uint8List(0)), isFalse);
    expect(verifySolution(puzzle, solved.sublist(0, 80)), isFalse);
    expect(verifySolution(puzzle.sublist(0, 80), solved), isFalse);
    expect(verifySolution(puzzle, Uint8List.fromList([...solved, 1])), isFalse);
  });

  test('rejects every single-cell corruption', () {
    for (var cell = 0; cell < 81; cell++) {
      for (var value = 0; value <= 10; value++) {
        if (value == solved[cell]) continue;
        final bad = Uint8List.fromList(solved)..[cell] = value;
        expect(verifySolution(puzzle, bad), isFalse, reason: '$cell=$value');
      }
    }
    expect(
      verifySolution(puzzle, Uint8List.fromList(solved)..[0] = 255),
      isFalse,
    );
  });

  test('rejects an incomplete grid', () {
    expect(verifySolution(puzzle, puzzle), isFalse);
    expect(verifySolution(puzzle, Uint8List(81)), isFalse);
  });

  test('rejects a valid grid that drops a given', () {
    // Swapping digits 1 and 2 everywhere keeps the grid valid.
    final relabelled = Uint8List.fromList([
      for (final v in solved) v == 1 ? 2 : (v == 2 ? 1 : v),
    ]);
    expect(verifySolution(Uint8List(81), relabelled), isTrue);
    expect(verifySolution(puzzle, relabelled), isFalse);
  });

  test('rejects grids valid in two of the three unit kinds', () {
    // Rows and columns are latin, boxes are not.
    final latin = Uint8List.fromList([
      for (var r = 0; r < 9; r++)
        for (var c = 0; c < 9; c++) (r + c) % 9 + 1,
    ]);
    expect(verifySolution(Uint8List(81), latin), isFalse);

    // Rows and boxes hold, columns do not: swap two cells in one row of a
    // box.
    final rowsOnly = Uint8List.fromList(solved);
    final t = rowsOnly[0];
    rowsOnly[0] = rowsOnly[1];
    rowsOnly[1] = t;
    expect(verifySolution(Uint8List(81), rowsOnly), isFalse);

    // Columns and boxes hold, rows do not.
    final colsOnly = Uint8List.fromList(solved);
    final s = colsOnly[0];
    colsOnly[0] = colsOnly[9];
    colsOnly[9] = s;
    expect(verifySolution(Uint8List(81), colsOnly), isFalse);
  });

  test('rejects a puzzle with an out-of-range given', () {
    expect(
      verifySolution(Uint8List.fromList(puzzle)..[0] = 10, solved),
      isFalse,
    );
  });

  test('does not modify its arguments', () {
    final p = Uint8List.fromList(puzzle);
    final s = Uint8List.fromList(solved);
    verifySolution(p, s);
    expect(p, puzzle);
    expect(s, solved);
  });
}
