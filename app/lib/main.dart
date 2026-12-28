import 'package:material_ui/material_ui.dart';

import 'pipeline/sudoku_pipeline.dart';
import 'ui/scan_status.dart';
import 'ui/scanner_screen.dart';
import 'ui/solution_overlay.dart';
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
    this.createPipeline = SudokuPipeline.new,
  });

  final SourceLibrary library;
  final SourceKind initialSource;
  final ThemeMode initialThemeMode;

  /// See [ScannerScreen.overlayBuilder].
  final ScannerOverlayBuilder? overlayBuilder;

  /// See [ScannerScreen.onSourceChanged].
  final SourceChangedCallback? onSourceChanged;

  /// Makes the recognition pipeline, which drives the overlay unless
  /// [overlayBuilder] or [onSourceChanged] replaces it. Null for none.
  final SudokuPipeline Function()? createPipeline;

  @override
  State<SudokuArApp> createState() => _SudokuArAppState();
}

class _SudokuArAppState extends State<SudokuArApp> {
  late ThemeMode _themeMode = widget.initialThemeMode;
  SudokuPipeline? _pipeline;

  @override
  void initState() {
    super.initState();
    if (widget.overlayBuilder == null && widget.onSourceChanged == null) {
      _pipeline = widget.createPipeline?.call();
    }
  }

  @override
  void dispose() {
    _pipeline?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pipeline = _pipeline;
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
        overlayBuilder: pipeline == null
            ? widget.overlayBuilder
            : (context, source) => ScannerOverlay(pipeline: pipeline),
        hudBuilder: pipeline == null
            ? null
            : (context, source) => ScannerHud(pipeline: pipeline),
        onSourceChanged: pipeline == null
            ? widget.onSourceChanged
            : pipeline.attach,
      ),
    );
  }
}
