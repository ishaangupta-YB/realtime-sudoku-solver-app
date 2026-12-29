import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_ar/pipeline/sudoku_pipeline.dart';
import 'package:sudoku_ar/ui/solution_overlay.dart';
import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

const _quad = [
  Point2(333.16, 221.26),
  Point2(922.96, 162.5),
  Point2(989.91, 792.17),
  Point2(350.42, 821.13),
];

Uint8List _cells(String s) =>
    Uint8List.fromList([for (final c in s.codeUnits) c - 48]);

final _puzzle = _cells(
  '607009000580104003000003875000200006051000004000941300000012038005300120000800000',
);

ScanSnapshot _solved(List<Point2> corners) => ScanSnapshot(
  phase: ScanPhase.solved,
  corners: corners,
  givens: _puzzle,
  solution: solveSudoku(_puzzle).solution,
);

void main() {
  test('gridToFrame agrees with the OpenCV homography', () {
    final m = gridToFrame(_quad)!;
    final from = cv.VecPoint2f.fromList([
      cv.Point2f(0, 0),
      cv.Point2f(9, 0),
      cv.Point2f(9, 9),
      cv.Point2f(0, 9),
    ]);
    final to = cv.VecPoint2f.fromList([
      for (final p in _quad) cv.Point2f(p.x, p.y),
    ]);
    final h = cv.getPerspectiveTransform2f(from, to);
    final centres = cv.VecPoint2f.fromList([
      for (var c = 0; c < 81; c++) cv.Point2f(c % 9 + 0.5, c ~/ 9 + 0.5),
    ]);
    final expected = cv.perspectiveTransform(cv.Mat.fromVec(centres), h);
    for (var c = 0; c < 81; c++) {
      final want = expected.at<cv.Vec2f>(c, 0);
      final got = cellCentre(m, c);
      expect(got.dx, closeTo(want.val1, 0.01), reason: 'cell $c');
      expect(got.dy, closeTo(want.val2, 0.01), reason: 'cell $c');
    }
    final corners = [
      MatrixUtils.transformPoint(m, Offset.zero),
      MatrixUtils.transformPoint(m, const Offset(9, 0)),
      MatrixUtils.transformPoint(m, const Offset(9, 9)),
      MatrixUtils.transformPoint(m, const Offset(0, 9)),
    ];
    for (var i = 0; i < 4; i++) {
      expect(corners[i].dx, closeTo(_quad[i].x, 1e-6));
      expect(corners[i].dy, closeTo(_quad[i].y, 1e-6));
    }
  });

  test('gridToFrame rejects corners no plane projects to', () {
    expect(
      gridToFrame(const [
        Point2(0, 0),
        Point2(10, 0),
        Point2(20, 0),
        Point2(30, 0),
      ]),
      isNull,
    );
    // Folded over: the far edge is behind the viewer.
    expect(
      gridToFrame(const [
        Point2(0, 0),
        Point2(100, 0),
        Point2(40, 10),
        Point2(60, 10),
      ]),
      isNull,
    );
  });

  Future<ValueNotifier<ScanSnapshot>> pump(
    WidgetTester tester,
    ScanSnapshot first,
  ) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final snapshot = ValueNotifier(first);
    addTearDown(snapshot.dispose);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ColoredBox(
          color: Colors.white,
          child: SolutionOverlay(snapshot: snapshot),
        ),
      ),
    );
    return snapshot;
  }

  /// Share of blue ink within [radius] of each cell centre, for the cells
  /// that should and should not have a digit.
  Future<(int, int, int, int)> inked(WidgetTester tester, Matrix4 m) async {
    final image = await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.descendant(
          of: find.byType(SolutionOverlay),
          matching: find.byType(RepaintBoundary),
        ),
      );
      final picture = await boundary.toImage();
      final bytes = await picture.toByteData();
      return (picture.width, bytes!);
    });
    final (width, bytes) = image!;
    var filledInk = 0, filled = 0, givenInk = 0, given = 0;
    for (var c = 0; c < 81; c++) {
      final centre = cellCentre(m, c);
      var ink = false;
      for (var dy = -12; dy <= 12 && !ink; dy++) {
        for (var dx = -12; dx <= 12 && !ink; dx++) {
          final i =
              ((centre.dy.round() + dy) * width + centre.dx.round() + dx) * 4;
          final r = bytes.getUint8(i), b = bytes.getUint8(i + 2);
          if (b > 200 && r < 120) ink = true;
        }
      }
      if (_puzzle[c] == 0) {
        filled++;
        if (ink) filledInk++;
      } else {
        given++;
        if (ink) givenInk++;
      }
    }
    return (filledInk, filled, givenInk, given);
  }

  testWidgets('digits are painted on the blank cells and only there', (
    tester,
  ) async {
    await pump(tester, _solved(_quad));
    await tester.pumpAndSettle();
    final (filledInk, filled, givenInk, _) = await inked(
      tester,
      gridToFrame(_quad)!,
    );
    expect(filledInk, filled);
    expect(givenInk, 0);
  });

  testWidgets('the digits move with the grid in the same frame', (
    tester,
  ) async {
    final snapshot = await pump(tester, _solved(_quad));
    await tester.pumpAndSettle();
    final moved = [for (final p in _quad) Point2(p.x - 150, p.y + 60)];
    snapshot.value = _solved(moved);
    await tester.pump();
    final (filledInk, filled, givenInk, _) = await inked(
      tester,
      gridToFrame(moved)!,
    );
    expect(filledInk, filled);
    expect(givenInk, 0);
  });

  testWidgets('nothing is painted as a digit unless the puzzle is solved', (
    tester,
  ) async {
    final snapshot = await pump(tester, _solved(_quad));
    await tester.pumpAndSettle();
    for (final s in [
      const ScanSnapshot(phase: ScanPhase.reading, corners: _quad, looks: 3),
      const ScanSnapshot.searching(),
    ]) {
      snapshot.value = s;
      await tester.pump();
      final (filledInk, _, givenInk, _) = await inked(
        tester,
        gridToFrame(_quad)!,
      );
      expect(filledInk, 0);
      expect(givenInk, 0);
    }
  });

  testWidgets('the viewfinder shows only while no grid is in view', (
    tester,
  ) async {
    final snapshot = ValueNotifier(const ScanSnapshot.searching());
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 300,
          child: Viewfinder(snapshot: snapshot),
        ),
      ),
    );
    double opacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byKey(const ValueKey('viewfinder')),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    expect(opacity(), 1);
    expect(tester.hasRunningAnimations, isTrue);

    snapshot.value = const ScanSnapshot(
      phase: ScanPhase.reading,
      corners: _quad,
    );
    await tester.pumpAndSettle();
    expect(opacity(), 0);
    // Nothing is left animating behind the solution.
    expect(tester.hasRunningAnimations, isFalse);

    snapshot.value = const ScanSnapshot.searching();
    await tester.pump();
    expect(opacity(), 1);
    expect(tester.hasRunningAnimations, isTrue);
  });
}
