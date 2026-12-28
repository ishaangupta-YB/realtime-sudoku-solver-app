import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_ar/main.dart';

import 'support/fake_source.dart';

void main() {
  testWidgets('app builds', (tester) async {
    await tester.pumpWidget(
      SudokuArApp(library: FakeLibrary(), createPipeline: null),
    );
    await tester.pump();
    expect(find.text('Sudoku AR'), findsOneWidget);
  });
}
