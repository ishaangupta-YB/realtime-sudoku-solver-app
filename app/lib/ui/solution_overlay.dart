import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../pipeline/sudoku_pipeline.dart';
import 'scan_status.dart';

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
  const SolutionOverlay({super.key, required this.snapshot, this.frameTime});

  final ValueListenable<ScanSnapshot> snapshot;

  /// When the frame on screen was taken, to draw the grid where it is in
  /// that one. Null to draw it where it was last seen.
  final ValueListenable<int>? frameTime;

  @override
  State<SolutionOverlay> createState() => _SolutionOverlayState();
}

class _SolutionOverlayState extends State<SolutionOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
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
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          key: const ValueKey('solution-overlay'),
          painter: SolutionPainter(
            snapshot: widget.snapshot,
            frameTime: widget.frameTime,
            reveal: _reveal,
            digitColor: ScanColors.digit,
            frameColor: ScanColors.reading,
            solvedColor: ScanColors.solved,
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
    this.solvedColor = ScanColors.solved,
    this.frameTime,
  }) : super(repaint: Listenable.merge([snapshot, reveal, frameTime]));

  final ValueListenable<ScanSnapshot> snapshot;
  final ValueListenable<int>? frameTime;
  final Animation<double> reveal;

  /// The solved digits.
  final Color digitColor;

  /// The outline of a grid that is being read.
  final Color frameColor;

  /// The outline of a solved grid.
  final Color solvedColor;

  static final Map<int, (TextPainter, TextPainter)> _glyphs = {};
  static Color? _glyphColor;

  /// The digit and, to go under it, a pale outline of it that keeps it
  /// legible on dark or busy paper.
  (TextPainter, TextPainter) _glyph(int digit) {
    if (_glyphColor != digitColor) {
      for (final (ink, halo) in _glyphs.values) {
        ink.dispose();
        halo.dispose();
      }
      _glyphs.clear();
      _glyphColor = digitColor;
    }
    return _glyphs.putIfAbsent(digit, () {
      // Laid out large and scaled down, so the text is not snapped to
      // whole pixels of the tiny cell-sized coordinate system.
      TextPainter make(TextStyle style) => TextPainter(
        text: TextSpan(
          text: '$digit',
          style: style.copyWith(
            fontSize: 100,
            height: 1,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return (
        make(TextStyle(color: digitColor)),
        make(
          TextStyle(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 14
              ..strokeJoin = StrokeJoin.round
              ..color = const Color(0xD9FFFFFF),
          ),
        ),
      );
    });
  }

  /// An L at each corner of the board, [arm] cells long.
  static Path _brackets(double arm) => Path()
    ..moveTo(0, arm)
    ..lineTo(0, 0)
    ..lineTo(arm, 0)
    ..moveTo(9 - arm, 0)
    ..lineTo(9, 0)
    ..lineTo(9, arm)
    ..moveTo(9, 9 - arm)
    ..lineTo(9, 9)
    ..lineTo(9 - arm, 9)
    ..moveTo(arm, 9)
    ..lineTo(0, 9)
    ..lineTo(0, 9 - arm);

  @override
  void paint(Canvas canvas, Size size) {
    final s = snapshot.value;
    final time = frameTime?.value;
    final corners = time == null ? s.corners : s.cornersAt(time);
    if (corners == null) return;
    final matrix = gridToFrame(corners);
    if (matrix == null) return;

    canvas.save();
    canvas.transform(matrix.storage);
    final solved = s.phase == ScanPhase.solved;
    final t = solved ? Curves.easeOutCubic.transform(reveal.value) : 0.0;
    final frame = Color.lerp(frameColor, solvedColor, t)!;

    const board = Rect.fromLTWH(0, 0, 9, 9);
    if (t > 0) {
      // A soft glow around the solved grid.
      canvas.drawRect(
        board,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.3
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.18)
          ..color = solvedColor.withValues(alpha: 0.45 * t),
      );
    }
    canvas.drawRect(
      board,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.07
        ..strokeJoin = StrokeJoin.round
        ..color = frame.withValues(alpha: 0.9),
    );
    canvas.drawPath(
      _brackets(1.1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.15
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = frame,
    );

    if (solved) {
      final digits = s.displayedDigits;
      final tint = Paint()..color = digitColor.withValues(alpha: 0.1 * t);
      for (var cell = 0; cell < 81; cell++) {
        final digit = digits[cell];
        if (digit == 0) continue;
        final x = (cell % 9).toDouble(), y = (cell ~/ 9).toDouble();
        // Marks the cell as filled in by the app, not printed.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x + 0.07, y + 0.07, 0.86, 0.86),
            const Radius.circular(0.14),
          ),
          tint,
        );
        final (ink, halo) = _glyph(digit);
        const scale = 0.72 / 100;
        canvas.save();
        canvas.translate(x + 0.5, y + 0.5);
        canvas.scale(scale * (0.7 + 0.3 * t));
        if (t < 1) {
          canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, t));
        }
        final at = Offset(-ink.width / 2, -ink.height / 2);
        halo.paint(canvas, at);
        ink.paint(canvas, at);
        if (t < 1) canvas.restore();
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(SolutionPainter old) =>
      old.snapshot != snapshot ||
      old.frameTime != frameTime ||
      old.reveal != reveal ||
      old.digitColor != digitColor ||
      old.frameColor != frameColor ||
      old.solvedColor != solvedColor;
}

/// Corner marks in the middle of the frame while no grid is in view,
/// showing where to hold the puzzle.
class Viewfinder extends StatefulWidget {
  const Viewfinder({super.key, required this.snapshot});

  final ValueListenable<ScanSnapshot> snapshot;

  @override
  State<Viewfinder> createState() => _ViewfinderState();
}

class _ViewfinderState extends State<Viewfinder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    widget.snapshot.addListener(_onSnapshot);
    _onSnapshot();
  }

  @override
  void didUpdateWidget(Viewfinder old) {
    super.didUpdateWidget(old);
    if (old.snapshot != widget.snapshot) {
      old.snapshot.removeListener(_onSnapshot);
      widget.snapshot.addListener(_onSnapshot);
      _onSnapshot();
    }
  }

  bool get _searching => widget.snapshot.value.phase == ScanPhase.searching;

  void _onSnapshot() {
    // The pulse runs only while it is on screen.
    if (_searching) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    widget.snapshot.removeListener(_onSnapshot);
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<ScanSnapshot>(
        valueListenable: widget.snapshot,
        builder: (context, _, child) => AnimatedOpacity(
          opacity: _searching ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: child,
        ),
        child: RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('viewfinder'),
            painter: _ViewfinderPainter(_pulse),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }
}

