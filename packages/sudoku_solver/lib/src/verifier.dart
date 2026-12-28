import 'dart:typed_data';

/// Rule check by direct counting. Deliberately shares nothing with the
/// solver: no lookup tables, no bitmasks.
bool verify(Uint8List puzzle, Uint8List solution) {
  if (puzzle.length != 81 || solution.length != 81) return false;

  for (var i = 0; i < 81; i++) {
    final v = solution[i];
    if (v < 1 || v > 9) return false;
    final given = puzzle[i];
    if (given != 0 && given != v) return false;
  }

  for (var n = 0; n < 9; n++) {
    final row = List<bool>.filled(10, false);
    final column = List<bool>.filled(10, false);
    final box = List<bool>.filled(10, false);
    final boxTop = (n ~/ 3) * 3;
    final boxLeft = (n % 3) * 3;
    for (var k = 0; k < 9; k++) {
      final inRow = solution[n * 9 + k];
      final inColumn = solution[k * 9 + n];
      final inBox = solution[(boxTop + k ~/ 3) * 9 + boxLeft + k % 3];
      if (row[inRow] || column[inColumn] || box[inBox]) return false;
      row[inRow] = true;
      column[inColumn] = true;
      box[inBox] = true;
    }
  }
  return true;
}
