import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_ar/main.dart';

void main() {
  testWidgets('app builds', (tester) async {
    await tester.pumpWidget(const SudokuArApp());
    expect(find.byType(SudokuArApp), findsOneWidget);
  });
}
