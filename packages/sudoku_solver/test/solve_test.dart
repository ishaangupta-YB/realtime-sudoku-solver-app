import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:test/test.dart';

import 'support/puzzles.dart';

void expectSolved(Uint8List puzzle) {
  final before = Uint8List.fromList(puzzle);
  final result = solveSudoku(puzzle);
  expect(puzzle, before, reason: 'input must not change');
  expect(result.status, SolveStatus.solved);
  expect(result.solution, hasLength(81));
  expect(verifySolution(puzzle, result.solution!), isTrue);
}

void expectStatus(Uint8List puzzle, SolveStatus status) {
  final result = solveSudoku(puzzle);
  expect(result.status, status);
  expect(result.solution, isNull);
}

void main() {
  group('unique puzzles', () {
    uniquePuzzles.forEach((name, text) {
      test(name, () {
        final puzzle = parse(text);
        expect(referenceCount(puzzle), 1, reason: 'fixture must be unique');
        expectSolved(puzzle);
      });
    });

    test('known answer', () {
      final result = solveSudoku(parse(uniquePuzzles.values.first));
      expect(
        result.solution,
        parse(
          '483921657967345821251876493548132976729564138'
          '136798245372689514814253769695417382',
        ),
      );
    });

    test('a complete grid solves to itself', () {
      final grid = randomSolvedGrid(Random(1));
      final result = solveSudoku(grid);
      expect(result.status, SolveStatus.solved);
      expect(result.solution, grid);
      expect(identical(result.solution, grid), isFalse);
    });

    test('one empty cell', () {
      final grid = randomSolvedGrid(Random(2))..[40] = 0;
      expectSolved(grid);
    });

    test('results do not alias each other', () {
      final first = solveSudoku(parse(uniquePuzzles.values.first));
      final copy = Uint8List.fromList(first.solution!);
      solveSudoku(parse(uniquePuzzles.values.last));
      expect(first.solution, copy);
    });
  });

  group('invalid puzzles', () {
    final base = parse(uniquePuzzles.values.first);

    test('wrong length', () {
      expectStatus(Uint8List(0), SolveStatus.invalidPuzzle);
      expectStatus(Uint8List(80), SolveStatus.invalidPuzzle);
      expectStatus(Uint8List(82), SolveStatus.invalidPuzzle);
    });

    test('value out of range', () {
      for (final v in [10, 11, 16, 128, 255]) {
        expectStatus(
          Uint8List.fromList(base)..[0] = v,
          SolveStatus.invalidPuzzle,
        );
        expectStatus(Uint8List(81)..[80] = v, SolveStatus.invalidPuzzle);
      }
    });

    test('duplicate in a row', () {
      expectStatus(
        Uint8List(81)
          ..[0] = 5
          ..[8] = 5,
        SolveStatus.invalidPuzzle,
      );
    });

    test('duplicate in a column', () {
      expectStatus(
        Uint8List(81)
          ..[4] = 7
          ..[76] = 7,
        SolveStatus.invalidPuzzle,
      );
    });

    test('duplicate in a box', () {
      expectStatus(
        Uint8List(81)
          ..[60] = 9
          ..[80] = 9,
        SolveStatus.invalidPuzzle,
      );
    });

    test('every pair of clashing givens', () {
      for (var a = 0; a < 81; a++) {
        for (var b = a + 1; b < 81; b++) {
          final grid = Uint8List(81)
            ..[a] = 3
            ..[b] = 3;
          final clash = !referenceConsistent(grid);
          expect(
            solveSudoku(grid).status,
            clash ? SolveStatus.invalidPuzzle : SolveStatus.multipleSolutions,
            reason: '$a,$b',
          );
        }
      }
    });

    test('a complete grid with one wrong cell', () {
      final grid = randomSolvedGrid(Random(3));
      grid[0] = grid[0] % 9 + 1;
      expectStatus(grid, SolveStatus.invalidPuzzle);
    });
  });

  group('no solution', () {
    test('a cell with no candidate', () {
      // Row 0 holds 1..8 and the last cell's column holds 9.
      final grid = Uint8List(81);
      for (var c = 0; c < 8; c++) {
        grid[c] = c + 1;
      }
      grid[17 + 9] = 9;
      expect(referenceConsistent(grid), isTrue);
      expectStatus(grid, SolveStatus.noSolution);
    });

    test('a digit with no home in a box', () {
      // 1 is excluded from every cell of the top-left box.
      final grid = Uint8List(81)
        ..[0 * 9 + 3] = 1
        ..[1 * 9 + 6] = 1
        ..[3 * 9 + 0] = 1
        ..[6 * 9 + 1] = 1
        ..[2 * 9 + 2] = 2;
      expect(referenceConsistent(grid), isTrue);
      expectStatus(grid, SolveStatus.noSolution);
    });

    test('a unique puzzle with one extra wrong but consistent clue', () {
      var tried = 0;
      for (final text in uniquePuzzles.values) {
        final puzzle = parse(text);
        final solution = solveSudoku(puzzle).solution!;
        for (var cell = 0; cell < 81; cell++) {
          if (puzzle[cell] != 0) continue;
          for (var d = 1; d <= 9; d++) {
            if (d == solution[cell]) continue;
            final bad = Uint8List.fromList(puzzle)..[cell] = d;
            if (!referenceConsistent(bad)) continue;
            expectStatus(bad, SolveStatus.noSolution);
            tried++;
          }
        }
      }
      expect(tried, greaterThan(1000));
    });
  });

  group('multiple solutions', () {
    test('empty grid', () {
      expectStatus(Uint8List(81), SolveStatus.multipleSolutions);
    });

    test('a single given', () {
      expectStatus(Uint8List(81)..[40] = 5, SolveStatus.multipleSolutions);
    });

    test('exactly two solutions', () {
      // Clearing a rectangle whose corners hold a/b and b/a across two boxes
      // leaves two completions.
      final grid = randomSolvedGrid(Random(4));
      var found = false;
      search:
      for (var r1 = 0; r1 < 9; r1++) {
        for (var r2 = r1 + 1; r2 < 9; r2++) {
          for (var c1 = 0; c1 < 9; c1++) {
            for (var c2 = c1 + 1; c2 < 9; c2++) {
              final boxes = {
                for (final r in [r1, r2])
                  for (final c in [c1, c2]) (r ~/ 3) * 3 + c ~/ 3,
              };
              if (boxes.length != 2) continue;
              if (grid[r1 * 9 + c1] != grid[r2 * 9 + c2]) continue;
              if (grid[r1 * 9 + c2] != grid[r2 * 9 + c1]) continue;
              for (final r in [r1, r2]) {
                for (final c in [c1, c2]) {
                  grid[r * 9 + c] = 0;
                }
              }
              found = true;
              break search;
            }
          }
        }
      }
      expect(found, isTrue);
      expect(referenceCount(grid, limit: 10), 2);
      expectStatus(grid, SolveStatus.multipleSolutions);
    });

    test('removing any clue from a minimal puzzle', () {
      final random = Random(5);
      for (var n = 0; n < 5; n++) {
        final puzzle = randomMinimalPuzzle(
          random,
          (p) => referenceCount(p) == 1,
        );
        expectSolved(puzzle);
        for (var cell = 0; cell < 81; cell++) {
          if (puzzle[cell] == 0) continue;
          final fewer = Uint8List.fromList(puzzle)..[cell] = 0;
          expectStatus(fewer, SolveStatus.multipleSolutions);
        }
      }
    });
  });

  group('against the reference counter', () {
    test('random clue subsets of valid grids', () {
      final random = Random(6);
      final seen = <SolveStatus, int>{};
      for (var n = 0; n < 400; n++) {
        final grid = randomSolvedGrid(random);
        final keep = 20 + random.nextInt(25);
        final cells = [for (var i = 0; i < 81; i++) i]..shuffle(random);
        final puzzle = Uint8List(81);
        for (final cell in cells.take(keep)) {
          puzzle[cell] = grid[cell];
        }
        final expected = referenceCount(puzzle) == 1
            ? SolveStatus.solved
            : SolveStatus.multipleSolutions;
        final result = solveSudoku(puzzle);
        expect(result.status, expected);
        if (expected == SolveStatus.solved) {
          expect(result.solution, grid);
        }
        seen[expected] = (seen[expected] ?? 0) + 1;
      }
      expect(seen.keys, hasLength(2));
    });

    test('random noisy grids', () {
      // Mimics misread digits: mostly-correct clues with random errors.
      final random = Random(7);
      final seen = <SolveStatus, int>{};
      for (var n = 0; n < 1500; n++) {
        final grid = randomSolvedGrid(random);
        final puzzle = Uint8List(81);
        for (var cell = 0; cell < 81; cell++) {
          if (random.nextInt(100) < 40) puzzle[cell] = grid[cell];
        }
        for (var e = random.nextInt(3); e > 0; e--) {
          puzzle[random.nextInt(81)] = 1 + random.nextInt(9);
        }
        final SolveStatus expected;
        if (!referenceConsistent(puzzle)) {
          expected = SolveStatus.invalidPuzzle;
        } else {
          expected = switch (referenceCount(puzzle)) {
            0 => SolveStatus.noSolution,
            1 => SolveStatus.solved,
            _ => SolveStatus.multipleSolutions,
          };
        }
        final result = solveSudoku(puzzle);
        expect(result.status, expected);
        if (expected == SolveStatus.solved) {
          expect(verifySolution(puzzle, result.solution!), isTrue);
        }
        seen[expected] = (seen[expected] ?? 0) + 1;
      }
      expect(seen.keys, hasLength(4));
    });
  });

  test('works inside another isolate', () async {
    final text = uniquePuzzles['Inkala 2012']!;
    final ok = await Isolate.run(() {
      final puzzle = parse(text);
      final result = solveSudoku(puzzle);
      return result.status == SolveStatus.solved &&
          verifySolution(puzzle, result.solution!);
    });
    expect(ok, isTrue);
  });
}
