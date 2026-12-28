import 'dart:math';
import 'dart:typed_data';

/// Parses 81 characters; '.' and '0' are empty cells.
Uint8List parse(String text) {
  final s = text.replaceAll(RegExp(r'\s'), '');
  if (s.length != 81) throw ArgumentError('expected 81 cells, got ${s.length}');
  return Uint8List.fromList([
    for (final c in s.codeUnits) c == 0x2e ? 0 : c - 0x30,
  ]);
}

/// Well-known puzzles with exactly one solution.
const Map<String, String> uniquePuzzles = {
  'easy (Project Euler 96 grid 01)':
      '003020600900305001001806400008102900700000008'
      '006708200002609500800203009005010300',
  'Inkala 2012':
      '8..........36......7..9.2...5...7.......457..'
      '...1...3...1....68..85...1..9....4..',
  'AI Escargot':
      '1....7.9..3..2...8..96..5....53..9...1..8...2'
      '6....4...3......1..4......7..7...3..',
  'Golden Nugget':
      '.......39.....1..5..3.5.8....8.9...6.7...2...'
      '1..4.......9.8..5..2....6..4..7.....',
  'Platinum Blonde':
      '.......12........3..23..4....18....5.6..7.8..'
      '.....9.....85.....9...4.5..47...6...',
  'Norvig hard1':
      '4.....8.5.3..........7......2.....6.....8.4..'
      '....1.......6.3.7.5..2.....1.4......',
  '17 clues':
      '000000010400000000020000000000050407008000300'
      '001090000300400200050100000000806000',
  'built against brute force':
      '..............3.85..1.2.......5.7.....4...1..'
      '.9.......5......73..2.1........4...9',
};

/// Simple most-constrained-cell backtracking that counts solutions up to
/// [limit]. Used only to cross-check the real solver, so it is written for
/// clarity and shares no code with it.
int referenceCount(Uint8List puzzle, {int limit = 2}) {
  final grid = List<int>.of(puzzle);

  bool allowed(int cell, int digit) {
    final row = cell ~/ 9, col = cell % 9;
    final top = row - row % 3, left = col - col % 3;
    for (var k = 0; k < 9; k++) {
      if (grid[row * 9 + k] == digit) return false;
      if (grid[k * 9 + col] == digit) return false;
      if (grid[(top + k ~/ 3) * 9 + left + k % 3] == digit) return false;
    }
    return true;
  }

  var count = 0;
  void walk() {
    var best = -1;
    var bestOptions = const <int>[];
    for (var cell = 0; cell < 81; cell++) {
      if (grid[cell] != 0) continue;
      final options = [
        for (var d = 1; d <= 9; d++)
          if (allowed(cell, d)) d,
      ];
      if (options.isEmpty) return;
      if (best < 0 || options.length < bestOptions.length) {
        best = cell;
        bestOptions = options;
      }
    }
    if (best < 0) {
      count++;
      return;
    }
    for (final d in bestOptions) {
      grid[best] = d;
      walk();
      grid[best] = 0;
      if (count >= limit) return;
    }
  }

  walk();
  return count;
}

/// True when no two givens clash in a row, column or box.
bool referenceConsistent(Uint8List puzzle) {
  for (var a = 0; a < 81; a++) {
    if (puzzle[a] == 0) continue;
    for (var b = a + 1; b < 81; b++) {
      if (puzzle[a] != puzzle[b]) continue;
      final sameRow = a ~/ 9 == b ~/ 9;
      final sameCol = a % 9 == b % 9;
      final sameBox = a ~/ 27 == b ~/ 27 && (a % 9) ~/ 3 == (b % 9) ~/ 3;
      if (sameRow || sameCol || sameBox) return false;
    }
  }
  return true;
}

/// A random complete grid.
Uint8List randomSolvedGrid(Random random) {
  final grid = Uint8List(81);
  bool fill(int cell) {
    if (cell == 81) return true;
    final digits = [1, 2, 3, 4, 5, 6, 7, 8, 9]..shuffle(random);
    for (final d in digits) {
      grid[cell] = d;
      if (referenceConsistent(grid) && fill(cell + 1)) return true;
    }
    grid[cell] = 0;
    return false;
  }

  fill(0);
  return grid;
}

/// Removes clues from a random grid in random order for as long as
/// [isUnique] still holds, giving a puzzle where no further clue can go.
Uint8List randomMinimalPuzzle(
  Random random,
  bool Function(Uint8List puzzle) isUnique,
) {
  final puzzle = randomSolvedGrid(random);
  final order = [for (var i = 0; i < 81; i++) i]..shuffle(random);
  for (final cell in order) {
    final kept = puzzle[cell];
    puzzle[cell] = 0;
    if (!isUnique(puzzle)) puzzle[cell] = kept;
  }
  return puzzle;
}
