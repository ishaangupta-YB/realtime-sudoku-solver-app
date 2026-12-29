// Runs the real app, with its real sources, isolate and renderer, on the
// bundled samples and on the fixture photos, and measures it.
//
//   tool/run_app_test.sh            # see there for what it sets up
//
// Results and screenshots go to `sudoku_ar_run/` under the system
// temporary directory (inside the app's container on macOS), or under
// RUN_ROOT when that is defined.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sudoku_ar/main.dart';
import 'package:sudoku_ar/pipeline/sudoku_pipeline.dart';
import 'package:sudoku_ar/sources/preview_frame_source.dart';
import 'package:sudoku_ar/sources/still_image_frame_source.dart';
import 'package:sudoku_ar/ui/source_library.dart';
import 'package:sudoku_solver/sudoku_solver.dart';

/// Opens [imagePath] when asked for an image; everything else is real.
class _Library implements SourceLibrary {
  String? imagePath;

  @override
  Future<PreviewFrameSource?> open(SourceKind kind) async {
    final path = imagePath;
    if (kind == SourceKind.image && path != null) {
      return StillImageFrameSource.file(path);
    }
    return const DeviceSourceLibrary().open(kind);
  }
}

/// The puzzle in the bundled samples (`assets/samples/sudoku.json`).
const _samplePuzzle =
    '607009000580104003000003875000200006051000004000941300000012038005300120000800000';

/// Where fixtures are read and results written. The iOS simulator can use a
/// directory of the Mac it runs on.
const _givenRoot = String.fromEnvironment('RUN_ROOT');
final _root = _givenRoot.isEmpty ? Directory.systemTemp.path : _givenRoot;

final _out = Directory('$_root/sudoku_ar_run');

/// Fixtures always photographed: the page that lies sideways.
const _alwaysShot = {'wichtounet_image1024'};

final _fixtures = Directory('$_root/sudoku_ar_fixtures');

Uint8List _cells(String s) =>
    Uint8List.fromList([for (final c in s.codeUnits) c - 48]);

Uint8List _expected(Uint8List puzzle) {
  final solution = solveSudoku(puzzle).solution!;
  return Uint8List.fromList([
    for (var i = 0; i < 81; i++) puzzle[i] == 0 ? solution[i] : 0,
  ]);
}

