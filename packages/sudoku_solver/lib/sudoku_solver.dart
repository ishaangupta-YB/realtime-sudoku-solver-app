/// Contract for the solver package. See docs/CONTRACTS.md.
library;

import 'dart:typed_data';

import 'src/solver.dart';
import 'src/verifier.dart';

enum SolveStatus {
  /// Exactly one solution exists; [SolveResult.solution] is set.
  solved,

  /// The givens break sudoku rules (duplicate in a row, column or box,
  /// a value outside 0..9, or a length other than 81).
  invalidPuzzle,

  /// The givens are consistent but no completion exists.
  noSolution,

  /// More than one completion exists, so the puzzle is treated as misread.
  multipleSolutions,
}

class SolveResult {
  const SolveResult(this.status, [this.solution]);

  final SolveStatus status;

  /// 81 values in 1..9, row-major. Non-null only when [status] is solved.
  final Uint8List? solution;
}

/// Solves a puzzle given as 81 row-major cells, 0 meaning empty.
///
/// Must be synchronous, allocation-light and safe to call from any isolate.
SolveResult solveSudoku(Uint8List cells) {
  final search = _search;
  switch (search.run(cells)) {
    case SearchOutcome.invalid:
      return const SolveResult(SolveStatus.invalidPuzzle);
    case SearchOutcome.none:
      return const SolveResult(SolveStatus.noSolution);
    case SearchOutcome.multiple:
      return const SolveResult(SolveStatus.multipleSolutions);
    case SearchOutcome.unique:
      return SolveResult(
        SolveStatus.solved,
        Uint8List.fromList(search.solution),
      );
  }
}

/// Scratch buffers, one set per isolate. Safe because solving is synchronous.
final Search _search = Search();

/// True when [solution] is a complete, rule-abiding grid that keeps every
/// non-zero cell of [puzzle]. Independent of the solving code path.
bool verifySolution(Uint8List puzzle, Uint8List solution) {
  return verify(puzzle, solution);
}
