import 'package:material_ui/material_ui.dart';

void main() => runApp(const SudokuArApp());

class SudokuArApp extends StatelessWidget {
  const SudokuArApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'Sudoku AR',
      home: Scaffold(body: Center(child: Text('Sudoku AR'))),
    );
  }
}
