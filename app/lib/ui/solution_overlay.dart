import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../pipeline/sudoku_pipeline.dart';

/// The matrix that maps the 9 by 9 square of cells onto [corners], given
/// as top-left, top-right, bottom-right, bottom-left. Null when the
/// corners do not form a quadrilateral a plane could project to.
Matrix4? gridToFrame(List<Point2> corners) {
  final x0 = corners[0].x, y0 = corners[0].y;
  final x1 = corners[1].x, y1 = corners[1].y;
  final x2 = corners[2].x, y2 = corners[2].y;
  final x3 = corners[3].x, y3 = corners[3].y;
  final dx1 = x1 - x2, dy1 = y1 - y2;
  final dx2 = x3 - x2, dy2 = y3 - y2;
  final sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
  final det = dx1 * dy2 - dx2 * dy1;
  if (det.abs() < 1e-9) return null;
  final g = (sx * dy2 - dx2 * sy) / det;
  final h = (dx1 * sy - sx * dy1) / det;
  // Every point of the square must stay in front of the viewer.
  if (1 + g <= 1e-6 || 1 + h <= 1e-6 || 1 + g + h <= 1e-6) return null;
  final a = x1 - x0 + g * x1, b = x3 - x0 + h * x3;
  final d = y1 - y0 + g * y1, e = y3 - y0 + h * y3;
  const s = 1 / 9;
  return Matrix4(
    a * s,
    d * s,
    0,
    g * s, //
    b * s,
    e * s,
    0,
    h * s, //
    0,
    0,
    1,
    0, //
    x0,
    y0,
    0,
    1,
  );
}

/// Where the centre of [cell] (row-major, 0 to 80) lands in the frame.
Offset cellCentre(Matrix4 gridToFrame, int cell) {
  return MatrixUtils.transformPoint(
    gridToFrame,
    Offset(cell % 9 + 0.5, cell ~/ 9 + 0.5),
  );
}

/// Draws the verified solution on the grid. Laid out at the frame size, so
/// frame pixels are its own coordinates.
class SolutionOverlay extends StatefulWidget {
  const SolutionOverlay({super.key, required this.snapshot});

  final ValueListenable<ScanSnapshot> snapshot;

  @override
  State<SolutionOverlay> createState() => _SolutionOverlayState();
}