class _ViewfinderPainter extends CustomPainter {
  _ViewfinderPainter(this.pulse) : super(repaint: pulse);

  final Animation<double> pulse;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeInOut.transform(pulse.value);
    final side = size.shortestSide * (0.66 + 0.02 * t);
    final arm = side * 0.13;
    final r = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side,
      height: side,
    );
    final path = Path()
      ..moveTo(r.left, r.top + arm)
      ..lineTo(r.left, r.top)
      ..lineTo(r.left + arm, r.top)
      ..moveTo(r.right - arm, r.top)
      ..lineTo(r.right, r.top)
      ..lineTo(r.right, r.top + arm)
      ..moveTo(r.right, r.bottom - arm)
      ..lineTo(r.right, r.bottom)
      ..lineTo(r.right - arm, r.bottom)
      ..moveTo(r.left + arm, r.bottom)
      ..lineTo(r.left, r.bottom)
      ..lineTo(r.left, r.bottom - arm);
    final width = size.shortestSide / 130;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Dark under light, so the marks show on any picture.
    canvas.drawPath(
      path,
      stroke
        ..strokeWidth = width * 1.9
        ..color = Color.fromRGBO(0, 0, 0, 0.28),
    );
    canvas.drawPath(
      path,
      stroke
        ..strokeWidth = width
        ..color = Color.fromRGBO(255, 255, 255, 0.6 + 0.35 * t),
    );
  }

  @override
  bool shouldRepaint(_ViewfinderPainter old) => old.pulse != pulse;
}

/// What is drawn on the picture for [pipeline]: the solution, or the
/// viewfinder while there is no grid. Laid out in frame pixels.
class ScannerOverlay extends StatelessWidget {
  const ScannerOverlay({super.key, required this.pipeline});

  final SudokuPipeline pipeline;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Viewfinder(snapshot: pipeline.snapshot),
        SolutionOverlay(
          snapshot: pipeline.snapshot,
          frameTime: pipeline.frameTime,
        ),
      ],
    );
  }
}
