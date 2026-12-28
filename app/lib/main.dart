import 'package:material_ui/material_ui.dart';

import 'ui/scanner_screen.dart';
import 'ui/source_library.dart';
import 'ui/theme.dart';

void main() => runApp(const SudokuArApp());

class SudokuArApp extends StatefulWidget {
  const SudokuArApp({
    super.key,
    this.library = const DeviceSourceLibrary(),
    this.initialSource = SourceKind.camera,
    this.initialThemeMode = ThemeMode.system,
    this.overlayBuilder,
    this.onSourceChanged,
  });

  final SourceLibrary library;
  final SourceKind initialSource;
  final ThemeMode initialThemeMode;

  /// See [ScannerScreen.overlayBuilder].
  final ScannerOverlayBuilder? overlayBuilder;

  /// See [ScannerScreen.onSourceChanged].
  final SourceChangedCallback? onSourceChanged;

  @override
  State<SudokuArApp> createState() => _SudokuArAppState();
}

class _SudokuArAppState extends State<SudokuArApp> {
  late ThemeMode _themeMode = widget.initialThemeMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sudoku AR',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: _themeMode,
      home: ScannerScreen(
        library: widget.library,
        initialSource: widget.initialSource,
        themeMode: _themeMode,
        onThemeModeChanged: (mode) => setState(() => _themeMode = mode),
        overlayBuilder: widget.overlayBuilder,
        onSourceChanged: widget.onSourceChanged,
      ),
    );
  }
}