class _SolutionOverlayState extends State<SolutionOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  @override
  void initState() {
    super.initState();
    widget.snapshot.addListener(_onSnapshot);
    _onSnapshot();
  }

  @override
  void didUpdateWidget(SolutionOverlay old) {
    super.didUpdateWidget(old);
    if (old.snapshot != widget.snapshot) {
      old.snapshot.removeListener(_onSnapshot);
      widget.snapshot.addListener(_onSnapshot);
      _onSnapshot();
    }
  }

  void _onSnapshot() {
    final solved = widget.snapshot.value.phase == ScanPhase.solved;
    if (solved) {
      if (_reveal.status != AnimationStatus.completed) _reveal.forward();
    } else {
      // Digits never linger once they are no longer vouched for.
      _reveal.value = 0;
    }
  }

  @override
  void dispose() {
    widget.snapshot.removeListener(_onSnapshot);
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          key: const ValueKey('solution-overlay'),
          painter: SolutionPainter(
            snapshot: widget.snapshot,
            reveal: _reveal,
            digitColor: const Color(0xFF1746FF),
            frameColor: scheme.primary,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class SolutionPainter extends CustomPainter {
  SolutionPainter({
    required this.snapshot,
    required this.reveal,
    required this.digitColor,
    required this.frameColor,
  }) : super(repaint: Listenable.merge([snapshot, reveal]));

  final ValueListenable<ScanSnapshot> snapshot;
  final Animation<double> reveal;
  final Color digitColor;
  final Color frameColor;

  static final Map<int, TextPainter> _glyphs = {};
  static Color? _glyphColor;

  TextPainter _glyph(int digit) {
    if (_glyphColor != digitColor) {
      for (final g in _glyphs.values) {
        g.dispose();
      }
      _glyphs.clear();
      _glyphColor = digitColor;
    }
    return _glyphs.putIfAbsent(digit, () {
      // Laid out large and scaled down, so the text is not snapped to
      // whole pixels of the tiny cell-sized coordinate system.
      return TextPainter(
        text: TextSpan(
          text: '$digit',
          style: TextStyle(
            fontSize: 100,
            height: 1,
            fontWeight: FontWeight.w600,
            color: digitColor,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = snapshot.value;
    final corners = s.corners;
    if (corners == null) return;
    final matrix = gridToFrame(corners);
    if (matrix == null) return;

    canvas.save();
    canvas.transform(matrix.storage);
    final solved = s.phase == ScanPhase.solved;
    final t = solved ? Curves.easeOut.transform(reveal.value) : 0.0;

    const board = Rect.fromLTWH(0, 0, 9, 9);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.09
      ..strokeJoin = StrokeJoin.round
      ..color = solved
          ? const Color(0xFF00C853).withValues(alpha: 0.55 + 0.4 * t)
          : frameColor.withValues(alpha: 0.85);
    canvas.drawRect(board, outline);

    if (solved) {
      final digits = s.displayedDigits;
      for (var cell = 0; cell < 81; cell++) {
        final digit = digits[cell];
        if (digit == 0) continue;
        final glyph = _glyph(digit);
        const scale = 0.72 / 100;
        canvas.save();
        canvas.translate(cell % 9 + 0.5, cell ~/ 9 + 0.5);
        canvas.scale(scale * (0.8 + 0.2 * t));
        if (t < 1) {
          canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, t));
        }
        glyph.paint(canvas, Offset(-glyph.width / 2, -glyph.height / 2));
        if (t < 1) canvas.restore();
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(SolutionPainter old) =>
      old.snapshot != snapshot ||
      old.reveal != reveal ||
      old.digitColor != digitColor ||
      old.frameColor != frameColor;
}

/// A line under the grid saying what the scanner is doing.
class ScanStatusPill extends StatelessWidget {
  const ScanStatusPill({
    super.key,
    required this.snapshot,
    required this.stats,
    required this.error,
  });

  final ValueListenable<ScanSnapshot> snapshot;
  final ValueListenable<PipelineStats> stats;
  final ValueListenable<String?> error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([snapshot, stats, error]),
      builder: (context, _) {
        final s = snapshot.value;
        final failure = error.value;
        final (icon, color, text) = failure != null
            ? (Icons.error_outline, scheme.error, 'Scanner unavailable')
            : switch (s.phase) {
                ScanPhase.searching => (
                  Icons.center_focus_weak,
                  scheme.outline,
                  'Show a sudoku',
                ),
                ScanPhase.reading => (
                  Icons.document_scanner_outlined,
                  Colors.amber,
                  'Reading the grid',
                ),
                ScanPhase.solved => (
                  Icons.check_circle,
                  const Color(0xFF00C853),
                  'Solved',
                ),
              };
        final rate = stats.value;
        final timing = rate.processedPerSecond == 0
            ? ''
            : '  ·  ${rate.processedPerSecond} scans/s'
                  '  ·  ${rate.latencyMillis.toStringAsFixed(0)} ms';
        return DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
                Text(
                  '$text$timing',
                  key: const ValueKey('scan-status'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The overlay and status line for [pipeline], sized for a preview laid
/// out in frame pixels.
class ScannerOverlay extends StatelessWidget {
  const ScannerOverlay({super.key, required this.pipeline});

  final SudokuPipeline pipeline;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // The preview is scaled to fit the window; keep the pill a
        // constant share of it.
        final scale = constraints.biggest.shortestSide / 520;
        return Stack(
          fit: StackFit.expand,
          children: [
            SolutionOverlay(snapshot: pipeline.snapshot),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.only(bottom: 14 * scale),
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.bottomCenter,
                  child: ScanStatusPill(
                    snapshot: pipeline.snapshot,
                    stats: pipeline.stats,
                    error: pipeline.error,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
