import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sudoku_ar/pipeline/sudoku_pipeline.dart';
import 'package:sudoku_ar/ui/scan_status.dart';
import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

const _quad = [Point2(10, 10), Point2(90, 10), Point2(90, 90), Point2(10, 90)];

final _puzzle = Uint8List.fromList([
  for (final c
      in '607009000580104003000003875000200006051000004'
              '000941300000012038005300120000800000'
          .codeUnits)
    c - 48,
]);

ScanSnapshot _reading([int looks = 0]) =>
    ScanSnapshot(phase: ScanPhase.reading, corners: _quad, looks: looks);

ScanSnapshot _solved() => ScanSnapshot(
  phase: ScanPhase.solved,
  corners: _quad,
  givens: _puzzle,
  solution: solveSudoku(_puzzle).solution,
);

void main() {
  group('ScanStatusNotifier', () {
    late ValueNotifier<ScanSnapshot> snapshot;
    late ValueNotifier<String?> error;
    late ScanStatusNotifier status;

    void start(WidgetTester tester) {
      snapshot = ValueNotifier(const ScanSnapshot.searching());
      error = ValueNotifier<String?>(null);
      status = ScanStatusNotifier(snapshot: snapshot, error: error);
      addTearDown(status.dispose);
    }

    testWidgets('follows the pipeline', (tester) async {
      start(tester);
      expect(status.value, ScanStatus.searching);
      snapshot.value = _reading();
      expect(status.value, ScanStatus.reading);
      snapshot.value = _solved();
      expect(status.value, ScanStatus.solved);
      snapshot.value = const ScanSnapshot.searching();
      expect(status.value, ScanStatus.searching);
      error.value = 'no model';
      expect(status.value, ScanStatus.unavailable);
    });

    testWidgets('a grid read for long without a solution is stuck', (
      tester,
    ) async {
      start(tester);
      snapshot.value = _reading();
      await tester.pump(const Duration(milliseconds: 3900));
      snapshot.value = _reading(12);
      expect(status.value, ScanStatus.reading);
      await tester.pump(const Duration(milliseconds: 200));
      expect(status.value, ScanStatus.stuck);
      // It stays stuck while the same grid is looked at.
      snapshot.value = _reading(12);
      expect(status.value, ScanStatus.stuck);
      // A solution clears it at once.
      snapshot.value = _solved();
      expect(status.value, ScanStatus.solved);
    });

    testWidgets('a short loss of the grid does not restart the count', (
      tester,
    ) async {
      start(tester);
      snapshot.value = _reading();
      await tester.pump(const Duration(seconds: 3));
      snapshot.value = const ScanSnapshot.searching();
      await tester.pump(const Duration(milliseconds: 500));
      snapshot.value = _reading();
      await tester.pump(const Duration(milliseconds: 600));
      expect(status.value, ScanStatus.stuck);

      // Stuck is kept through a missed frame, and dropped once the grid
      // has been gone for a second.
      snapshot.value = const ScanSnapshot.searching();
      expect(status.value, ScanStatus.stuck);
      await tester.pump(const Duration(milliseconds: 1100));
      expect(status.value, ScanStatus.searching);

      // The next grid gets the full time again.
      snapshot.value = _reading();
      await tester.pump(const Duration(milliseconds: 3900));
      expect(status.value, ScanStatus.reading);
    });

    testWidgets('a solved puzzle that is put away is not stuck later', (
      tester,
    ) async {
      start(tester);
      snapshot.value = _reading();
      await tester.pump(const Duration(seconds: 3));
      snapshot.value = _solved();
      await tester.pump(const Duration(seconds: 5));
      expect(status.value, ScanStatus.solved);
      snapshot.value = _reading();
      await tester.pump(const Duration(seconds: 2));
      expect(status.value, ScanStatus.reading);
    });
  });

  group('ScanBanner', () {
    Future<
      (ValueNotifier<ScanSnapshot>, ValueNotifier<String?>, ScanStatusNotifier)
    >
    pump(WidgetTester tester, {double width = 400}) async {
      final snapshot = ValueNotifier(const ScanSnapshot.searching());
      final error = ValueNotifier<String?>(null);
      final status = ScanStatusNotifier(snapshot: snapshot, error: error);
      addTearDown(status.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: width,
              child: ScanBanner(
                status: status,
                snapshot: snapshot,
                error: error,
              ),
            ),
          ),
        ),
      );
      return (snapshot, error, status);
    }

    String text(WidgetTester tester, String key) =>
        tester.widget<Text>(find.byKey(ValueKey(key)).last).data!;

    testWidgets('names each state and says what to do', (tester) async {
      final (snapshot, error, _) = await pump(tester);
      expect(text(tester, 'scan-status'), 'Looking for a sudoku');
      expect(text(tester, 'scan-hint'), 'Fit the whole grid in view');
      expect(find.byKey(const ValueKey('scan-progress')), findsNothing);

      snapshot.value = _reading(3);
      await tester.pumpAndSettle();
      expect(text(tester, 'scan-status'), 'Reading the grid');
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byKey(const ValueKey('scan-progress')),
            )
            .value,
        closeTo(0.5, 1e-9),
      );

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(text(tester, 'scan-status'), 'Can’t solve this one yet');
      expect(text(tester, 'scan-hint'), contains('Move closer'));
      expect(find.byKey(const ValueKey('scan-progress')), findsNothing);

      snapshot.value = _solved();
      await tester.pumpAndSettle();
      expect(text(tester, 'scan-status'), 'Solved');
      final blanks = _puzzle.where((d) => d == 0).length;
      expect(text(tester, 'scan-hint'), '$blanks digits filled in');

      error.value = 'no model';
      await tester.pumpAndSettle();
      expect(text(tester, 'scan-status'), 'Scanner unavailable');
    });

    testWidgets('fits a narrow stage', (tester) async {
      final (snapshot, _, _) = await pump(tester, width: 180);
      snapshot.value = _reading();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(text(tester, 'scan-status'), 'Can’t solve this one yet');
      expect(tester.takeException(), isNull);
    });

    testWidgets('is announced as one live region', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester);
      expect(
        find.bySemanticsLabel(
          'Looking for a sudoku. Fit the whole grid in view',
        ),
        findsOneWidget,
      );
      handle.dispose();
    });
  });

  testWidgets('the statistics show only while frames are analysed', (
    tester,
  ) async {
    final stats = ValueNotifier(const PipelineStats());
    await tester.pumpWidget(
      MaterialApp(
        home: Center(child: ScanStatsChip(stats: stats)),
      ),
    );
    String text() =>
        tester.widget<Text>(find.byKey(const ValueKey('scan-stats'))).data!;
    expect(text(), '');
    stats.value = const PipelineStats(
      processedPerSecond: 30,
      latencyMillis: 11.6,
    );
    await tester.pump();
    expect(text(), '30 scans/s  ·  12 ms');
  });
}
