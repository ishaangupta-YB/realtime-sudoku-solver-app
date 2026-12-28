import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:test/test.dart';

void main() {
  test('contract types exist', () {
    expect(SolveStatus.values, hasLength(4));
  });
}