Map<String, Object> _summary(List<int> micros) {
  final sorted = [...micros]..sort();
  double at(double q) => sorted[((sorted.length - 1) * q).round()] / 1000;
  return {
    'samples': sorted.length,
    'p50_ms': at(0.5),
    'p95_ms': at(0.95),
    'max_ms': at(1),
  };
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  late SudokuPipeline pipeline;
  final library = _Library();
  final results = <String, Object>{};

  Future<void> wait(WidgetTester tester, Duration time) =>
      tester.runAsync(() => Future<void>.delayed(time));

  Future<void> screenshot(WidgetTester tester, String name) async {
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('app-shot')),
    );
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    File('${_out.path}/$name.png').writeAsBytesSync(bytes!);
  }

  /// Chooses a source the way a user does.
  Future<void> choose(WidgetTester tester, SourceKind kind) async {
    if (kind == SourceKind.sampleImage) {
      await tester.tap(find.byKey(const ValueKey('samples')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Sample image'));
    } else {
      await tester.tap(find.text('Image'));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await wait(tester, const Duration(milliseconds: 100));
  }

  testWidgets('samples and fixture photos in the running app', (tester) async {
    _out.createSync(recursive: true);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('app-shot'),
        child: SudokuArApp(
          library: library,
          initialSource: SourceKind.sampleVideo,
          createPipeline: () =>
              pipeline = SudokuPipeline()..recordSamples = true,
        ),
      ),
    );
    final sampleExpected = _expected(_cells(_samplePuzzle));

    // Sample video: watch every result for ten seconds (the clip loops).
    var seen = 0, solvedSeen = 0, wrongSeen = 0;
    void watch() {
      final s = pipeline.snapshot.value;
      seen++;
      if (s.phase != ScanPhase.solved) return;
      solvedSeen++;
      if (!_same(s.displayedDigits, sampleExpected)) wrongSeen++;
    }

    pipeline.snapshot.addListener(watch);
    await wait(tester, const Duration(seconds: 2));
    pipeline.latencySamples.clear();
    pipeline.workSamples.clear();
    final processedBefore = pipeline.processedFrames;
    final droppedBefore = pipeline.droppedFrames;
    final clock = Stopwatch()..start();
    var uiFrames = 0;
    void count(Duration _) => uiFrames++;
    tester.binding.addPersistentFrameCallback(count);
    await wait(tester, const Duration(seconds: 10));
    final seconds = clock.elapsedMicroseconds / 1e6;
    final uiFramesMeasured = uiFrames;
    pipeline.snapshot.removeListener(watch);
    final processed = pipeline.processedFrames - processedBefore;
    final dropped = pipeline.droppedFrames - droppedBefore;
    results['sample_video'] = {
      'seconds': seconds,
      'frames_from_source_per_s': (processed + dropped) / seconds,
      'frames_processed_per_s': processed / seconds,
      'frames_dropped': dropped,
      'ui_frames_per_s': uiFramesMeasured / seconds,
      'latency': _summary(pipeline.latencySamples),
      'worker_time': _summary(pipeline.workSamples),
      'results_seen': seen,
      'results_solved': solvedSeen,
      'results_wrong': wrongSeen,
    };
    expect(wrongSeen, 0);
    expect(solvedSeen, greaterThan(seen ~/ 2));
    await screenshot(tester, 'sample_video');

    // Sample image.
    // Time from the first look at the picture to the solution.
    final imageClock = Stopwatch();
    int? solvedAt;
    void time() {
      final phase = pipeline.snapshot.value.phase;
      if (phase == ScanPhase.searching) {
        // The switch of source; what came before was the video.
        imageClock
          ..stop()
          ..reset();
        solvedAt = null;
        return;
      }
      if (!imageClock.isRunning) imageClock.start();
      if (phase == ScanPhase.solved) {
        solvedAt ??= imageClock.elapsedMicroseconds;
      }
    }

    pipeline.snapshot.addListener(time);
    await choose(tester, SourceKind.sampleImage);
    await wait(tester, const Duration(milliseconds: 200));
    for (var i = 0; i < 100 && solvedAt == null; i++) {
      await wait(tester, const Duration(milliseconds: 50));
    }
    pipeline.snapshot.removeListener(time);
    results['sample_image'] = {
      'solved': solvedAt != null,
      'seconds_from_first_look_to_solution': (solvedAt ?? -1) / 1e6,
    };
    expect(pipeline.snapshot.value.displayedDigits, sampleExpected);
    await wait(tester, const Duration(milliseconds: 400));
    await screenshot(tester, 'sample_image');

    // Fixture photos, when the runner script has copied them in.
    if (_fixtures.existsSync()) {
      final labels =
          _fixtures
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      final solved = <String>[], wrong = <String>[], silent = <String>[];
      for (final label in labels) {
        final base = label.path.substring(0, label.path.length - 5);
        final name = base.split('/').last;
        final json = jsonDecode(label.readAsStringSync()) as Map;
        final expected = _expected(
          Uint8List.fromList((json['cells'] as List).cast<int>()),
        );
        library.imagePath = '$base.jpg';
        await choose(tester, SourceKind.image);
        var shown = false, bad = false;
        final clock = Stopwatch()..start();
        // Four seconds of looks at 10 per second; keep checking after the
        // first solution in case it changes.
        while (clock.elapsed < const Duration(milliseconds: 4000)) {
          await wait(tester, const Duration(milliseconds: 50));
          final s = pipeline.snapshot.value;
          if (s.phase == ScanPhase.solved) {
            shown = true;
            if (!_same(s.displayedDigits, expected)) bad = true;
            if (clock.elapsed > const Duration(milliseconds: 1800)) break;
          }
        }
        (bad
                ? wrong
                : shown
                ? solved
                : silent)
            .add(name);
        if (labels.indexOf(label) % 8 == 0 ||
            !shown ||
            _alwaysShot.contains(name)) {
          await screenshot(tester, 'fixture_$name');
        }
      }
      results['fixtures'] = {
        'photos': labels.length,
        'solved_correctly': solved.length,
        'shown_wrong': wrong,
        'not_solved': silent,
      };
      expect(wrong, isEmpty);
    }

    final text = const JsonEncoder.withIndent('  ').convert(results);
    File('${_out.path}/results.json').writeAsStringSync(text);
    // ignore: avoid_print
    print('RESULTS $text');
    binding.reportData = results;
  }, timeout: const Timeout(Duration(minutes: 15)));
}

bool _same(Uint8List a, Uint8List b) {
  for (var i = 0; i < 81; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
